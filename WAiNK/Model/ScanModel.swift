import AVFoundation
import Combine
import SwiftUI
import UIKit

/// Drives one scan: hold -> petals close in while the car lights up -> burst -> identify -> card.
///
/// Timings come from the game clip at 30 fps: brackets go solid, the flower fades in over
/// about 0.1 s, the petals close in for about 0.8 s, hold closed for 0.3 s, then burst
/// outward while the brackets fade and the flower fades out over about 0.6 s.
@MainActor
final class ScanModel: ObservableObject {
    enum Phase: Equatable {
        case idle, holding, burst, loading, card, failed
    }

    /// The one camera the whole app uses (owned here so the screen and the scan share it).
    let camera = CameraController()

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var card: VehicleCard?
    @Published private(set) var message: String?
    @Published private(set) var vehicleInView = false
    @Published private(set) var cameraAuthorized: Bool?

    // Reticle animation state.
    @Published var flowerShown = false
    @Published var converge: CGFloat = 0
    @Published var burst: CGFloat = 0
    @Published var bracketsFaint = false

    // Rainbow highlight state.
    @Published private(set) var mask: CarMask?
    @Published var reveal: CGFloat = 0
    @Published var fillOpacity: Double = 0
    @Published var edgeOpacity: Double = 0
    @Published private(set) var frozen: CGImage?

    /// The best guess so far, shown under the reticle before the card is ready. `earlySure` is
    /// false while an online service is still checking it.
    @Published private(set) var early: VehicleID?
    @Published private(set) var earlySure = false

    static let holdTime: Double = 0.8

    private var holdToken = UUID()
    private var masking = false
    private var pressedAt = Date()
    /// The touch now down began while a card or message was already showing (so letting go closes it).
    private var tapDismisses = false

    // The scan starts while the finger is still down, so the answer is often ready when the hold ends.
    private var job: Task<VehicleID?, Error>?
    private var jobFrame: CVPixelBuffer?
    private var jobMask: CarMask?
    private var settings: AppSettings?
    private var garage: Garage?
    private var bag = Set<AnyCancellable>()

    init() {
        camera.$vehicleInView
            .receive(on: DispatchQueue.main)
            .sink { [weak self] inView in self?.vehicleChanged(inView) }
            .store(in: &bag)
        camera.$authorized
            .receive(on: DispatchQueue.main)
            .sink { [weak self] ok in self?.cameraAuthorized = ok }
            .store(in: &bag)
    }

    func attach(settings: AppSettings, garage: Garage) {
        self.settings = settings
        self.garage = garage
    }

    var bracketsLocked: Bool {
        guard !bracketsFaint else { return false }
        return phase == .holding || vehicleInView
    }

    // MARK: Touch

    func pressBegan() {
        if phase == .loading { tapToCancel = true }
        tapDismisses = phase == .card || phase == .failed
        guard phase == .idle else { return } // card/failed/loading: a tap dismisses, handled in pressEnded
        let token = UUID()
        holdToken = token
        pressedAt = Date()
        phase = .holding
        message = nil
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        if let s = settings, s.useGemini, s.hasGeminiKey {
            GeminiClient.warmUp() // connect to Google while the flower animates
        }

        withAnimation(.spring(response: 0.25, dampingFraction: 0.6)) { flowerShown = true }
        withAnimation(.easeIn(duration: Self.holdTime)) { converge = 1 }
        withAnimation(.easeOut(duration: Self.holdTime)) {
            reveal = 1
            fillOpacity = 0.42
            edgeOpacity = 1
        }
        refreshMask(token)

        // Start identifying almost straight away rather than when the hold ends.
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard self.holdToken == token, self.phase == .holding, let pb = self.camera.snapshot() else { return }
            self.startJob(pb, token: token)
        }

        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(Self.holdTime * 1_000_000_000))
            guard self.holdToken == token, self.phase == .holding else { return }
            self.completeHold(token)
        }
    }

    func pressEnded() {
        switch phase {
        case .holding: cancelHold()
        // Only a fresh tap closes the card: lifting the finger that held through the scan keeps it.
        case .card where tapDismisses, .failed where tapDismisses: dismiss()
        case .loading where tapToCancel: dismiss() // a fresh tap while waiting = cancel
        default: break
        }
        tapToCancel = false
        tapDismisses = false
    }

    /// A finger came down while a scan was already waiting for its answer.
    private var tapToCancel = false

    /// A pinch started: drop any hold that the first finger began.
    func cancelHolding() {
        if phase == .holding { cancelHold() }
    }

    private func cancelHold() {
        holdToken = UUID()
        resetJob()
        phase = .idle
        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
            converge = 0
            reveal = 0
            fillOpacity = 0
            edgeOpacity = 0
            flowerShown = vehicleInView
        }
        clearMaskLater()
    }

    /// Keeps the cut-out following the car while the finger is down.
    private func refreshMask(_ token: UUID) {
        guard !masking, holdToken == token, phase == .holding, let pb = camera.snapshot() else { return }
        masking = true
        camera.makeMask(from: pb) { [weak self] m in
            guard let self else { return }
            self.masking = false
            guard self.holdToken == token, self.phase == .holding else { return }
            if let m { self.mask = m }
            self.refreshMask(token)
        }
    }

    // MARK: Scan

    /// Below this on-device confidence, Gemini (if set up as backup) gets the final say.
    private static let backupBelow = 0.45

    private func completeHold(_ token: UUID) {
        if job == nil, let pb = camera.snapshot() { startJob(pb, token: token) }
        guard let pb = jobFrame, let job else {
            cancelHold()
            return
        }
        UINotificationFeedbackGenerator().notificationOccurred(.success)

        // Freeze the frame being identified so the highlight stays on the car (rendered off the
        // main thread so the animation doesn't hitch).
        let cam = camera
        Task.detached(priority: .userInitiated) {
            let still = cam.cgImage(from: pb, maxEdge: 1920)
            await MainActor.run {
                guard self.holdToken == token else { return }
                self.frozen = still
            }
        }
        if let m = jobMask { mask = m } // otherwise the scan job puts it up when it's ready

        // Converged hold, then the burst.
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard self.holdToken == token else { return }
            self.phase = .burst
            withAnimation(.easeOut(duration: 0.2)) {
                self.burst = 1
                self.bracketsFaint = true
                self.fillOpacity = 0.8
            }
            withAnimation(.easeInOut(duration: 0.45).delay(0.15)) {
                self.flowerShown = false
            }
            withAnimation(.easeInOut(duration: 0.6).delay(0.25)) {
                self.fillOpacity = 0.22
            }
            try? await Task.sleep(nanoseconds: 650_000_000)
            guard self.holdToken == token else { return }
            self.converge = 0
            self.burst = 0
            if self.phase == .burst { self.phase = .loading }
        }

        Task { @MainActor in
            let thumb = await Task.detached(priority: .userInitiated) {
                cam.jpeg(from: pb, crop: nil, maxEdge: 480, quality: 0.75)
            }.value
            do {
                let ident = try await job.value
                guard self.holdToken == token else { return }
                guard let ident else {
                    self.fail("NO VEHICLE FOUND", token: token)
                    return
                }
                let card = VehicleCard(scan: ident)
                self.garage?.add(card, thumbnail: thumb)
                self.show(card, token: token)
            } catch {
                guard self.holdToken == token else { return }
                self.fail(error.localizedDescription, token: token)
            }
        }
    }

    /// Identifies the car in `pb`: finds it, crops to it, runs the methods switched on in Settings,
    /// and shows each guess under the reticle as it comes in.
    private func startJob(_ pb: CVPixelBuffer, token: UUID) {
        guard job == nil else { return }
        jobFrame = pb

        // Which methods are on (Settings → Recognition methods).
        let usePhoto = settings?.usePhotoModel ?? true
        let useNames = settings?.useNameMatcher ?? true
        let offline = usePhoto || useNames
        let claudeModel = settings?.model ?? .opus
        let askGemini = (settings?.useGemini ?? false) && (settings?.hasGeminiKey ?? false)
        let askClaude = (settings?.useClaude ?? false) && (settings?.hasKey ?? false)
        let onlineOnlyWhenUnsure = offline && (settings?.onlineOnlyWhenUnsure ?? true)
        let missingKey = settings?.missingKey ?? false
        let needsPhoto = askGemini || askClaude
        let photoEdge: CGFloat = askClaude && !askGemini ? 1280 : 768
        // The first scan after installing can wait while iOS prepares the models; after that it's quick.
        let onDeviceLimit: Double = CarRecognizer.shared.isReady ? 10 : 45
        let cam = camera

        // Online services cost quota, so a quick accidental tap never reaches them.
        let gate: @MainActor () async -> Bool = { [weak self] in
            guard let self else { return false }
            let wait = 0.35 - Date().timeIntervalSince(self.pressedAt)
            if wait > 0 { try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000)) }
            return self.holdToken == token && !Task.isCancelled
        }

        job = Task { @MainActor [weak self] () throws -> VehicleID? in
            // 1. Where the car is (also the highlight for the frozen frame).
            let m = await cam.mask(for: pb)
            try Task.checkCancellation()
            if let self, self.holdToken == token {
                self.jobMask = m
                if self.phase != .holding, let m { self.mask = m }
            }
            let box = ScanModel.usable(m?.box)

            // 2. The photo for online services: just this car plus some room, so badges and lights
            //    are bigger and the car next to it can't be picked.
            let crop = box.map { CarRecognizer.padded($0, 0.15) }
            let photo: Data? = await Task.detached(priority: .userInitiated) {
                needsPhoto ? cam.jpeg(from: pb, crop: crop, maxEdge: photoEdge, quality: 0.8) : nil
            }.value

            // 3. On-device models, and the online ones alongside unless they only help when unsure.
            let onlineNow = photo != nil && !onlineOnlyWhenUnsure
            async let offlineRun = ScanModel.runOffline(pb, on: offline, photo: usePhoto, names: useNames,
                                                        focus: box, limit: onDeviceLimit)
            async let firstOnline = ScanModel.runOnline(onlineNow ? photo : nil, gemini: askGemini, claude: askClaude,
                                                        model: claudeModel, gate: gate)

            var guess: CarRecognizer.Guess?
            var lastError: Error?
            switch await offlineRun {
            case .success(let g): guess = g
            case .failure(let e): lastError = e
            }
            var ident: VehicleID? = guess.map(CarFacts.vehicle(from:))
            let unsure = (guess?.confidence ?? 0) < ScanModel.backupBelow
            let onlineLater = photo != nil && !onlineNow && unsure
            if let ident { self?.showEarly(ident, sure: !onlineNow && !onlineLater, token: token) }

            var online = await firstOnline
            if onlineLater {
                online = await ScanModel.runOnline(photo, gemini: askGemini, claude: askClaude, model: claudeModel, gate: gate)
            }
            switch online {
            case .success(let id)?:
                ident = id
                self?.showEarly(id, sure: true, token: token)
            case .failure(let e)?:
                if !(e is CancellationError) { lastError = e }
            case nil:
                break
            }
            try Task.checkCancellation()

            if ident == nil {
                if !offline && !needsPhoto && missingKey {
                    throw ScanSetupError.missingKey
                }
                if let lastError { throw lastError }
            }
            return ident
        }
    }

    /// The cut-out's box, if it looks like the car being aimed at (big enough, over the middle).
    private static func usable(_ box: CGRect?) -> CGRect? {
        guard let b = box, b.width >= 0.12, b.height >= 0.06,
              b.insetBy(dx: -0.08, dy: -0.08).contains(CGPoint(x: 0.5, y: 0.5)) else { return nil }
        return b
    }

    nonisolated private static func runOffline(_ pb: CVPixelBuffer, on: Bool, photo: Bool, names: Bool,
                                               focus: CGRect?, limit: Double) async -> Result<CarRecognizer.Guess?, Error> {
        guard on else { return .success(nil) }
        do {
            let g = try await withTimeout(limit) {
                try await CarRecognizer.shared.identify(pb, photo: photo, names: names, focus: focus)
            }
            return .success(g)
        } catch {
            return .failure(error)
        }
    }

    /// Gemini (free) first, then Claude. nil when there's nothing to ask or every service said "no car".
    nonisolated private static func runOnline(_ photo: Data?, gemini: Bool, claude: Bool, model: ClaudeModel,
                                              gate: @escaping @MainActor () async -> Bool) async -> Result<VehicleID, Error>? {
        guard let photo, gemini || claude else { return nil }
        guard await gate() else { return .failure(CancellationError()) }
        var lastError: Error?
        if gemini {
            do {
                let id = try await withTimeout(25) { try await GeminiClient.identify(jpeg: photo) }
                if id.vehicleFound { return .success(id) }
            } catch {
                lastError = error
            }
        }
        if claude, !Task.isCancelled {
            do {
                let id = try await withTimeout(60) { try await ClaudeClient.identify(jpeg: photo, model: model) }
                if id.vehicleFound { return .success(id) }
            } catch {
                lastError = error
            }
        }
        if Task.isCancelled { return .failure(CancellationError()) }
        return lastError.map { .failure($0) }
    }

    private func showEarly(_ id: VehicleID, sure: Bool, token: UUID) {
        guard holdToken == token, id.vehicleFound, !id.make.isEmpty || !id.model.isEmpty else { return }
        withAnimation(.easeOut(duration: 0.2)) {
            early = id
            earlySure = sure
        }
    }

    private func resetJob() {
        job?.cancel()
        job = nil
        jobFrame = nil
        jobMask = nil
        if early != nil { early = nil }
        earlySure = false
    }

    private func show(_ card: VehicleCard, token: UUID) {
        Task { @MainActor in
            // Let the burst finish before the card comes in.
            while self.phase == .burst || self.phase == .holding {
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
            guard self.holdToken == token else { return }
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) {
                self.card = card
                self.phase = .card
                self.edgeOpacity = 0.55
                self.fillOpacity = 0
            }
        }
    }

    private func fail(_ text: String, token: UUID) {
        Task { @MainActor in
            while self.phase == .burst || self.phase == .holding {
                try? await Task.sleep(nanoseconds: 50_000_000)
            }
            guard self.holdToken == token else { return }
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            withAnimation(.easeOut(duration: 0.25)) {
                self.message = text
                self.phase = .failed
                self.fillOpacity = 0
                self.edgeOpacity = 0
            }
        }
    }

    /// Shows a garage card without scanning.
    func present(_ saved: VehicleCard) {
        holdToken = UUID()
        resetJob()
        frozen = nil
        mask = nil
        withAnimation(.spring(response: 0.42, dampingFraction: 0.86)) {
            card = saved
            phase = .card
            message = nil
        }
    }

    func dismiss() {
        holdToken = UUID()
        resetJob()
        withAnimation(.easeInOut(duration: 0.3)) {
            card = nil
            message = nil
            phase = .idle
            fillOpacity = 0
            edgeOpacity = 0
            reveal = 0
            frozen = nil
            bracketsFaint = false
            converge = 0
            burst = 0
            flowerShown = vehicleInView
        }
        clearMaskLater()
    }

    /// The flower pops up while a car sits in the middle of the camera.
    private func vehicleChanged(_ inView: Bool) {
        vehicleInView = inView
        guard phase == .idle else { return }
        if inView {
            UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.6)
            withAnimation(.spring(response: 0.3, dampingFraction: 0.55)) { flowerShown = true }
        } else {
            withAnimation(.easeOut(duration: 0.2)) { flowerShown = false }
        }
    }

    private func clearMaskLater() {
        let token = holdToken
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 400_000_000)
            if self.holdToken == token, self.phase == .idle { self.mask = nil }
        }
    }
}

// MARK: - Timeouts

struct ScanTimeout: LocalizedError {
    var errorDescription: String? { "TOOK TOO LONG. TRY AGAIN" }
}

/// Lets exactly one of several racing callers through.
private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false
    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if done { return false }
        done = true
        return true
    }
}

/// Holds the work task (and how to answer the caller) so a cancelled scan can stop it.
private final class TaskHolder: @unchecked Sendable {
    private let lock = NSLock()
    private var task: Task<Void, Never>?
    private var giveUp: (() -> Void)?
    private var cancelled = false

    func set(_ t: Task<Void, Never>, giveUp g: @escaping () -> Void) {
        lock.lock()
        let already = cancelled
        task = t
        giveUp = g
        lock.unlock()
        if already {
            t.cancel()
            g()
        }
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let t = task
        let g = giveUp
        lock.unlock()
        t?.cancel()
        g?()
    }
}

/// Runs `op`, but gives up after `seconds` so a stuck model or network call can never leave the
/// screen frozen. (The work itself may finish later; its result is ignored.) Cancelling the caller
/// cancels the work too, so a dropped scan stops its network request.
func withTimeout<T>(_ seconds: Double, _ op: @escaping () async throws -> T) async throws -> T {
    let once = Once()
    let holder = TaskHolder()
    return try await withTaskCancellationHandler {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<T, Error>) in
            let work = Task {
                do {
                    let value = try await op()
                    if once.claim() { cont.resume(returning: value) }
                } catch {
                    if once.claim() { cont.resume(throwing: error) }
                }
            }
            holder.set(work) {
                if once.claim() { cont.resume(throwing: CancellationError()) }
            }
            Task {
                try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
                if once.claim() {
                    work.cancel()
                    cont.resume(throwing: ScanTimeout())
                }
            }
        }
    } onCancel: {
        holder.cancel()
    }
}

enum ScanSetupError: LocalizedError {
    case missingKey
    var errorDescription: String? { "ADD YOUR API KEY IN SETTINGS" }
}
