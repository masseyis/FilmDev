import SwiftUI
@preconcurrency import AVFoundation
import MetalKit
import CoreImage
import CoreImage.CIFilterBuiltins
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Camera capture view using AVFoundation for photographing film negatives.
/// Supports a real-time inverted B&W preview so users can see the positive
/// image while composing the shot.
struct CameraView: View {
    @Binding var capturedImage: PlatformImage?
    @Environment(\.dismiss) private var dismiss
    
    var body: some View {
        ZStack {
            CameraPreviewContainer(capturedImage: $capturedImage, dismiss: dismiss)
                .ignoresSafeArea()
        }
    }
}

#if os(iOS)
/// Container that manages the AVCaptureSession and provides camera controls.
private struct CameraPreviewContainer: UIViewControllerRepresentable {
    @Binding var capturedImage: UIImage?
    let dismiss: DismissAction
    
    func makeUIViewController(context: Context) -> CameraViewController {
        let vc = CameraViewController()
        vc.delegate = context.coordinator
        return vc
    }
    
    func updateUIViewController(_ uiViewController: CameraViewController, context: Context) {}
    
    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }
    
    @MainActor
    class Coordinator: NSObject, CameraViewControllerDelegate {
        let parent: CameraPreviewContainer
        
        init(parent: CameraPreviewContainer) {
            self.parent = parent
        }
        
        func didCapture(image: UIImage) {
            parent.capturedImage = image
            parent.dismiss()
        }
        
        func didCancel() {
            parent.dismiss()
        }
    }
}

// MARK: - iOS Camera ViewController

@MainActor
protocol CameraViewControllerDelegate: AnyObject {
    func didCapture(image: UIImage)
    func didCancel()
}

class CameraViewController: UIViewController {
    weak var delegate: CameraViewControllerDelegate?
    
    private let captureSession = AVCaptureSession()
    private var photoOutput = AVCapturePhotoOutput()
    private var videoDataOutput = AVCaptureVideoDataOutput()
    
    // Preview rendering
    private var metalView: MTKView!
    private var metalDevice: MTLDevice!
    private var metalCommandQueue: MTLCommandQueue!
    private let ciContext: CIContext = {
        guard let device = MTLCreateSystemDefaultDevice() else {
            return CIContext()
        }
        return CIContext(mtlDevice: device)
    }()
    
    // Current frame for rendering
    private var currentCIImage: CIImage?
    
    // Filter state
    private var isInvertedPreview = true
    private let invertFilter = CIFilter.colorInvert()
    private let desatFilter: CIFilter = {
        let f = CIFilter.colorControls()
        f.saturation = 0
        return f
    }()
    
    // UI elements
    private let shutterButton = UIButton(type: .system)
    private let cancelButton = UIButton(type: .system)
    private let flashButton = UIButton(type: .system)
    private let previewToggle = UIButton(type: .system)
    private var flashMode: AVCaptureDevice.FlashMode = .off
    
    // Video processing queue
    private let videoQueue = DispatchQueue(label: "com.filmdev.videoProcessing", qos: .userInteractive)
    
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        setupMetal()
        setupCamera()
        setupUI()
    }
    
    // MARK: - Metal Setup
    
    private func setupMetal() {
        metalDevice = MTLCreateSystemDefaultDevice()
        metalCommandQueue = metalDevice?.makeCommandQueue()
        
        metalView = MTKView(frame: view.bounds, device: metalDevice)
        metalView.delegate = self
        metalView.isPaused = true // We drive renders manually
        metalView.enableSetNeedsDisplay = false
        metalView.framebufferOnly = false
        metalView.contentMode = .scaleAspectFill
        metalView.clipsToBounds = true
        
        // Match screen content scale
        if let window = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene }).first?.windows.first {
            metalView.contentScaleFactor = window.screen.scale
        }
        
        view.addSubview(metalView)
        metalView.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            metalView.topAnchor.constraint(equalTo: view.topAnchor),
            metalView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            metalView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            metalView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
    }
    
    // MARK: - Camera Setup
    
    private func setupCamera() {
        captureSession.sessionPreset = .photo
        
        guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let input = try? AVCaptureDeviceInput(device: camera) else {
            return
        }
        
        if captureSession.canAddInput(input) {
            captureSession.addInput(input)
        }
        
        // Photo output
        if captureSession.canAddOutput(photoOutput) {
            captureSession.addOutput(photoOutput)
        }
        
        // Video data output
        videoDataOutput.setSampleBufferDelegate(self, queue: videoQueue)
        videoDataOutput.alwaysDiscardsLateVideoFrames = true
        videoDataOutput.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
        ]
        
        if captureSession.canAddOutput(videoDataOutput) {
            captureSession.addOutput(videoDataOutput)
        }
        
        // Portrait orientation
        if let connection = videoDataOutput.connection(with: .video) {
            if connection.isVideoRotationAngleSupported(90) {
                connection.videoRotationAngle = 90
            }
        }
        
        let session = captureSession
        DispatchQueue.global(qos: .userInitiated).async {
            session.startRunning()
        }
    }
    
    // MARK: - UI Setup
    
    private func setupUI() {
        // Shutter button
        let shutterSize: CGFloat = 72
        shutterButton.translatesAutoresizingMaskIntoConstraints = false
        shutterButton.layer.cornerRadius = shutterSize / 2
        shutterButton.layer.borderWidth = 4
        shutterButton.layer.borderColor = UIColor.white.cgColor
        shutterButton.backgroundColor = UIColor.white.withAlphaComponent(0.3)
        shutterButton.addTarget(self, action: #selector(capturePhoto), for: .touchUpInside)
        view.addSubview(shutterButton)
        
        // Cancel button
        cancelButton.translatesAutoresizingMaskIntoConstraints = false
        cancelButton.setTitle("Cancel", for: .normal)
        cancelButton.setTitleColor(.white, for: .normal)
        cancelButton.titleLabel?.font = .systemFont(ofSize: 17, weight: .medium)
        cancelButton.addTarget(self, action: #selector(cancelTapped), for: .touchUpInside)
        view.addSubview(cancelButton)
        
        // Flash button
        flashButton.translatesAutoresizingMaskIntoConstraints = false
        flashButton.setImage(UIImage(systemName: "bolt.slash.fill"), for: .normal)
        flashButton.tintColor = .white
        flashButton.addTarget(self, action: #selector(toggleFlash), for: .touchUpInside)
        view.addSubview(flashButton)
        
        // Preview toggle button
        previewToggle.translatesAutoresizingMaskIntoConstraints = false
        updatePreviewToggleAppearance()
        previewToggle.addTarget(self, action: #selector(togglePreviewMode), for: .touchUpInside)
        view.addSubview(previewToggle)
        
        // Guide overlay label
        let guideLabel = UILabel()
        guideLabel.translatesAutoresizingMaskIntoConstraints = false
        guideLabel.text = "Position the negative within the frame"
        guideLabel.textColor = UIColor.white.withAlphaComponent(0.7)
        guideLabel.font = .systemFont(ofSize: 14, weight: .medium)
        guideLabel.textAlignment = .center
        view.addSubview(guideLabel)
        
        // Mode indicator
        let modeLabel = UILabel()
        modeLabel.translatesAutoresizingMaskIntoConstraints = false
        modeLabel.tag = 999
        updateModeLabel(modeLabel)
        view.addSubview(modeLabel)
        
        NSLayoutConstraint.activate([
            shutterButton.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            shutterButton.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -30),
            shutterButton.widthAnchor.constraint(equalToConstant: shutterSize),
            shutterButton.heightAnchor.constraint(equalToConstant: shutterSize),
            
            cancelButton.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 20),
            cancelButton.centerYAnchor.constraint(equalTo: shutterButton.centerYAnchor),
            
            flashButton.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -20),
            flashButton.centerYAnchor.constraint(equalTo: shutterButton.centerYAnchor),
            flashButton.widthAnchor.constraint(equalToConstant: 44),
            flashButton.heightAnchor.constraint(equalToConstant: 44),
            
            previewToggle.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -16),
            previewToggle.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
            previewToggle.widthAnchor.constraint(equalToConstant: 44),
            previewToggle.heightAnchor.constraint(equalToConstant: 44),
            
            guideLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            guideLabel.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 16),
            
            modeLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            modeLabel.bottomAnchor.constraint(equalTo: shutterButton.topAnchor, constant: -16),
        ])
    }
    
    private func updatePreviewToggleAppearance() {
        let icon = isInvertedPreview ? "circle.righthalf.filled" : "circle.lefthalf.filled"
        previewToggle.setImage(UIImage(systemName: icon, withConfiguration: UIImage.SymbolConfiguration(pointSize: 22)), for: .normal)
        previewToggle.tintColor = isInvertedPreview ? .systemYellow : .white
    }
    
    private func updateModeLabel(_ label: UILabel) {
        label.text = isInvertedPreview ? "POSITIVE PREVIEW" : "RAW NEGATIVE"
        label.textColor = isInvertedPreview
            ? UIColor.systemYellow.withAlphaComponent(0.8)
            : UIColor.white.withAlphaComponent(0.6)
    }
    
    @objc private func capturePhoto() {
        let settings = AVCapturePhotoSettings()
        settings.flashMode = flashMode
        photoOutput.capturePhoto(with: settings, delegate: self)
    }
    
    @objc private func cancelTapped() {
        captureSession.stopRunning()
        delegate?.didCancel()
    }
    
    @objc private func toggleFlash() {
        switch flashMode {
        case .off:
            flashMode = .on
            flashButton.setImage(UIImage(systemName: "bolt.fill"), for: .normal)
        case .on:
            flashMode = .auto
            flashButton.setImage(UIImage(systemName: "bolt.badge.automatic.fill"), for: .normal)
        default:
            flashMode = .off
            flashButton.setImage(UIImage(systemName: "bolt.slash.fill"), for: .normal)
        }
    }
    
    @objc private func togglePreviewMode() {
        isInvertedPreview.toggle()
        updatePreviewToggleAppearance()
        if let label = view.viewWithTag(999) as? UILabel {
            updateModeLabel(label)
        }
    }
    
    // Shared logic helpers
    func handleSampleBuffer(_ sampleBuffer: CMSampleBuffer) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        var ciImage = CIImage(cvPixelBuffer: pixelBuffer)
        
        if isInvertedPreview {
            invertFilter.inputImage = ciImage
            if let inverted = invertFilter.outputImage {
                desatFilter.setValue(inverted, forKey: kCIInputImageKey)
                if let gray = desatFilter.outputImage {
                    ciImage = gray
                }
            }
        }
        currentCIImage = ciImage
        DispatchQueue.main.async { [weak self] in
            self?.metalView.draw()
        }
    }
}

extension CameraViewController: @preconcurrency AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        handleSampleBuffer(sampleBuffer)
    }
}

extension CameraViewController: MTKViewDelegate {
    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
    
    func draw(in view: MTKView) {
        guard let ciImage = currentCIImage,
              let currentDrawable = view.currentDrawable,
              let commandBuffer = metalCommandQueue?.makeCommandBuffer() else { return }
        
        let drawableSize = view.drawableSize
        let imageSize = ciImage.extent.size
        
        let scaleX = drawableSize.width / imageSize.width
        let scaleY = drawableSize.height / imageSize.height
        let scale = max(scaleX, scaleY)
        
        let scaledWidth = imageSize.width * scale
        let scaledHeight = imageSize.height * scale
        let offsetX = (drawableSize.width - scaledWidth) / 2
        let offsetY = (drawableSize.height - scaledHeight) / 2
        
        let scaledImage = ciImage
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            .transformed(by: CGAffineTransform(translationX: offsetX, y: offsetY))
        
        let destination = CIRenderDestination(
            width: Int(drawableSize.width),
            height: Int(drawableSize.height),
            pixelFormat: view.colorPixelFormat,
            commandBuffer: commandBuffer,
            mtlTextureProvider: { currentDrawable.texture }
        )
        
        try? ciContext.startTask(toRender: scaledImage, to: destination)
        commandBuffer.present(currentDrawable)
        commandBuffer.commit()
    }
}

extension CameraViewController: AVCapturePhotoCaptureDelegate {
    nonisolated func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        guard let data = photo.fileDataRepresentation(), let image = UIImage(data: data) else { return }
        DispatchQueue.main.async { [weak self] in
            self?.captureSession.stopRunning()
            self?.delegate?.didCapture(image: image)
        }
    }
}

#else
// MARK: - macOS Camera ViewController

private struct CameraPreviewContainer: NSViewControllerRepresentable {
    @Binding var capturedImage: NSImage?
    let dismiss: DismissAction
    
    func makeNSViewController(context: Context) -> CameraViewController {
        let vc = CameraViewController()
        vc.delegate = context.coordinator
        return vc
    }
    
    func updateNSViewController(_ nsViewController: CameraViewController, context: Context) {}
    
    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }
    
    @MainActor
    class Coordinator: NSObject, CameraViewControllerDelegate {
        let parent: CameraPreviewContainer
        
        init(parent: CameraPreviewContainer) {
            self.parent = parent
        }
        
        func didCapture(image: NSImage) {
            parent.capturedImage = image
            parent.dismiss()
        }
        
        func didCancel() {
            parent.dismiss()
        }
    }
}

@MainActor
protocol CameraViewControllerDelegate: AnyObject {
    func didCapture(image: NSImage)
    func didCancel()
}

class CameraViewController: NSViewController {
    weak var delegate: CameraViewControllerDelegate?
    
    private let captureSession = AVCaptureSession()
    private var photoOutput = AVCapturePhotoOutput()
    private var videoDataOutput = AVCaptureVideoDataOutput()
    
    // Preview
    private var metalView: MTKView!
    private var metalDevice: MTLDevice!
    private var metalCommandQueue: MTLCommandQueue!
    private let ciContext: CIContext = {
        guard let device = MTLCreateSystemDefaultDevice() else { return CIContext() }
        return CIContext(mtlDevice: device)
    }()
    
    private var currentCIImage: CIImage?
    private var isInvertedPreview = true
    private let invertFilter = CIFilter.colorInvert()
    private let desatFilter: CIFilter = {
        let f = CIFilter.colorControls()
        f.saturation = 0
        return f
    }()
    
    private let videoQueue = DispatchQueue(label: "com.filmdev.videoProcessing", qos: .userInteractive)
    
    override func loadView() {
        view = NSView()
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.black.cgColor
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        setupMetal()
        setupCamera()
        setupUI()
    }
    
    private func setupMetal() {
        metalDevice = MTLCreateSystemDefaultDevice()
        metalCommandQueue = metalDevice?.makeCommandQueue()
        
        metalView = MTKView(frame: view.bounds, device: metalDevice)
        metalView.delegate = self
        metalView.isPaused = true
        metalView.enableSetNeedsDisplay = false
        metalView.framebufferOnly = false
        metalView.autoresizingMask = [.width, .height]
        
        view.addSubview(metalView)
    }
    
    private func setupCamera() {
        captureSession.sessionPreset = .photo
        guard let camera = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: camera) else { return }
        
        if captureSession.canAddInput(input) { captureSession.addInput(input) }
        if captureSession.canAddOutput(photoOutput) { captureSession.addOutput(photoOutput) }
        
        videoDataOutput.setSampleBufferDelegate(self, queue: videoQueue)
        videoDataOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        if captureSession.canAddOutput(videoDataOutput) { captureSession.addOutput(videoDataOutput) }
        
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            self?.captureSession.startRunning()
        }
    }
    
    private func setupUI() {
        let shutterButton = NSButton(title: "", target: self, action: #selector(capturePhoto))
        shutterButton.bezelStyle = .circular
        shutterButton.title = "Capture" // Temporary visual style
        shutterButton.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(shutterButton)
        
        let cancelButton = NSButton(title: "Cancel", target: self, action: #selector(cancelTapped))
        cancelButton.bezelStyle = .rounded
        cancelButton.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(cancelButton)
        
        NSLayoutConstraint.activate([
            shutterButton.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            shutterButton.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -30),
            shutterButton.widthAnchor.constraint(equalToConstant: 80),
            shutterButton.heightAnchor.constraint(equalToConstant: 40),
            
            cancelButton.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 20),
            cancelButton.centerYAnchor.constraint(equalTo: shutterButton.centerYAnchor),
        ])
    }
    
    @objc private func capturePhoto() {
        let settings = AVCapturePhotoSettings()
        photoOutput.capturePhoto(with: settings, delegate: self)
    }
    
    @objc private func cancelTapped() {
        captureSession.stopRunning()
        delegate?.didCancel()
    }
}

extension CameraViewController: @preconcurrency AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        var ciImage = CIImage(cvPixelBuffer: pixelBuffer)
        
        if isInvertedPreview {
            invertFilter.inputImage = ciImage
            if let inverted = invertFilter.outputImage {
                desatFilter.setValue(inverted, forKey: kCIInputImageKey)
                if let gray = desatFilter.outputImage { ciImage = gray }
            }
        }
        currentCIImage = ciImage
        DispatchQueue.main.async { [weak self] in self?.metalView.draw() }
    }
}

extension CameraViewController: MTKViewDelegate {
    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}
    
    func draw(in view: MTKView) {
        guard let ciImage = currentCIImage,
              let currentDrawable = view.currentDrawable,
              let commandBuffer = metalCommandQueue?.makeCommandBuffer() else { return }
        
        let drawableSize = view.drawableSize
        let imageSize = ciImage.extent.size
        
        let scaleX = drawableSize.width / imageSize.width
        let scaleY = drawableSize.height / imageSize.height
        let scale = max(scaleX, scaleY)
        
        let scaledWidth = imageSize.width * scale
        let scaledHeight = imageSize.height * scale
        let offsetX = (drawableSize.width - scaledWidth) / 2
        let offsetY = (drawableSize.height - scaledHeight) / 2
        
        let scaledImage = ciImage
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            .transformed(by: CGAffineTransform(translationX: offsetX, y: offsetY))
        
        let destination = CIRenderDestination(
            width: Int(drawableSize.width),
            height: Int(drawableSize.height),
            pixelFormat: view.colorPixelFormat,
            commandBuffer: commandBuffer,
            mtlTextureProvider: { currentDrawable.texture }
        )
        
        try? ciContext.startTask(toRender: scaledImage, to: destination)
        commandBuffer.present(currentDrawable)
        commandBuffer.commit()
    }
}

extension CameraViewController: AVCapturePhotoCaptureDelegate {
    nonisolated func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        guard let data = photo.fileDataRepresentation(), let image = NSImage(data: data) else { return }
        DispatchQueue.main.async { [weak self] in
            self?.captureSession.stopRunning()
            self?.delegate?.didCapture(image: image)
        }
    }
}
#endif
