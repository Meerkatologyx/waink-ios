import SwiftUI

/// The four rounded corner brackets of the scan reticle.
struct Brackets: Shape {
    func path(in r: CGRect) -> Path {
        let armX = r.width * 0.21
        let armY = r.height * 0.25
        let rad = r.height * 0.07
        var p = Path()
        // (corner, horizontal direction, vertical direction)
        let corners: [(CGPoint, CGFloat, CGFloat)] = [
            (CGPoint(x: r.minX, y: r.minY), 1, 1),
            (CGPoint(x: r.maxX, y: r.minY), -1, 1),
            (CGPoint(x: r.minX, y: r.maxY), 1, -1),
            (CGPoint(x: r.maxX, y: r.maxY), -1, -1),
        ]
        for (c, dx, dy) in corners {
            p.move(to: CGPoint(x: c.x, y: c.y + dy * armY))
            p.addArc(tangent1End: c, tangent2End: CGPoint(x: c.x + dx * armX, y: c.y), radius: rad)
            p.addLine(to: CGPoint(x: c.x + dx * armX, y: c.y))
        }
        return p
    }
}

/// The six almond petals. Measured from the clip, as fractions of the reticle height:
/// open (inner 0.10, outer 0.44), closed in (0.00, 0.36), burst (0.23, 0.585).
struct Flower: Shape {
    var converge: CGFloat
    var burst: CGFloat
    var unit: CGFloat // the reticle height

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(converge, burst) }
        set {
            converge = newValue.first
            burst = newValue.second
        }
    }

    private func mix(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }

    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let inner = mix(mix(0.10, 0.0, converge), 0.23, burst) * unit
        let outer = mix(mix(0.44, 0.36, converge), 0.585, burst) * unit
        let half = mix(mix(0.057, 0.07, converge), 0.064, burst) * unit

        var p = Path()
        for k in 0..<6 {
            // Up, down and the four 30-degree diagonals.
            let a = (-90.0 + Double(k) * 60.0) * .pi / 180
            let ux = CGFloat(cos(a)), uy = CGFloat(sin(a))
            let nx = -uy, ny = ux
            let p0 = CGPoint(x: c.x + ux * inner, y: c.y + uy * inner)
            let p1 = CGPoint(x: c.x + ux * outer, y: c.y + uy * outer)
            let mid = (inner + outer) / 2
            // A quadratic control point at twice the half-width gives the right bulge.
            let ctlA = CGPoint(x: c.x + ux * mid + nx * half * 2, y: c.y + uy * mid + ny * half * 2)
            let ctlB = CGPoint(x: c.x + ux * mid - nx * half * 2, y: c.y + uy * mid - ny * half * 2)
            p.move(to: p0)
            p.addQuadCurve(to: p1, control: ctlA)
            p.addQuadCurve(to: p0, control: ctlB)
            p.closeSubpath()
        }
        return p
    }
}

struct Reticle: View {
    var size: CGSize
    var locked: Bool
    var flowerShown: Bool
    var converge: CGFloat
    var burst: CGFloat

    var body: some View {
        ZStack {
            // Dark edge under the white stroke, as in the game.
            Brackets()
                .stroke(Color.black.opacity(locked ? 0.45 : 0.15),
                        style: StrokeStyle(lineWidth: locked ? 4.4 : 2.8, lineCap: .round, lineJoin: .round))
            Brackets()
                .stroke(Color.white.opacity(locked ? 1 : 0.38),
                        style: StrokeStyle(lineWidth: locked ? 2.6 : 1.5, lineCap: .round, lineJoin: .round))

            let flower = Flower(converge: converge, burst: burst, unit: size.height)
            ZStack {
                flower.fill(Color.white)
                flower.stroke(Color.black.opacity(0.9), lineWidth: max(1.5, size.height * 0.024))
            }
            .shadow(color: .black.opacity(0.25), radius: 3)
            .scaleEffect(flowerShown ? 1 : 0.35)
            .opacity(flowerShown ? 1 : 0)
        }
        .frame(width: size.width, height: size.height)
        .animation(.easeOut(duration: 0.12), value: locked)
        .allowsHitTesting(false)
    }
}
