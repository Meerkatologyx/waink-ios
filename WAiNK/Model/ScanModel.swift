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

    static let holdTime: Double = 0.8

    private var holdToken = UUID()
    private var masking = false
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
        guard phase == .idle else { return } // card/failed/loading: a tap dismisses, handled in pressEnded
        let token = UUID()
        holdToken = token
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

        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(Self.holdTime * 1_000_000_000))
            guard self.holdToken == token, self.phase == .holding else { return }
            self.completeHold(token)
        }
    }

    func pressEnded() {
        switch phase {
        case .holding: cancelHold()
        case .card, .failed: dismiss()
        case .loading where tapToCancel: dismiss() // a fresh tap while waiting = cancel
        default: break
        }
        tapToCancel = false
    }

    /// A finger came down while a scan was already waiting for its answer.
    private var tapToCancel = false

    /// A pinch started: drop any hold that the first finger began.
    func cancelHolding() {
        if phase == .holding { cancelHold() }
    }

    private func cancelHold() {
        holdToken = UUID()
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
        guard let pb = camera.snapshot() else {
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
        camera.makeMask(from: pb) { [weak self] m in
            guard let self, self.holdToken == token else { return }
            if let m { self.mask = m }
        }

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

        Task { @MainActor in
            // JPEG work off the main thread.
            let (thumb, photo) = await Task.detached(priority: .userInitiated) { () -> (Data?, Data?) in
                let t = cam.cgImage(from: pb, maxEdge: 480).flatMap { UIImage(cgImage: $0).jpegData(compressionQuality: 0.75) }
                let p = needsPhoto
                    ? cam.cgImage(from: pb, maxEdge: photoEdge).flatMap { UIImage(cgImage: $0).jpegData(compressionQuality: 0.8) }
                    : nil
                return (t, p)
            }.value
            do {
                // 1. Offline models (whichever are on), blended.
                var guess: CarRecognizer.Guess?
                var lastError: Error?
                if offline {
                    do {
                        guess = try await withTimeout(onDeviceLimit) {
                            try await CarRecognizer.shared.identify(pb, photo: usePhoto, names: useNames)
                        }
                    } catch {
                        lastError = error
                    }
                }
                var ident: VehicleID? = guess.map(CarFacts.vehicle(from:))

                // 2. Online services: always if nothing offline is on (or "only when unsure" is off),
                //    otherwise only when the phone isn't confident. Gemini (free) first, then Claude.
                let unsure = (guess?.confidence ?? 0) < Self.backupBelow
                if let photo, !onlineOnlyWhenUnsure || unsure {
                    var services: [() async throws -> VehicleID] = []
                    if askGemini { services.append { try await withTimeout(25) { try await GeminiClient.identify(jpeg: photo) } } }
                    if askClaude {
                        services.append { try await withTimeout(60) { try await ClaudeClient.identify(jpeg: photo, model: claudeModel) } }
                    }
                    for ask in services {
                        do {
                            let id = try await ask()
                            if id.vehicleFound {
                                ident = id
                                break
                            }
                        } catch {
                            lastError = error
                        }
                    }
                }

                if ident == nil {
                    if !offline && !needsPhoto && missingKey {
                        throw ScanSetupError.missingKey
                    }
                    if let lastError { throw lastError }
                }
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

/// Runs `op`, but gives up after `seconds` so a stuck model or network call can never leave the
/// screen frozen. (The work itself may finish later; its result is ignored.)
func withTimeout<T>(_ seconds: Double, _ op: @escaping () async throws -> T) async throws -> T {
    let once = Once()
    return try await withCheckedThrowingContinuation { (cont: CheckedContinuation<T, Error>) in
        let work = Task {
            do {
                let value = try await op()
                if once.claim() { cont.resume(returning: value) }
            } catch {
                if once.claim() { cont.resume(throwing: error) }
            }
        }
        Task {
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            if once.claim() {
                work.cancel()
                cont.resume(throwing: ScanTimeout())
            }
        }
    }
}

enum ScanSetupError: LocalizedError {
    case missingKey
    var errorDescription: String? { "ADD YOUR API KEY IN SETTINGS" }
}
