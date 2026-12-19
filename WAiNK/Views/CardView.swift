import SwiftUI
import UIKit

/// The vehicle card, laid out from the in-game screenshot: a dark navy header with the make,
/// "'YY MODEL" and a faint grey badge on the right, then a translucent grey body of rows.
/// Pages (dots above the card; swipe or tap them): details, performance, profile.
struct CardView: View {
    let card: VehicleCard
    let parody: Bool
    var showYear = true
    @State private var page = 0
    @State private var forward = true

    private let pages = 3
    private let rowHeight: CGFloat = 44
    private let headerHeight: CGFloat = 64

    var body: some View {
        VStack(alignment: .trailing, spacing: 8) {
            // Page dots: tap to flip pages (or swipe the card).
            Button { go(page + 1) } label: {
                HStack(spacing: 7) {
                    ForEach(0..<pages, id: \.self) { i in
                        Circle()
                            .fill(Color.white.opacity(i == page ? 1 : 0.6))
                            .frame(width: i == page ? 11 : 8, height: i == page ? 11 : 8)
                            .shadow(color: .black.opacity(0.4), radius: 2)
                    }
                }
                .padding(.horizontal, 10)
                .frame(height: 30)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            VStack(spacing: 0) {
                header
                rows
                    .id(page)
                    .transition(.asymmetric(
                        insertion: .move(edge: forward ? .trailing : .leading).combined(with: .opacity),
                        removal: .opacity))
            }
            .background(alignment: .bottom) {
                ZStack {
                    Rectangle().fill(.ultraThinMaterial)
                    W.body
                }
            }
            .clipped()
            .shadow(color: .black.opacity(0.35), radius: 14, y: 6)
            .gesture(
                DragGesture(minimumDistance: 20).onEnded { g in
                    if g.translation.width < -40 { go(page + 1) }
                    if g.translation.width > 40 { go(page - 1) }
                }
            )
        }
    }

    private func go(_ p: Int) {
        let next = (p + pages) % pages
        forward = p > page
        UISelectionFeedbackGenerator().selectionChanged()
        withAnimation(.easeOut(duration: 0.22)) { page = next }
    }

    // MARK: Header

    private var makeName: String {
        if parody, let p = ParodyBrands.name(for: card.make, slug: card.logoSlug) { return p }
        return card.make
    }

    private var header: some View {
        ZStack(alignment: .leading) {
            W.header
            MakeLogo(slug: card.logoSlug, make: makeName, letterOnly: parody && ParodyBrands.name(for: card.make, slug: card.logoSlug) != nil)
                .frame(width: headerHeight * 1.35, height: headerHeight * 1.35)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .offset(x: -14)
            VStack(alignment: .leading, spacing: 1) {
                WText(makeName, size: 19, color: W.headerMake, shadow: false)
                WText(card.title(year: showYear), size: 24)
            }
            .padding(.leading, 14)
            .padding(.trailing, headerHeight)
        }
        .frame(height: headerHeight)
        .clipped()
    }

    // MARK: Pages

    @ViewBuilder
    private var rows: some View {
        VStack(spacing: 0) {
            switch page {
            case 0:
                row("ACCESS", card.access.rawValue, icon: accessIcon)
                row("SECURITY", card.security.rawValue, icon: card.security == .alarmed ? RowIcon(asset: "Icon-alarmed") : nil)
                row("TRACKER", card.tracker.rawValue, icon: trackerIcon)
                row("SELL VALUE", VehicleCard.dollars(card.sellValue))
                row("COST TO REGISTER", VehicleCard.dollars(card.registerCost), last: true)
            case 1:
                stat("SPEED", card.speed)
                stat("ACCELERATION", card.acceleration)
                stat("ASPHALT HANDLING", card.asphalt)
                stat("OFF-ROAD HANDLING", card.offroad)
                stat("STRENGTH", card.strength)
                row("RATING", "\(card.rating)", last: true)
            default:
                row("TYPE", card.type)
                row("ERA", card.era)
                row("SEATS", card.seats > 0 ? "\(card.seats)" : "-")
                row("STORAGE", card.storage)
                row("BODY CONDITION", card.condition)
                row("SPECIALIST", card.specialist, last: true)
            }
        }
        .padding(.vertical, 4)
    }

    /// One of the custom icons in the asset catalog, or an SF Symbol where there isn't one.
    struct RowIcon {
        var asset: String?
        var symbol: String = ""
        var color: Color = .white
        init(asset: String) {
            self.asset = asset
        }
        init(symbol: String, _ color: Color) {
            self.symbol = symbol
            self.color = color
        }
    }

    private var accessIcon: RowIcon {
        switch card.access {
        case .locked: return RowIcon(asset: "Icon-locked")
        case .unlocked: return RowIcon(symbol: "lock.open.fill", W.green)
        case .keyCloner: return RowIcon(asset: "Icon-key-cloner")
        }
    }

    private var trackerIcon: RowIcon? {
        switch card.tracker {
        case .none: return nil
        case .standard: return RowIcon(asset: "Icon-tracker-standard") // orange
        case .advanced: return RowIcon(asset: "Icon-tracker-advanced") // red
        }
    }

    private func row(_ label: String, _ value: String, icon: RowIcon? = nil, last: Bool = false) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                WText(label, size: 24)
                Spacer(minLength: 10)
                WText(value, size: 24)
                if let icon {
                    ZStack {
                        Circle().fill(W.iconDisc)
                        Circle().stroke(Color.white.opacity(0.08), lineWidth: 1)
                        if let asset = icon.asset {
                            Image(asset)
                                .resizable()
                                .interpolation(.high)
                                .scaledToFit()
                                .padding(4) // the files carry their own even margin
                        } else {
                            Image(systemName: icon.symbol)
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(icon.color)
                        }
                    }
                    .frame(width: 32, height: 32)
                }
            }
            .frame(height: rowHeight)
            .padding(.horizontal, 12)
            if !last {
                Rectangle().fill(W.divider).frame(height: 1).padding(.horizontal, 12)
            }
        }
    }

    private func stat(_ label: String, _ value: Int) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                WText(label, size: 24)
                Spacer(minLength: 10)
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Rectangle().fill(Color.black.opacity(0.35))
                        Rectangle().fill(Color.white)
                            .frame(width: g.size.width * CGFloat(value) / 100)
                    }
                }
                .frame(width: 112, height: 9)
                .shadow(color: .black.opacity(0.5), radius: 0, y: 1.5)
            }
            .frame(height: rowHeight)
            .padding(.horizontal, 12)
            Rectangle().fill(W.divider).frame(height: 1).padding(.horizontal, 12)
        }
    }
}

/// The faint grey manufacturer badge in the card header. Real badges come from the open
/// car-logos-dataset on GitHub; parody brands (and misses) get a letter in a ring, like the game's Karin "K".
struct MakeLogo: View {
    let slug: String
    let make: String
    var letterOnly = false

    private var url: URL? {
        let clean = slug.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "-" }
        guard !clean.isEmpty else { return nil }
        return URL(string: "https://raw.githubusercontent.com/filippofilip95/car-logos-dataset/master/logos/optimized/\(clean).png")
    }

    var body: some View {
        if letterOnly || url == nil {
            LetterBadge(letter: String(make.prefix(1)))
        } else {
            AsyncImage(url: url) { phase in
                if let img = phase.image {
                    ZStack {
                        img.renderingMode(.template).resizable().scaledToFit()
                            .foregroundStyle(Color.white.opacity(0.08))
                        img.resizable().scaledToFit()
                            .grayscale(1)
                            .opacity(0.22)
                            .blendMode(.screen)
                    }
                } else if phase.error != nil {
                    LetterBadge(letter: String(make.prefix(1)))
                } else {
                    Color.clear
                }
            }
        }
    }
}

struct LetterBadge: View {
    let letter: String

    var body: some View {
        GeometryReader { g in
            let s = min(g.size.width, g.size.height)
            ZStack {
                Circle().stroke(Color.white.opacity(0.12), lineWidth: s * 0.1)
                Text(letter.uppercased())
                    .font(W.font(s * 0.78))
                    .foregroundStyle(Color.white.opacity(0.12))
                    .baselineOffset(-s * 0.08)
            }
            .frame(width: s, height: s)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
