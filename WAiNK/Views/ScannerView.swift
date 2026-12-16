import SwiftUI
import UIKit

struct ScannerView: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var garage: Garage
    @StateObject private var scan: ScanModel
    @ObservedObject private var camera: CameraController

    @State private var pressing = false
    @State private var showGarage = false
    @State private var showSettings = false
    @Environment(\.scenePhase) private var scenePhase

    init(settings: AppSettings, garage: Garage) {
        let model = ScanModel(settings: settings, garage: garage)
        _scan = StateObject(wrappedValue: model)
        _camera = ObservedObject(wrappedValue: model.camera)
    }

    var body: some View {
        GeometryReader { geo in
            let full = geo.size
            let boxW = min(full.width * 0.64, 280)
            let box = CGSize(width: boxW, height: boxW / 1.72)

            ZStack {
                // Camera, or the frozen frame being identified.
                CameraPreview(session: camera.session)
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
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { _ in
                                guard !pressing else { return }
                                pressing = true
                                scan.pressBegan()
                            }
                            .onEnded { _ in
                                pressing = false
                                scan.pressEnded()
                            }
                    )

                Reticle(size: box, locked: scan.bracketsLocked, flowerShown: scan.flowerShown,
                        converge: scan.converge, burst: scan.burst)
                    .opacity(scan.phase == .card ? 0 : 1)
                    .position(x: full.width / 2, y: full.height / 2)

                overlays(full: full, box: box)
                    .padding(.top, geo.safeAreaInsets.top)
                    .padding(.bottom, geo.safeAreaInsets.bottom)
            }
            .frame(width: full.width, height: full.height)
        }
        .ignoresSafeArea()
        .background(Color.black)
        .statusBarHidden(scan.phase == .card)
        .onAppear { camera.start() }
        .onChange(of: camera.vehicleInView) { _, inView in scan.vehicleChanged(inView) }
        .onChange(of: scenePhase) { _, p in
            if p == .active { camera.start() } else if p == .background { camera.stop() }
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

    // MARK: HUD

    @ViewBuilder
    private func overlays(full: CGSize, box: CGSize) -> some View {
        ZStack {
            VStack {
                topBar
                Spacer()
            }

            if scan.phase == .loading {
                LoadingTag()
                    .position(x: full.width / 2, y: full.height / 2 + box.height / 2 + 34)
                    .transition(.opacity)
            }

            if scan.phase == .failed, let msg = scan.message {
                MessageTag(text: msg, showSettings: !settings.hasKey) { showSettings = true }
                    .position(x: full.width / 2, y: full.height / 2 + box.height / 2 + 50)
                    .transition(.opacity)
            }

            VStack(spacing: 14) {
                Spacer()
                if let card = scan.card, scan.phase == .card {
                    CardView(card: card, parody: settings.parodyBrands)
                        .id(card.id)
                        .padding(.horizontal, 14)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                HStack {
                    Spacer()
                    if scan.phase == .card || scan.phase == .failed {
                        Button { scan.dismiss() } label: { PromptPill(label: "BACK", glyph: "✕") }
                            .buttonStyle(.plain)
                    } else {
                        PromptPill(label: "HOLD TO WAiNK IT", glyph: "R1")
                            .opacity(scan.phase == .idle ? 1 : 0.5)
                            .allowsHitTesting(false)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 10)
            }

            if camera.authorized == false {
                CameraBlocked()
            }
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
                .frame(height: 36)
                .background(Capsule().fill(.black.opacity(0.45)))
            }
            .buttonStyle(.plain)
            Button { showSettings = true } label: {
                Image(systemName: settings.hasKey ? "gearshape.fill" : "key.fill")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(settings.hasKey ? .white : W.orange)
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(.black.opacity(0.45)))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .opacity(scan.phase == .holding || scan.phase == .burst ? 0.35 : 1)
    }
}

/// "WAiNKING..." under the reticle while Claude works.
private struct LoadingTag: View {
    @State private var on = false

    var body: some View {
        HStack(spacing: 8) {
            Image("Flower")
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .frame(width: 16, height: 16)
                .rotationEffect(.degrees(on ? 360 : 0))
            WText("WAiNKING", size: 18)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(Capsule().fill(.black.opacity(0.5)))
        .opacity(on ? 1 : 0.75)
        .onAppear {
            withAnimation(.linear(duration: 1.6).repeatForever(autoreverses: false)) { on = true }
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
