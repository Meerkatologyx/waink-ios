import CoreML
import Foundation
import Vision

/// Free, offline car identification: an EfficientNet-B4 trained on VMMRdb (8,949 make/model/year
/// classes, 1913-2020), converted to Core ML at build time. Runs on the iPhone's Neural Engine.
final class CarRecognizer {
    static let shared = CarRecognizer()

    struct Guess {
        let make: String
        let model: String
        let year: Int
        let body: String
        /// Probability of the make+model (all years summed).
        let confidence: Double
    }

    enum Failure: LocalizedError {
        case modelMissing
        var errorDescription: String? { "The car recognition model is missing from this build." }
    }

    private let queue = DispatchQueue(label: "waink.recognizer", qos: .userInitiated)
    private var vnModel: VNCoreMLModel?

    /// Loads the model in the background so the first scan isn't slow.
    func preload() {
        queue.async { _ = self.load() }
    }

    private func load() -> VNCoreMLModel? {
        if let vnModel { return vnModel }
        guard let url = Bundle.main.url(forResource: "VehicleClassifier", withExtension: "mlmodelc") else { return nil }
        let config = MLModelConfiguration()
        config.computeUnits = .all
        guard let ml = try? MLModel(contentsOf: url, configuration: config),
              let vn = try? VNCoreMLModel(for: ml) else { return nil }
        vnModel = vn
        return vn
    }

    /// Identifies the car in the middle of a portrait camera frame. Returns nil if nothing car-like is there.
    func identify(_ pb: CVPixelBuffer) async throws -> Guess? {
        try await withCheckedThrowingContinuation { cont in
            queue.async {
                guard let model = self.load() else {
                    cont.resume(throwing: Failure.modelMissing)
                    return
                }
                cont.resume(returning: self.run(model, pb))
            }
        }
    }

    private func run(_ model: VNCoreMLModel, _ pb: CVPixelBuffer) -> Guess? {
        let w = CGFloat(CVPixelBufferGetWidth(pb))
        let h = CGFloat(CVPixelBufferGetHeight(pb))
        let aspect = w / h // < 1 for portrait frames

        // Two crops around the reticle (full width at 4:3, and a tighter square), averaged.
        let wide = Self.centered(width: 1.0, height: min(1, 0.75 * aspect))
        let tight = Self.centered(width: 0.82, height: min(1, 0.82 * aspect))

        var probs: [String: Double] = [:]
        for roi in [wide, tight] {
            let request = VNCoreMLRequest(model: model)
            request.imageCropAndScaleOption = .scaleFill // the model was trained on squashed 380x380 images
            request.regionOfInterest = roi
            let handler = VNImageRequestHandler(cvPixelBuffer: pb, orientation: .up, options: [:])
            try? handler.perform([request])
            for obs in (request.results as? [VNClassificationObservation]) ?? [] where obs.confidence > 0.0005 {
                probs[obs.identifier, default: 0] += Double(obs.confidence) / 2
            }
        }
        return Self.best(probs)
    }

    private static func centered(width: CGFloat, height: CGFloat) -> CGRect {
        CGRect(x: (1 - width) / 2, y: (1 - height) / 2, width: width, height: height)
    }

    /// Sums every year of each make+model, picks the strongest make+model, then its likeliest year.
    private static func best(_ probs: [String: Double]) -> Guess? {
        struct Entry { var total = 0.0; var bestYear = 0; var bestYearP = 0.0; var body = ""; var make = ""; var model = "" }
        var groups: [String: Entry] = [:]
        for (label, p) in probs {
            let parts = label.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            guard parts.count >= 3 else { continue }
            let key = (parts[0] + "|" + parts[1]).lowercased()
            var e = groups[key] ?? Entry()
            e.total += p
            e.make = parts[0]
            e.model = parts[1]
            if p > e.bestYearP {
                e.bestYearP = p
                e.bestYear = Int(parts[2]) ?? 0
                e.body = parts.count > 3 ? parts[3] : ""
            }
            groups[key] = e
        }
        guard let top = groups.values.max(by: { $0.total < $1.total }), top.total >= 0.05 else { return nil }
        return Guess(make: top.make, model: top.model, year: top.bestYear, body: top.body, confidence: top.total)
    }
}
