import AVFoundation
import SwiftUI
import UIKit

/// Drives one scan: hold -> petals close in while the car lights up -> burst -> Claude -> card.
///
/// Timings come from the game clip at 30 fps: brackets go solid, the flower fades in over
/// about 0.1 s, the petals close in for about 0.8 s, hold closed for 0.3 s, then burst
/// outward while the brackets fade and the flower fades out over about 0.6 s.
@MainActor
final class ScanModel: ObservableObject {
    enum Phase: Equatable {
        case idle, holding, burst, loading, card, failed
    }

    let camera = CameraController()

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var card: VehicleCard?
    @Published private(set) var message: String?

    // Reticle animation state (animated with withAnimation from here).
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
    private var settings: AppSettings
    private var garage: Garage

    init(settings: AppSettings, garage: Garage) {
        self.settings = settings
        self.garage = garage
    }

    var bracketsLocked: Bool {
        guard !bracketsFaint else { return false }
        return phase == .holding || camera.vehicleInView
    }

    // MARK: Touch

    func pressBegan() {
        switch phase {
        case .card, .failed:
            return // a tap on the background dismisses; handled in pressEnded
        case .idle:
            break
        default:
            return
        }
        let token = UUID()
        holdToken = token
        phase = .holding
        message = nil
        UIImpactFeedbackGenerator(style: .light).impactOccurred()

        withAnimation(.easeOut(duration: 0.1)) { flowerShown = true }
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
        case .holding:
            cancelHold()
        case .card, .failed:
            dismiss()
        default:
            break
        }
    }

    private func cancelHold() {
        holdToken = UUID()
        phase = .idle
        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
            converge = 0
            reveal = 0
            fillOpacity = 0
            edgeOpacity = 0
            flowerShown = camera.vehicleInView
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

    private func completeHold(_ token: UUID) {
        guard let pb = camera.snapshot() else {
            cancelHold()
            return
        }
        UINotificationFeedbackGenerator().notificationOccurred(.success)

        // Freeze the frame being identified so the highlight stays on the car.
        frozen = camera.cgImage(from: pb, maxEdge: 1920)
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

        let photo = camera.cgImage(from: pb, maxEdge: 1280).flatMap { UIImage(cgImage: $0).jpegData(compressionQuality: 0.8) }
        let thumb = camera.cgImage(from: pb, maxEdge: 480).flatMap { UIImage(cgImage: $0).jpegData(compressionQuality: 0.75) }
        guard let photo else {
            fail("Couldn't read the camera frame.", token: token)
            return
        }
        let model = settings.model

        Task { @MainActor in
            do {
                let ident = try await ClaudeClient.identify(jpeg: photo, model: model)
                guard self.holdToken == token else { return }
                guard ident.vehicleFound else {
                    self.fail("NO VEHICLE FOUND", token: token)
                    return
                }
                let card = VehicleCard(scan: ident)
                self.garage.add(card, thumbnail: thumb)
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
            flowerShown = camera.vehicleInView
        }
        clearMaskLater()
    }

    /// Called when Vision's vehicle-in-view changes: the flower marks a car under the reticle.
    func vehicleChanged(_ inView: Bool) {
        guard phase == .idle else { return }
        withAnimation(.easeOut(duration: 0.15)) { flowerShown = inView }
    }

    private func clearMaskLater() {
        let token = holdToken
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 400_000_000)
            if self.holdToken == token, self.phase == .idle { self.mask = nil }
        }
    }
}
