@preconcurrency import AVFoundation
import SwiftUI

/// Thin wrapper around a photo capture session. Session work happens on `queue`, never on the main thread.
@MainActor @Observable
final class Camera {
    enum Status { case idle, running, denied, unavailable }
    private(set) var status = Status.idle
    private(set) var hasTorch = false
    var torch = false { didSet { applyTorch() } }

    @ObservationIgnored nonisolated let session = AVCaptureSession()
    @ObservationIgnored private nonisolated let output = AVCapturePhotoOutput()
    @ObservationIgnored private nonisolated let queue = DispatchQueue(label: "app.boxapp.camera")
    @ObservationIgnored private var device: AVCaptureDevice?
    @ObservationIgnored private var rotation: AVCaptureDevice.RotationCoordinator?
    @ObservationIgnored private var inFlight: [Int64: PhotoReceiver] = [:]

    func start() async {
        guard await AVCaptureDevice.requestAccess(for: .video) else { status = .denied; return }
        if device == nil, !configure() { status = .unavailable; return }
        let session = session
        queue.async { if !session.isRunning { session.startRunning() } }
        status = .running
    }

    func stop() {
        torch = false
        let session = session
        queue.async { if session.isRunning { session.stopRunning() } }
        if status == .running { status = .idle }
    }

    private func configure() -> Bool {
        // Multi-lens devices switch to the macro lens by themselves, which helps with labels.
        let types: [AVCaptureDevice.DeviceType] = [.builtInTripleCamera, .builtInDualWideCamera, .builtInWideAngleCamera]
        guard let device = AVCaptureDevice.DiscoverySession(deviceTypes: types, mediaType: .video, position: .back).devices.first,
              let input = try? AVCaptureDeviceInput(device: device) else { return false }
        session.beginConfiguration()
        defer { session.commitConfiguration() }
        session.sessionPreset = .photo
        guard session.canAddInput(input), session.canAddOutput(output) else { return false }
        session.addInput(input)
        session.addOutput(output)
        output.maxPhotoQualityPrioritization = .balanced
        // Virtual devices start at the ultra-wide lens; begin at the normal 1x view instead.
        if let normal = device.virtualDeviceSwitchOverVideoZoomFactors.first, (try? device.lockForConfiguration()) != nil {
            device.videoZoomFactor = CGFloat(truncating: normal)
            device.unlockForConfiguration()
        }
        self.device = device
        hasTorch = device.hasTorch
        rotation = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: nil)
        return true
    }

    private func applyTorch() {
        guard let device, device.hasTorch, (try? device.lockForConfiguration()) != nil else { return }
        device.torchMode = torch ? .on : .off
        device.unlockForConfiguration()
    }

    func capture() async throws -> Data {
        guard status == .running else { throw AppError("Camera is not ready") }
        let photo = AVCapturePhotoSettings()
        photo.photoQualityPrioritization = .balanced
        let id = photo.uniqueID
        let angle = rotation?.videoRotationAngleForHorizonLevelCapture ?? 90
        defer { inFlight[id] = nil }
        return try await withCheckedThrowingContinuation { continuation in
            let receiver = PhotoReceiver(continuation)
            inFlight[id] = receiver
            let output = output
            queue.async {
                guard let connection = output.connection(with: .video), connection.isActive else {
                    receiver.finish(.failure(AppError("Camera is not ready")))
                    return
                }
                if connection.isVideoRotationAngleSupported(angle) { connection.videoRotationAngle = angle }
                output.capturePhoto(with: photo, delegate: receiver)
            }
        }
    }
}

/// Callbacks arrive on the capture queue; the lock guarantees the continuation resumes exactly once.
private final class PhotoReceiver: NSObject, AVCapturePhotoCaptureDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Data, any Error>?

    init(_ continuation: CheckedContinuation<Data, any Error>) { self.continuation = continuation }

    func finish(_ result: Result<Data, any Error>) {
        let waiting = lock.withLock { defer { continuation = nil }; return continuation }
        waiting?.resume(with: result)
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: (any Error)?) {
        if let error { finish(.failure(error)) }
        else if let data = photo.fileDataRepresentation() { finish(.success(data)) }
        else { finish(.failure(AppError("The camera returned no photo"))) }
    }

    func photoOutput(_ output: AVCapturePhotoOutput, didFinishCaptureFor settings: AVCaptureResolvedPhotoSettings, error: (any Error)?) {
        finish(.failure(error ?? AppError("The camera returned no photo")))
    }
}

struct CameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.preview.session = session
        view.preview.videoGravity = .resizeAspectFill
        return view
    }

    func updateUIView(_ view: PreviewView, context: Context) {}
}
