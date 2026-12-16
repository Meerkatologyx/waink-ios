import SwiftUI

extension Color {
    init(hex: String, opacity: Double = 1) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        var v: UInt64 = 0
        Scanner(string: s).scanHexInt64(&v)
        self.init(.sRGB,
                  red: Double((v >> 16) & 0xFF) / 255,
                  green: Double((v >> 8) & 0xFF) / 255,
                  blue: Double(v & 0xFF) / 255,
                  opacity: opacity)
    }
}

/// Look-and-feel constants measured from the in-game card and the scan clip.
enum W {
    // Card
    static let header = Color(hex: "25243A")
    static let headerMake = Color(hex: "B4B2BC")
    static let body = Color(hex: "6E6C68", opacity: 0.86)
    static let divider = Color.white.opacity(0.16)
    static let iconDisc = Color(hex: "2A2A2E")
    static let red = Color(hex: "E5484D")
    static let orange = Color(hex: "F29A38")
    static let green = Color(hex: "5BC873")

    /// The WAiNK app-icon gradient, sampled from the icon clockwise from the top-left.
    static let rainbow: [Color] = [
        Color(hex: "47C5D3"), Color(hex: "1290B3"), Color(hex: "2C459C"), Color(hex: "AD3289"),
        Color(hex: "FE5F8B"), Color(hex: "E987D8"), Color(hex: "CA96F6"), Color(hex: "7EAEF4"),
    ]
    static var rainbowLoop: [Color] { rainbow + [rainbow[0]] }

    /// The condensed bold caps face. DIN Condensed ships with iOS.
    static func font(_ size: CGFloat) -> Font {
        .custom("DINCondensed-Bold", size: size)
    }
}

/// Caps text in the game's style: condensed bold with a hard dark drop shadow.
struct WText: View {
    let text: String
    var size: CGFloat = 22
    var color: Color = .white
    var shadow: Bool = true

    init(_ text: String, size: CGFloat = 22, color: Color = .white, shadow: Bool = true) {
        self.text = text
        self.size = size
        self.color = color
        self.shadow = shadow
    }

    var body: some View {
        Text(text.uppercased())
            .font(W.font(size))
            .foregroundStyle(color)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            // DIN Condensed's font metrics put the glyphs low in the line box.
            .baselineOffset(-size * 0.1)
            .shadow(color: .black.opacity(shadow ? 0.75 : 0), radius: 0, x: 0, y: size * 0.06)
            .shadow(color: .black.opacity(shadow ? 0.35 : 0), radius: size * 0.12, x: 0, y: 0)
    }
}

/// A small dark pill prompt, like the game's on-screen button hints.
struct PromptPill: View {
    let label: String
    let glyph: String

    var body: some View {
        HStack(spacing: 8) {
            WText(label, size: 17)
            ZStack {
                Circle().fill(.white)
                Text(glyph)
                    .font(W.font(11))
                    .foregroundStyle(.black)
                    .baselineOffset(-1)
            }
            .frame(width: 24, height: 24)
        }
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .padding(.vertical, 5)
        .background(Capsule().fill(.black.opacity(0.45)))
    }
}
