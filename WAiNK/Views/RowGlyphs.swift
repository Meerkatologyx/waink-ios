import SwiftUI

/// Small drawn icons for the card's ACCESS / SECURITY / TRACKER rows, sitting in the dark disc.
/// All shapes are laid out on a 100 x 100 grid and scaled to fit.
enum RowGlyph {
    case key          // LOCKED
    case keyCloner    // KEY CLONER: a key giving off a signal
    case alarm        // ALARMED: a shield with "!"
    case pin          // STANDARD / ADVANCED tracker
}

struct RowGlyphView: View {
    let glyph: RowGlyph
    let color: Color

    var body: some View {
        ZStack {
            switch glyph {
            case .key:
                KeyShape().fill(color, style: FillStyle(eoFill: true))
                    .padding(1)
            case .keyCloner:
                SignalArcs().stroke(color, style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
                KeyShape(scale: 0.66, offset: CGPoint(x: 9, y: 9)).fill(color, style: FillStyle(eoFill: true))
            case .alarm:
                ShieldShape().stroke(color, style: StrokeStyle(lineWidth: 1.8, lineJoin: .round))
                ShieldShape(scale: 0.7).fill(color)
                ExclamationShape().fill(Color.black.opacity(0.55))
            case .pin:
                PinRing().stroke(color, style: StrokeStyle(lineWidth: 2.6, lineCap: .round))
                PinShape().fill(color, style: FillStyle(eoFill: true))
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }
}

/// Maps a 100 x 100 design grid onto `rect`.
private struct Grid {
    let rect: CGRect
    func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        CGPoint(x: rect.minX + x / 100 * rect.width, y: rect.minY + y / 100 * rect.height)
    }
    func len(_ v: CGFloat) -> CGFloat { v / 100 * min(rect.width, rect.height) }
}

/// A key leaning with its bow at the top right. Even-odd fill leaves the hole in the bow.
private struct KeyShape: Shape {
    var scale: CGFloat = 1
    var offset: CGPoint = .zero

    func path(in rect: CGRect) -> Path {
        var p = Path()
        // Drawn pointing left, then turned 45° so the bow sits top-right.
        p.addEllipse(in: CGRect(x: 56, y: 33, width: 34, height: 34))         // bow
        p.addEllipse(in: CGRect(x: 66.5, y: 43.5, width: 13, height: 13))     // hole
        p.addRoundedRect(in: CGRect(x: 12, y: 45, width: 48, height: 10), cornerSize: CGSize(width: 3, height: 3)) // shaft
        p.addRoundedRect(in: CGRect(x: 16, y: 53, width: 8, height: 12), cornerSize: CGSize(width: 2, height: 2))  // teeth
        p.addRoundedRect(in: CGRect(x: 28, y: 53, width: 7, height: 9), cornerSize: CGSize(width: 2, height: 2))
        let turn = CGAffineTransform(translationX: 50, y: 50).rotated(by: -.pi / 4).translatedBy(x: -50, y: -50)
        let fit = CGAffineTransform(translationX: 50 + offset.x, y: 50 + offset.y)
            .scaledBy(x: scale, y: scale).translatedBy(x: -50, y: -50)
        let toRect = CGAffineTransform(translationX: rect.minX, y: rect.minY)
            .scaledBy(x: rect.width / 100, y: rect.height / 100)
        return p.applying(turn.concatenating(fit).concatenating(toRect))
    }
}

/// Two arcs off the top left of the cloned key, like a signal being picked up.
private struct SignalArcs: Shape {
    func path(in rect: CGRect) -> Path {
        let g = Grid(rect: rect)
        var p = Path()
        let c = g.p(66, 62)
        for r in [CGFloat(34), 50] {
            p.move(to: CGPoint(x: c.x + g.len(r) * cos(.pi * 1.08), y: c.y + g.len(r) * sin(.pi * 1.08)))
            p.addArc(center: c, radius: g.len(r), startAngle: .radians(.pi * 1.08), endAngle: .radians(.pi * 1.42), clockwise: false)
        }
        return p
    }
}

/// A heater shield, optionally shrunk about the middle (for the solid inner one).
private struct ShieldShape: Shape {
    var scale: CGFloat = 1

    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: 50, y: 8))
        p.addLine(to: CGPoint(x: 84, y: 20))
        p.addLine(to: CGPoint(x: 84, y: 48))
        p.addQuadCurve(to: CGPoint(x: 50, y: 92), control: CGPoint(x: 82, y: 78))
        p.addQuadCurve(to: CGPoint(x: 16, y: 48), control: CGPoint(x: 18, y: 78))
        p.addLine(to: CGPoint(x: 16, y: 20))
        p.closeSubpath()
        let t = CGAffineTransform(translationX: rect.minX, y: rect.minY)
            .scaledBy(x: rect.width / 100, y: rect.height / 100)
            .translatedBy(x: 50, y: 50).scaledBy(x: scale, y: scale).translatedBy(x: -50, y: -50)
        return p.applying(t)
    }
}

private struct ExclamationShape: Shape {
    func path(in rect: CGRect) -> Path {
        let g = Grid(rect: rect)
        var p = Path()
        p.addRoundedRect(in: CGRect(origin: g.p(45, 28), size: CGSize(width: g.len(10), height: g.len(28))),
                         cornerSize: CGSize(width: g.len(5), height: g.len(5)))
        p.addEllipse(in: CGRect(origin: g.p(44.5, 61), size: CGSize(width: g.len(11), height: g.len(11))))
        return p
    }
}

/// A map pin with a hole, standing on the ring below it.
private struct PinShape: Shape {
    func path(in rect: CGRect) -> Path {
        let g = Grid(rect: rect)
        var p = Path()
        let c = g.p(50, 36)
        let r = g.len(22)
        let tip = g.p(50, 76)
        // Round head that narrows to the point.
        p.move(to: tip)
        p.addArc(center: c, radius: r, startAngle: .degrees(150), endAngle: .degrees(30), clockwise: false)
        p.closeSubpath()
        p.addEllipse(in: CGRect(x: c.x - g.len(8), y: c.y - g.len(8), width: g.len(16), height: g.len(16)))
        return p
    }
}

/// The front of the ground ring, open at the top where the pin stands.
private struct PinRing: Shape {
    func path(in rect: CGRect) -> Path {
        let g = Grid(rect: rect)
        let c = g.p(50, 74)
        let rx = g.len(36), ry = g.len(13)
        var p = Path()
        let start = -0.12 * CGFloat.pi, end = 1.12 * CGFloat.pi
        let steps = 40
        for i in 0...steps {
            let t = start + (end - start) * CGFloat(i) / CGFloat(steps)
            let pt = CGPoint(x: c.x + rx * cos(t), y: c.y + ry * sin(t))
            if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
        }
        return p
    }
}

#Preview {
    HStack(spacing: 12) {
        ForEach(Array([RowGlyph.keyCloner, .key, .alarm, .pin].enumerated()), id: \.offset) { _, g in
            ZStack {
                Circle().fill(Color(white: 0.15))
                RowGlyphView(glyph: g, color: Color(red: 0.94, green: 0.25, blue: 0.29)).padding(7)
            }
            .frame(width: 32, height: 32)
        }
    }
    .padding()
    .background(Color.gray)
}
