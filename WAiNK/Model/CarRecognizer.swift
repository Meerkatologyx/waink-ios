import Accelerate
import CoreML
import Foundation
import Vision

/// Free, offline car identification, from two models that run on the iPhone's Neural Engine:
///  1. VehicleClassifier: an EfficientNet-B4 trained on VMMRdb photos (8,949 make/model/year
///     classes, 1913-2020). Very good at the cars it knows, blind to anything newer.
///  2. CarCLIP: SigLIP, an image-text model, matched against the name of every model sold in the
///     US (1992 to the current model year, from us-car-models-data, CC BY 4.0), so it knows new cars too.
/// Their make+model votes are blended; the weight comes from the build's own accuracy test.
final class CarRecognizer {
    static let shared = CarRecognizer()

    struct Guess {
        let make: String
        let model: String
        let year: Int
        let body: String
        /// Blended probability of the make+model (all years summed).
        let confidence: Double
    }

    enum Failure: LocalizedError {
        case modelMissing
        var errorDescription: String? { "The car recognition model is missing from this build." }
    }

    private let queue = DispatchQueue(label: "waink.recognizer", qos: .userInitiated)
    private var loaded = false
    /// True once the models are loaded (the first load after an install can take a while).
    private(set) var isReady = false
    private var classifier: VNCoreMLModel?
    private var clip: VNCoreMLModel?
    private var clipLabels: [String] = []
    private var clipText: [Float] = [] // N x dim, unit rows
    private var clipDim = 0
    private var clipScale: Float = 100
    /// Weight on the VMMRdb classifier (the rest goes to CarCLIP).
    private var blend = 0.5

    /// Loads the models in the background so the first scan isn't slow.
    func preload() {
        queue.async { self.load() }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        let config = MLModelConfiguration()
        config.computeUnits = .all
        if let url = Bundle.main.url(forResource: "VehicleClassifier", withExtension: "mlmodelc"),
           let ml = try? MLModel(contentsOf: url, configuration: config) {
            classifier = try? VNCoreMLModel(for: ml)
        }
        if let url = Bundle.main.url(forResource: "CarCLIP", withExtension: "mlmodelc"),
           let ml = try? MLModel(contentsOf: url, configuration: config),
           let labelsURL = Bundle.main.url(forResource: "car_labels", withExtension: "json"),
           let textURL = Bundle.main.url(forResource: "car_text", withExtension: "bin"),
           let labelsData = try? Data(contentsOf: labelsURL),
           let meta = (try? JSONSerialization.jsonObject(with: labelsData)) as? [String: Any],
           let labels = meta["labels"] as? [String],
           let dim = meta["dim"] as? Int,
           let half = try? Data(contentsOf: textURL, options: .mappedIfSafe),
           half.count == labels.count * dim * 2 {
            var floats = [Float](repeating: 0, count: labels.count * dim)
            let total = floats.count
            half.withUnsafeBytes { src in
                floats.withUnsafeMutableBytes { dst in
                    var s = vImage_Buffer(data: UnsafeMutableRawPointer(mutating: src.baseAddress!), height: 1,
                                          width: vImagePixelCount(total), rowBytes: total * 2)
                    var d = vImage_Buffer(data: dst.baseAddress!, height: 1,
                                          width: vImagePixelCount(total), rowBytes: total * 4)
                    _ = vImageConvert_Planar16FtoPlanarF(&s, &d, vImage_Flags(kvImageNoFlags))
                }
            }
            clip = try? VNCoreMLModel(for: ml)
            clipLabels = labels
            clipText = floats
            clipDim = dim
            clipScale = Float(meta["scale"] as? Double ?? 100)
            if let b = meta["blend"] as? Double { blend = b }
        }
        if classifier == nil { blend = 0 }
        if clip == nil { blend = 1 }
        isReady = true
    }

    /// Identifies the car in the middle of a portrait camera frame. Returns nil if nothing car-like is there.
    /// `photo` and `names` pick which of the two models take part. `focus` is where the car is
    /// (fractions, top-left origin); without it the models look around the middle of the frame.
    func identify(_ pb: CVPixelBuffer, photo: Bool = true, names: Bool = true, focus: CGRect? = nil) async throws -> Guess? {
        try await withCheckedThrowingContinuation { cont in
            queue.async {
                self.load()
                let usePhoto = photo && self.classifier != nil
                let useNames = names && self.clip != nil
                guard usePhoto || useNames else {
                    cont.resume(throwing: Failure.modelMissing)
                    return
                }
                cont.resume(returning: self.run(pb, photo: usePhoto, names: useNames, focus: focus))
            }
        }
    }

    // MARK: Running

    private struct Vote {
        var total = 0.0
        var bestP = 0.0
        var make = ""
        var model = ""
        var y0 = 0
        var y1 = 0
        var body = ""
    }

    private func run(_ pb: CVPixelBuffer, photo: Bool, names: Bool, focus: CGRect?) -> Guess? {
        let w = CGFloat(CVPixelBufferGetWidth(pb))
        let h = CGFloat(CVPixelBufferGetHeight(pb))
        let aspect = w / h // < 1 for portrait frames

        // Crops for each model: around the car when we know where it is, else around the reticle.
        let classifyROIs: [CGRect]
        let matchROIs: [CGRect]
        if let f = focus {
            classifyROIs = [Self.vision(Self.padded(f, 0.15)), Self.vision(Self.padded(f, 0.04))]
            matchROIs = [Self.vision(Self.square(f, pad: 0.15, aspect: aspect)), Self.vision(Self.square(f, pad: 0.03, aspect: aspect))]
        } else {
            classifyROIs = [Self.centered(width: 1.0, height: min(1, 0.75 * aspect)),
                            Self.centered(width: 0.82, height: min(1, 0.82 * aspect))]
            matchROIs = [Self.centered(width: 1.0, height: min(1, aspect)),
                         Self.centered(width: 0.72, height: min(1, 0.72 * aspect))]
        }

        let vmmr: [String: Vote] = photo ? (classifier.map { classify($0, pb, rois: classifyROIs) } ?? [:]) : [:]
        let named: [String: Vote] = names ? (clip.map { match($0, pb, rois: matchROIs) } ?? [:]) : [:]
        // Only one model switched on: it gets the whole vote.
        let blend = photo && names ? self.blend : (photo ? 1.0 : 0.0)

        var bestKey = ""
        var bestScore = 0.0
        for key in Set(vmmr.keys).union(named.keys) {
            let score = blend * (vmmr[key]?.total ?? 0) + (1 - blend) * (named[key]?.total ?? 0)
            if score > bestScore {
                bestScore = score
                bestKey = key
            }
        }
        guard bestScore >= 0.05 else { return nil }
        let v = vmmr[bestKey]
        let n = named[bestKey]

        // Year: the classifier's exact year when it fits NHTSA's range (or there is no range),
        // otherwise a year from the range the name matcher chose.
        var year = v?.y0 ?? 0
        if let n, year < n.y0 || year > n.y1 {
            year = n.y1 > 2020 ? n.y1 : (n.y0 + n.y1) / 2
        }
        let make = n?.make ?? v?.make ?? ""
        let model = n?.model ?? v?.model ?? ""
        return Guess(make: make, model: model, year: year, body: v?.body ?? "", confidence: bestScore)
    }

    private static func key(_ make: String, _ model: String) -> String {
        func clean(_ s: String) -> String { String(s.lowercased().filter { $0.isLetter || $0.isNumber }) }
        return clean(make) + "|" + clean(model)
    }

    private static func centered(width: CGFloat, height: CGFloat) -> CGRect {
        CGRect(x: (1 - width) / 2, y: (1 - height) / 2, width: width, height: height)
    }

    private static let unit = CGRect(x: 0, y: 0, width: 1, height: 1)

    /// A box grown by `pad` of its size on every side, kept inside the frame.
    static func padded(_ r: CGRect, _ pad: CGFloat) -> CGRect {
        r.insetBy(dx: -r.width * pad, dy: -r.height * pad).intersection(unit)
    }

    /// A square (in pixels) around the box, as fractions, slid back inside the frame where it can be.
    private static func square(_ r: CGRect, pad: CGFloat, aspect: CGFloat) -> CGRect {
        // In pixels a fraction of the width is `aspect` times a fraction of the height.
        let sidePx = max(r.width * aspect, r.height) * (1 + 2 * pad) // in units of frame height
        var w = min(1, sidePx / aspect)
        var h = min(1, sidePx)
        let px = min(w * aspect, h) // stay square if one side hit the edge
        w = px / aspect
        h = px
        let x = min(max(r.midX - w / 2, 0), 1 - w)
        let y = min(max(r.midY - h / 2, 0), 1 - h)
        return CGRect(x: x, y: y, width: w, height: h)
    }

    /// Top-left fractions -> Vision's bottom-left normalized rect.
    private static func vision(_ r: CGRect) -> CGRect {
        CGRect(x: r.minX, y: 1 - r.maxY, width: r.width, height: r.height)
    }

    /// VMMRdb classifier: two crops around the reticle, averaged, summed per make+model.
    private func classify(_ model: VNCoreMLModel, _ pb: CVPixelBuffer, rois: [CGRect]) -> [String: Vote] {
        var probs: [String: Double] = [:]
        for roi in rois {
            let request = VNCoreMLRequest(model: model)
            request.imageCropAndScaleOption = .scaleFill // trained on squashed 380x380 images
            request.regionOfInterest = roi
            try? VNImageRequestHandler(cvPixelBuffer: pb, orientation: .up, options: [:]).perform([request])
            for obs in (request.results as? [VNClassificationObservation]) ?? [] where obs.confidence > 0.0005 {
                probs[obs.identifier, default: 0] += Double(obs.confidence) / Double(rois.count)
            }
        }
        var votes: [String: Vote] = [:]
        for (label, p) in probs {
            let parts = label.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            guard parts.count >= 3 else { continue }
            let k = Self.key(parts[0], parts[1])
            var v = votes[k] ?? Vote()
            v.total += p
            if p > v.bestP {
                v.bestP = p
                v.make = parts[0]
                v.model = parts[1]
                v.y0 = Int(parts[2]) ?? 0
                v.y1 = v.y0
                v.body = parts.count > 3 ? parts[3] : ""
            }
            votes[k] = v
        }
        return votes
    }

    /// CarCLIP: image embedding vs every US model name, softmax, summed per make+model.
    private func match(_ model: VNCoreMLModel, _ pb: CVPixelBuffer, rois: [CGRect]) -> [String: Vote] {
        let n = clipLabels.count
        let dim = clipDim
        guard n > 0, dim > 0 else { return [:] }
        var emb = [Float](repeating: 0, count: dim)
        var used = 0
        for roi in rois {
            let request = VNCoreMLRequest(model: model)
            request.imageCropAndScaleOption = .scaleFill
            request.regionOfInterest = roi
            try? VNImageRequestHandler(cvPixelBuffer: pb, orientation: .up, options: [:]).perform([request])
            guard let arr = (request.results?.first as? VNCoreMLFeatureValueObservation)?.featureValue.multiArrayValue,
                  arr.count == dim else { continue }
            for i in 0..<dim { emb[i] += arr[i].floatValue }
            used += 1
        }
        guard used > 0 else { return [:] }
        var sq: Float = 0
        vDSP_svesq(emb, 1, &sq, vDSP_Length(dim))
        var inv = 1 / max(sq.squareRoot(), 1e-6)
        vDSP_vsmul(emb, 1, &inv, &emb, 1, vDSP_Length(dim))

        // Scores = text (n x dim) . emb (dim x 1), then a softmax at the model's temperature.
        var scores = [Float](repeating: 0, count: n)
        vDSP_mmul(clipText, 1, emb, 1, &scores, 1, vDSP_Length(n), 1, vDSP_Length(dim))
        var scale = clipScale
        vDSP_vsmul(scores, 1, &scale, &scores, 1, vDSP_Length(n))
        var maxS: Float = 0
        vDSP_maxv(scores, 1, &maxS, vDSP_Length(n))
        var negMax = -maxS
        vDSP_vsadd(scores, 1, &negMax, &scores, 1, vDSP_Length(n))
        var expd = [Float](repeating: 0, count: n)
        var count = Int32(n)
        vvexpf(&expd, scores, &count)
        var sum: Float = 0
        vDSP_sve(expd, 1, &sum, vDSP_Length(n))

        var votes: [String: Vote] = [:]
        for i in 0..<n {
            let p = Double(expd[i] / sum)
            guard p > 0.0005 else { continue }
            let parts = clipLabels[i].split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            guard parts.count >= 4 else { continue }
            let k = Self.key(parts[0], parts[1])
            var v = votes[k] ?? Vote()
            v.total += p
            if p > v.bestP {
                v.bestP = p
                v.make = parts[0]
                v.model = parts[1]
                v.y0 = Int(parts[2]) ?? 0
                v.y1 = Int(parts[3]) ?? v.y0
            }
            votes[k] = v
        }
        return votes
    }
}
