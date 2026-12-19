import SwiftUI
import UIKit

struct ScannerView: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var garage: Garage
    @StateObject private var scan = ScanModel()

    @GestureState private var touching = false
    @State private var didPinch = false
    @State private var pinchStart: CGFloat?
    @State private var showGarage = false
    @State private var showSettings = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            // Full-bleed layers: camera, highlight, touch surface and reticle share the
            // whole screen, so the reticle sits exactly on the centre of the camera frame.
            GeometryReader { geo in
                let full = geo.size
                // Kept compact, about the size the game shows it at on a TV.
                let boxW = min(full.width * 0.36, 150)
                let box = CGSize(width: boxW, height: boxW / 1.72)
                fullBleed(full: full, box: box)
            }
            .ignoresSafeArea()

            // HUD layer, inside the safe area (clear of the notch / Dynamic Island).
            hud
        }
        .background(Color.black)
        .statusBarHidden(scan.phase == .card)
        .onAppear {
            scan.attach(settings: settings, garage: garage)
            scan.camera.start()
            CarRecognizer.shared.preload()
        }
        .onChange(of: scenePhase) { _, p in
            if p == .active { scan.camera.start() } else if p == .background { scan.camera.stop() }
        }
        .sheet(isPresented: $showGarage) {
            GarageView { picked in
                showGarage = false
                scan.present(picked)
            }
            .environmentObject(garage)
            .environmentObject(settings)
        }
        .sheet(isPresented: $showSettings) {
            SettingsView().environmentObject(settings)
        }
    }

    // MARK: Full screen

    @ViewBuilder
    private func fullBleed(full: CGSize, box: CGSize) -> some View {
        ZStack {
            CameraPreview(session: scan.camera.session)

            // The frozen frame being identified.
            if let frozen = scan.frozen {
                Image(decorative: frozen, scale: 1)
                    .resizable()
                    .scaledToFill()
                    .frame(width: full.width, height: full.height)
                    .clipped()
                    .transition(.opacity)
            }

            Highlight(mask: scan.mask, reveal: scan.reveal, fill: scan.fillOpacity, edge: scan.edgeOpacity)

            // Dim the scene a touch behind the card.
            Color.black.opacity(scan.phase == .card ? 0.25 : 0)
                .allowsHitTesting(false)

            // Hold anywhere to scan; tap to dismiss a card.
            Color.clear
                .contentShape(Rectangle())
                // @GestureState resets itself even when iOS cancels the touch (a notification,
                // Control Center, a second finger...), so the app can never get stuck thinking a
                // finger is still down and ignore every press after it.
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .updating($touching) { _, state, _ in state = true }
                )
                .onChange(of: touching) { _, down in
                    if down {
                        didPinch = false
                        scan.pressBegan()
                    } else if didPinch {
                        // That touch was a pinch, not a hold or a tap.
                        didPinch = false
                        scan.cancelHolding()
                    } else {
                        scan.pressEnded()
                    }
                }
                // Pinch to zoom (0.5x ultra-wide up to telephoto and beyond).
                .simultaneousGesture(
                    MagnifyGesture()
                        .onChanged { v in
                            if pinchStart == nil {
                                pinchStart = scan.camera.zoom
                                didPinch = true
                                scan.cancelHolding()
                            }
                            scan.camera.setZoom((pinchStart ?? 1) * v.magnification, animated: false)
                        }
                        .onEnded { _ in pinchStart = nil }
                )

            Reticle(size: box, locked: scan.bracketsLocked, flowerShown: scan.flowerShown,
                    converge: scan.converge, burst: scan.burst)
                .opacity(scan.phase == .card ? 0 : 1)
                .position(x: full.width / 2, y: full.height / 2)

            if scan.phase == .loading || ((scan.phase == .holding || scan.phase == .burst) && scan.early != nil) {
                LoadingTag(name: earlyName, sure: scan.earlySure)
                    .position(x: full.width / 2, y: full.height / 2 + box.height / 2 + 26)
                    .transition(.opacity)
            }

            if scan.phase == .failed, let msg = scan.message {
                MessageTag(text: msg, showSettings: settings.missingKey) { showSettings = true }
                    .position(x: full.width / 2, y: full.height / 2 + box.height / 2 + 50)
                    .transition(.opacity)
            }
        }
        .frame(width: full.width, height: full.height)
    }

    /// The guess so far, named the way the card will name it.
    private var earlyName: String? {
        guard let v = scan.early else { return nil }
        let make = settings.parodyBrands ? (ParodyBrands.name(for: v.make, slug: v.logoSlug) ?? v.make) : v.make
        let name = [make, v.model].filter { !$0.isEmpty }.joined(separator: " ")
        return name.isEmpty ? nil : name
    }

    // MARK: HUD

    private var hud: some View {
        VStack(spacing: 14) {
            topBar
            Spacer(minLength: 0)
            if let card = scan.card, scan.phase == .card {
                CardView(card: card, parody: settings.parodyBrands)
                    .id(card.id)
                    .padding(.horizontal, 14)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if scan.phase != .card {
                ZoomControl(camera: scan.camera)
                    .opacity(scan.phase == .idle || scan.phase == .failed ? 1 : 0.4)
                    .transition(.opacity)
            }
            HStack {
                Spacer()
                if scan.phase == .card || scan.phase == .failed {
                    Button { scan.dismiss() } label: { PromptPill(label: "BACK") }
                        .buttonStyle(.plain)
                } else {
                    PromptPill(label: scan.phase == .loading ? "TAP TO CANCEL" : scan.vehicleInView ? "HOLD TO WAiNK IT" : "AIM AT A VEHICLE")
                        .opacity(scan.phase == .idle || scan.phase == .loading ? 1 : 0.5)
                        .allowsHitTesting(false)
                        .animation(.easeOut(duration: 0.15), value: scan.vehicleInView)
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 6)
        }
        .overlay {
            if scan.cameraAuthorized == false { CameraBlocked() }
        }
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 7) {
                Image("Flower")
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(.white)
                    .frame(width: 22, height: 22)
                WText("WAiNK", size: 24)
            }
            .shadow(color: .black.opacity(0.4), radius: 3)
            Spacer()
            Button { showGarage = true } label: {
                HStack(spacing: 6) {
                    Image(systemName: "car.side.fill").font(.system(size: 14, weight: .bold))
                    WText("\(garage.uniqueModels)", size: 19, shadow: false)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .frame(height: 38)
                .background(Capsule().fill(.black.opacity(0.45)))
            }
            .buttonStyle(.plain)
            Button { showSettings = true } label: {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 38, height: 38)
                    .background(Circle().fill(.black.opacity(0.45)))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .opacity(scan.phase == .holding || scan.phase == .burst ? 0.35 : 1)
    }
}

/// Under the reticle while the car is identified: "WAiNKING", then the best guess so far
/// (with a "?" while an online service is still checking it).
private struct LoadingTag: View {
    var name: String? = nil
    var sure = false
    @State private var spin = false

    var body: some View {
        HStack(spacing: 8) {
            Image("Flower")
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .frame(width: 16, height: 16)
                .rotationEffect(.degrees(spin ? 360 : 0))
            WText(name.map { sure ? $0 : $0 + "?" } ?? "WAiNKING", size: 18)
                .lineLimit(1)
                .minimumScaleFactor(0.55)
                .contentTransition(.opacity)
        }
        .frame(maxWidth: 300)
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(Capsule().fill(.black.opacity(0.5)))
        .onAppear {
            withAnimation(.linear(duration: 1.6).repeatForever(autoreverses: false)) { spin = true }
        }
        .allowsHitTesting(false)
    }
}

private struct MessageTag: View {
    let text: String
    let showSettings: Bool
    let openSettings: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            Text(text)
                .font(.system(size: 15, weight: .semibold))
                .multilineTextAlignment(.center)
                .foregroundStyle(.white)
            if showSettings {
                Button(action: openSettings) {
                    WText("OPEN SETTINGS", size: 18, color: .black, shadow: false)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 6)
                        .background(Capsule().fill(.white))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(RoundedRectangle(cornerRadius: 14).fill(.black.opacity(0.65)))
        .padding(.horizontal, 30)
    }
}

private struct CameraBlocked: View {
    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "camera.fill").font(.system(size: 34))
            Text("WAiNK needs the camera to scan cars.")
                .font(.system(size: 17, weight: .semibold))
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            .buttonStyle(.borderedProminent)
        }
        .foregroundStyle(.white)
        .padding(28)
        .background(RoundedRectangle(cornerRadius: 18).fill(.black.opacity(0.7)))
    }
}
