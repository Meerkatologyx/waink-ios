import SwiftUI
import UIKit

/// Lens buttons like the Camera app (.5, 1x, 2, 5...). The active one shows the live zoom.
struct ZoomControl: View {
    @ObservedObject var camera: CameraController

    private func label(_ v: CGFloat) -> String {
        let s = v < 1 ? String(format: "%.1f", v).replacingOccurrences(of: "0.", with: ".")
            : (v == v.rounded() ? String(format: "%.0f", v) : String(format: "%.1f", v))
        return s
    }

    /// The stop the current zoom belongs to (the highest stop at or below it).
    private var activeStop: CGFloat {
        camera.lensStops.last(where: { $0 <= camera.zoom + 0.01 }) ?? camera.lensStops.first ?? 1
    }

    var body: some View {
        HStack(spacing: 4) {
            ForEach(camera.lensStops, id: \.self) { stop in
                let active = stop == activeStop
                Button {
                    UISelectionFeedbackGenerator().selectionChanged()
                    camera.setZoom(stop, animated: true)
                } label: {
                    Text(active ? label(camera.zoom) + "×" : label(stop))
                        .font(W.font(active ? 15 : 13))
                        .baselineOffset(-1.5)
                        .foregroundStyle(active ? Color.black : Color.white)
                        .frame(width: active ? 40 : 32, height: active ? 40 : 32)
                        .background(Circle().fill(active ? Color.white : Color.black.opacity(0.35)))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(Capsule().fill(Color.black.opacity(0.35)))
        .animation(.easeOut(duration: 0.15), value: activeStop)
    }
}
