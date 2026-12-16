import SwiftUI

/// Lights the car up in the WAiNK icon colours: a moving rainbow tint over the car's body,
/// a glowing rainbow outline and a light sweep, spreading out from the reticle as the hold goes on.
struct Highlight: View {
    let mask: CarMask?
    var reveal: CGFloat
    var fill: Double
    var edge: Double

    var body: some View {
        GeometryReader { geo in
            if let mask {
                TimelineView(.animation) { ctx in
                    let t = ctx.date.timeIntervalSinceReferenceDate
                    content(mask: mask, size: geo.size, t: t)
                }
            }
        }
        .allowsHitTesting(false)
    }

    private func maskImage(_ img: CGImage, _ size: CGSize) -> some View {
        Image(decorative: img, scale: 1)
            .resizable()
            .scaledToFill()
            .frame(width: size.width, height: size.height)
            .clipped()
    }

    private func rainbow(_ t: Double) -> some View {
        AngularGradient(colors: W.rainbowLoop, center: .center,
                        angle: .degrees((t * 80).truncatingRemainder(dividingBy: 360)))
    }

    @ViewBuilder
    private func content(mask: CarMask, size: CGSize, t: Double) -> some View {
        let diag = sqrt(size.width * size.width + size.height * size.height)
        let sweep = (t * 0.55).truncatingRemainder(dividingBy: 1)

        ZStack {
            // Body tint.
            rainbow(t)
                .opacity(fill)
                .mask(maskImage(mask.fill, size))

            // Light band sweeping across the car.
            LinearGradient(
                stops: [
                    .init(color: .clear, location: max(0, sweep - 0.12)),
                    .init(color: .white.opacity(0.55), location: sweep),
                    .init(color: .clear, location: min(1, sweep + 0.12)),
                ],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
            .opacity(min(1, fill * 1.6))
            .blendMode(.plusLighter)
            .mask(maskImage(mask.fill, size))

            // Glowing outline.
            rainbow(t + 1.5)
                .mask(maskImage(mask.edge, size))
                .blur(radius: 9)
                .opacity(edge)
            rainbow(t + 1.5)
                .mask(maskImage(mask.edge, size))
                .opacity(edge)
            Color.white
                .mask(maskImage(mask.edge, size))
                .opacity(edge * 0.35)
        }
        .frame(width: size.width, height: size.height)
        .mask(
            Circle()
                .fill(Color.white)
                .frame(width: max(1, reveal * diag * 1.15), height: max(1, reveal * diag * 1.15))
                .blur(radius: 30)
                .frame(width: size.width, height: size.height)
        )
    }
}
