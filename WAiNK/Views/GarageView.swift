import SwiftUI

/// Every vehicle you've WAiNKed, newest first. Tap one to see its card again.
struct GarageView: View {
    @EnvironmentObject var garage: Garage
    @EnvironmentObject var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    let onPick: (VehicleCard) -> Void

    var body: some View {
        NavigationStack {
            Group {
                if garage.cards.isEmpty {
                    VStack(spacing: 12) {
                        Image(systemName: "car.side")
                            .font(.system(size: 40))
                            .foregroundStyle(.secondary)
                        WText("NO VEHICLES YET", size: 24, shadow: false)
                        Text("Hold on a car in the viewfinder to WAiNK it.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List {
                        ForEach(garage.cards) { card in
                            Button { onPick(card) } label: { row(card) }
                                .listRowBackground(Color(hex: "1C1B26"))
                        }
                        .onDelete { idx in
                            idx.map { garage.cards[$0] }.forEach(garage.remove)
                        }
                    }
                    .scrollContentBackground(.hidden)
                }
            }
            .background(Color(hex: "111018").ignoresSafeArea())
            .navigationTitle("Vehicles")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    WText("\(garage.uniqueModels) MODELS", size: 17, color: W.headerMake, shadow: false)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    private func row(_ card: VehicleCard) -> some View {
        HStack(spacing: 12) {
            Group {
                if let img = garage.image(for: card) {
                    Image(uiImage: img).resizable().scaledToFill()
                } else {
                    Color(hex: "25243A")
                }
            }
            .frame(width: 64, height: 64)
            .clipShape(RoundedRectangle(cornerRadius: 8))

            VStack(alignment: .leading, spacing: 2) {
                WText(displayMake(card), size: 16, color: W.headerMake, shadow: false)
                WText(card.title(year: settings.showYear), size: 22, shadow: false)
                Text(card.date.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            WText(VehicleCard.dollars(card.sellValue), size: 20, shadow: false)
        }
        .padding(.vertical, 2)
    }

    private func displayMake(_ card: VehicleCard) -> String {
        if settings.parodyBrands, let p = ParodyBrands.name(for: card.make, slug: card.logoSlug) { return p }
        return card.make
    }
}
