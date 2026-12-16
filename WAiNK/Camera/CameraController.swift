import AVFoundation
import CoreImage
import SwiftUI
import UIKit
import Vision

/// A cut-out of the scanned car, made by Vision's foreground instance mask (iOS 17).
/// Both images are portrait, the same aspect as the camera frame, with the car opaque.
struct CarMask {
    let fill: CGImage
    let edge: CGImage
}

/// Runs the back camera, keeps the newest frame, watches for vehicles and cuts out the car.
final class CameraController: NSObject, ObservableObject, AVCaptureVideoDataOutputSampleBufferDelegate {
    let session = AVCaptureSession()

    /// nil until the permission prompt has been answered.
    @Published var authorized: Bool?
    /// True while Vision sees a vehicle in the middle of the frame.
    @Published var vehicleInView = false

    private let sessionQueue = DispatchQueue(label: "waink.session")
    private let videoQueue = DispatchQueue(label: "waink.video")
    private let visionQueue = DispatchQueue(label: "waink.vision", qos: .userInitiated)
    private let output = AVCaptureVideoDataOutput()
    private let lock = NSLock()
    private var latest: CVPixelBuffer?
    private var configured = false
    private var lastClassify: CFAbsoluteTime = 0
    private var classifying = false
    private var hits = 0
    private var seen = false
    let ciContext = CIContext(options: [.cacheIntermediates: false])

    // MARK: Session

    func start() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            authorized = true
            run()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { ok in
                DispatchQueue.main.async {
                    self.authorized = ok
                    if ok { self.run() }
                }
            }
        default:
            authorized = false
        }
    }

    func stop() {
        sessionQueue.async {
            if self.session.isRunning { self.session.stopRunning() }
        }
    }

    private func run() {
        sessionQueue.async {
            if !self.configured { self.configure() }
            if self.configured, !self.session.isRunning { self.session.startRunning() }
        }
    }

    private func configure() {
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let input = try? AVCaptureDeviceInput(device: device) else { return }
        session.beginConfiguration()
        if session.canSetSessionPreset(.hd1920x1080) {
            session.sessionPreset = .hd1920x1080
        } else {
            session.sessionPreset = .high
        }
        if session.canAddInput(input) { session.addInput(input) }
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: videoQueue)
        if session.canAddOutput(output) { session.addOutput(output) }
        // Deliver portrait frames so the frame, the mask and the preview all share one orientation.
        if let c = output.connection(with: .video), c.isVideoRotationAngleSupported(90) {
            c.videoRotationAngle = 90
        }
        session.commitConfiguration()

        if (try? device.lockForConfiguration()) != nil {
            if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
            if device.isExposureModeSupported(.continuousAutoExposure) { device.exposureMode = .continuousAutoExposure }
            device.unlockForConfiguration()
        }
        configured = true
    }

    // MARK: Frames

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pb = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        lock.lock()
        latest = pb
        lock.unlock()

        let now = CFAbsoluteTimeGetCurrent()
        guard now - lastClassify > 0.35, !classifying else { return }
        lastClassify = now
        classifying = true
        visionQueue.async { [weak self] in
            self?.classify(pb)
            self?.videoQueue.async { self?.classifying = false }
        }
    }

    /// The newest camera frame (portrait, BGRA).
    func snapshot() -> CVPixelBuffer? {
        lock.lock()
        defer { lock.unlock() }
        return latest
    }

    // MARK: Vehicle detection

    private static let vehicleWords: Set<String> = [
        "car", "cars", "automobile", "vehicle", "truck", "suv", "van", "minivan", "jeep", "limousine",
        "convertible", "sportscar", "racecar", "sedan", "coupe", "hatchback", "pickup", "taxi", "bus",
        "motorcycle", "motorbike", "wheel", "tire", "tyre", "wagon", "roadster", "lowrider", "auto", "jeep", "hubcap",
        "bumper", "grille", "headlight", "minibus", "cab",
    ]

    private func classify(_ pb: CVPixelBuffer) {
        let request = VNClassifyImageRequest()
        // Only look at the middle of the frame, where the reticle is.
        request.regionOfInterest = CGRect(x: 0.0, y: 0.25, width: 1.0, height: 0.5)
        let handler = VNImageRequestHandler(cvPixelBuffer: pb, orientation: .up, options: [:])
        try? handler.perform([request])
        let results = request.results ?? []
        let found = results.contains { obs in
            guard obs.confidence > 0.08 else { return false }
            let words = obs.identifier.lowercased().split(whereSeparator: { $0 == "_" || $0 == " " || $0 == "-" })
            return words.contains { Self.vehicleWords.contains(String($0)) }
        }
        hits = found ? min(hits + 1, 3) : max(hits - 1, 0)
        // Hysteresis: two hits to lock on, a run of misses to let go.
        let next = hits >= 2 || (seen && hits > 0)
        seen = next
        DispatchQueue.main.async {
            if next != self.vehicleInView { self.vehicleInView = next }
        }
    }

    // MARK: Car cut-out

    /// Cuts the object nearest the reticle out of a frame. Calls back on the main queue.
    func makeMask(from pb: CVPixelBuffer, completion: @escaping (CarMask?) -> Void) {
        visionQueue.async {
            let mask = self.computeMask(pb)
            DispatchQueue.main.async { completion(mask) }
        }
    }

    private func computeMask(_ pb: CVPixelBuffer) -> CarMask? {
        let request = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(cvPixelBuffer: pb, orientation: .up, options: [:])
        do { try handler.perform([request]) } catch { return nil }
        guard let obs = request.results?.first, !obs.allInstances.isEmpty else { return nil }

        let instances = Self.instancesNearCenter(obs.instanceMask) ?? obs.allInstances
        guard let scaled = try? obs.generateScaledMaskForImage(forInstances: instances, from: handler) else { return nil }

        var base = CIImage(cvPixelBuffer: scaled)
        // Half resolution is plenty for an overlay and keeps the filters fast.
        base = base.transformed(by: CGAffineTransform(scaleX: 0.5, y: 0.5))
        let extent = base.extent.integral

        let fill = base.applyingFilter("CIMaskToAlpha")
        let edge = base
            .applyingFilter("CIMorphologyGradient", parameters: [kCIInputRadiusKey: 3.0])
            .cropped(to: extent)
            .applyingFilter("CIMaskToAlpha")

        guard let fillCG = ciContext.createCGImage(fill, from: extent),
              let edgeCG = ciContext.createCGImage(edge, from: extent) else { return nil }
        return CarMask(fill: fillCG, edge: edgeCG)
    }

    /// Picks the instance label that covers most of the reticle area.
    private static func instancesNearCenter(_ labels: CVPixelBuffer) -> IndexSet? {
        CVPixelBufferLockBaseAddress(labels, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(labels, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(labels) else { return nil }
        let w = CVPixelBufferGetWidth(labels)
        let h = CVPixelBufferGetHeight(labels)
        let row = CVPixelBufferGetBytesPerRow(labels)
        let bytes = base.assumingMemoryBound(to: UInt8.self)

        var counts: [UInt8: Int] = [:]
        let steps = 14
        for i in 0...steps {
            for j in 0...steps {
                let x = Int((0.26 + 0.48 * Double(i) / Double(steps)) * Double(w - 1))
                let y = Int((0.40 + 0.20 * Double(j) / Double(steps)) * Double(h - 1))
                let v = bytes[y * row + x]
                if v != 0 { counts[v, default: 0] += 1 }
            }
        }
        guard let best = counts.max(by: { $0.value < $1.value })?.key else { return nil }
        return IndexSet(integer: Int(best))
    }

    // MARK: Images

    func cgImage(from pb: CVPixelBuffer, maxEdge: CGFloat) -> CGImage? {
        let ci = CIImage(cvPixelBuffer: pb)
        let scale = min(1, maxEdge / max(ci.extent.width, ci.extent.height))
        let scaled = ci.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        return ciContext.createCGImage(scaled, from: scaled.extent.integral)
    }
}

/// The live camera feed, filling the screen.
struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }

    func makeUIView(context: Context) -> PreviewView {
        let v = PreviewView()
        v.backgroundColor = .black
        v.preview.session = session
        v.preview.videoGravity = .resizeAspectFill
        return v
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {
        if let c = uiView.preview.connection, c.isVideoRotationAngleSupported(90), c.videoRotationAngle != 90 {
            c.videoRotationAngle = 90
        }
    }
}
