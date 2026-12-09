import SwiftUI
import AVFoundation
import CoreImage
import Photos

enum CameraLens: String, CaseIterable, Identifiable {
    case ultraWide = "0.5x"
    case wide = "1x"

    var id: String { rawValue }
    var deviceType: AVCaptureDevice.DeviceType {
        switch self {
        case .ultraWide: return .builtInUltraWideCamera
        case .wide: return .builtInWideAngleCamera
        }
    }
}

@MainActor
final class CameraEngine: NSObject, ObservableObject {
    @Published var isCapturing = false
    @Published var statusText = "就緒 (純 Bayer RAW)"
    @Published var availableLUTs: [LUTItem] = []
    @Published var selectedLUT: LUTItem? = nil {
        didSet { syncPreviewLUT(selectedLUT) }
    }
    @Published var currentLens: CameraLens = .wide
    @Published var evBias: Float = 0.0
    @Published var hasUltraWide: Bool = false

    let renderer = MetalCameraRenderer()

    private let session = AVCaptureSession()
    private let photoOutput = AVCapturePhotoOutput()
    private let videoOutput = AVCaptureVideoDataOutput()
    private let sessionQueue = DispatchQueue(label: "cam.session.queue", qos: .userInitiated)
    private let videoQueue = DispatchQueue(label: "cam.video.queue", qos: .userInteractive)
    private let photoCIContext = CIContext(options: [.useSoftwareRenderer: false])

    private var currentDevice: AVCaptureDevice?
    private var currentInput: AVCaptureDeviceInput?

    // 僅在 videoQueue 上存取的即時預覽濾鏡，避免多執行緒競態
    nonisolated(unsafe) private var activePreviewFilter: CIFilter?
    // 記錄每次按下快門時對應的 LUT
    private let pendingLock = NSLock()
    nonisolated(unsafe) private var pendingCaptureLUTs: [Int64: LUTItem?] = [:]

    override init() {
        super.init()
        self.availableLUTs = LUTManager.loadAllBundleLUTs()
        self.hasUltraWide = AVCaptureDevice.default(.builtInUltraWideCamera, for: .video, position: .back) != nil
        checkPermissionsAndSetup()
    }

    private func checkPermissionsAndSetup() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            configureSession(lens: .wide)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                Task { @MainActor in
                    if granted {
                        self?.configureSession(lens: .wide)
                    } else {
                        self?.statusText = "請至設定開啟相機權限"
                    }
                }
            }
        default:
            statusText = "相機權限未開啟"
        }
    }

    private func configureSession(lens: CameraLens) {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.session.beginConfiguration()
            self.session.sessionPreset = .photo

            guard let device = AVCaptureDevice.default(lens.deviceType, for: .video, position: .back),
                  let input = try? AVCaptureDeviceInput(device: device) else {
                self.session.commitConfiguration()
                return
            }

            if self.session.canAddInput(input) {
                self.session.addInput(input)
                self.currentDevice = device
                self.currentInput = input
            }

            if self.session.canAddOutput(self.photoOutput) {
                self.session.addOutput(self.photoOutput)
                if #available(iOS 14.3, *) {
                    self.photoOutput.isAppleProRAWEnabled = false
                }
            }

            self.videoOutput.alwaysDiscardsLateVideoFrames = true
            self.videoOutput.videoSettings = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
            ]
            self.videoOutput.setSampleBufferDelegate(self, queue: self.videoQueue)
            if self.session.canAddOutput(self.videoOutput) {
                self.session.addOutput(self.videoOutput)
            }

            self.applyPortraitOrientation()
            self.session.commitConfiguration()
            self.session.startRunning()
        }
    }

    private func applyPortraitOrientation() {
        for output in [videoOutput, photoOutput] as [AVCaptureOutput] {
            guard let conn = output.connection(with: .video) else { continue }
            if #available(iOS 17.0, *) {
                if conn.isVideoRotationAngleSupported(90) {
                    conn.videoRotationAngle = 90
                }
            } else if conn.isVideoOrientationSupported {
                conn.videoOrientation = .portrait
            }
        }
    }

    func switchLens(to lens: CameraLens) {
        guard lens != currentLens else { return }
        currentLens = lens
        evBias = 0.0

        sessionQueue.async { [weak self] in
            guard let self,
                  let newDevice = AVCaptureDevice.default(lens.deviceType, for: .video, position: .back),
                  let newInput = try? AVCaptureDeviceInput(device: newDevice) else { return }

            self.session.beginConfiguration()
            if let oldInput = self.currentInput {
                self.session.removeInput(oldInput)
            }
            if self.session.canAddInput(newInput) {
                self.session.addInput(newInput)
                self.currentDevice = newDevice
                self.currentInput = newInput
            } else if let oldInput = self.currentInput {
                self.session.addInput(oldInput)
            }

            if #available(iOS 14.3, *) {
                self.photoOutput.isAppleProRAWEnabled = false
            }
            self.applyPortraitOrientation()
            self.session.commitConfiguration()

            let supportsRaw = !self.photoOutput.availableRawPhotoPixelFormatTypes.filter {
                !AVCapturePhotoOutput.isAppleProRAWPixelFormat($0)
            }.isEmpty

            Task { @MainActor in
                self.statusText = supportsRaw ? "就緒 (\(lens.rawValue) 純 Bayer RAW)" : "\(lens.rawValue) 鏡頭不支援純 RAW"
            }
        }
    }

    func focus(at normalizedPoint: CGPoint) {
        // 直向畫面座標轉換為後鏡頭感光元件座標
        let devicePoint = CGPoint(x: normalizedPoint.y, y: 1.0 - normalizedPoint.x)
        sessionQueue.async { [weak self] in
            guard let device = self?.currentDevice else { return }
            do {
                try device.lockForConfiguration()
                if device.isFocusPointOfInterestSupported {
                    device.focusPointOfInterest = devicePoint
                    device.focusMode = .autoFocus
                }
                if device.isExposurePointOfInterestSupported {
                    device.exposurePointOfInterest = devicePoint
                    device.exposureMode = .autoExpose
                }
                device.unlockForConfiguration()
            } catch {}
        }
    }

    func setExposureBias(_ bias: Float) {
        let clamped = max(-2.0, min(2.0, bias))
        evBias = clamped
        sessionQueue.async { [weak self] in
            guard let device = self?.currentDevice else { return }
            let safeEV = max(device.minExposureTargetBias, min(device.maxExposureTargetBias, clamped))
            do {
                try device.lockForConfiguration()
                device.setExposureTargetBias(safeEV, completionHandler: nil)
                device.unlockForConfiguration()
            } catch {}
        }
    }

    private func syncPreviewLUT(_ lut: LUTItem?) {
        videoQueue.async { [weak self] in
            self?.activePreviewFilter = lut?.makeFilter()
        }
    }

    func capturePureRaw() {
        guard !isCapturing else { return }
        let chosenLUT = selectedLUT

        sessionQueue.async { [weak self] in
            guard let self else { return }
            guard let rawFormat = self.photoOutput.availableRawPhotoPixelFormatTypes.first(where: {
                !AVCapturePhotoOutput.isAppleProRAWPixelFormat($0)
            }) else {
                Task { @MainActor in
                    self.statusText = "目前鏡頭不支援純 Bayer RAW"
                }
                return
            }

            let settings = AVCapturePhotoSettings(rawPixelFormatType: rawFormat)
            settings.photoQualityPrioritization = .speed

            self.pendingLock.lock()
            self.pendingCaptureLUTs[settings.uniqueID] = chosenLUT
            self.pendingLock.unlock()

            Task { @MainActor in
                self.isCapturing = true
                self.statusText = "擷取原始感光數據..."
            }

            self.photoOutput.capturePhoto(with: settings, delegate: self)
        }
    }
}

// MARK: - 即時觀景窗 Metal 渲染管線
extension CameraEngine: AVCaptureVideoDataOutputSampleBufferDelegate {
    nonisolated func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        var image = CIImage(cvPixelBuffer: pixelBuffer)

        if let filter = activePreviewFilter {
            filter.setValue(image, forKey: kCIInputImageKey)
            if let output = filter.outputImage {
                image = output
            }
        }
        renderer.updateFrame(image)
    }
}

// MARK: - 純 Bayer RAW 解碼、去銳化與套用 LUT 存檔
extension CameraEngine: AVCapturePhotoCaptureDelegate {
    nonisolated func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        pendingLock.lock()
        let lut = pendingCaptureLUTs.removeValue(forKey: photo.resolvedSettings.uniqueID) ?? nil
        pendingLock.unlock()

        guard let rawData = photo.fileDataRepresentation(),
              let rawFilter = CIRAWFilter(imageData: rawData, identifierHint: nil) else {
            Task { @MainActor in
                self.isCapturing = false
                self.statusText = "讀取 RAW 失敗"
            }
            return
        }

        // 物理級關閉系統銳化與塗抹降噪
        rawFilter.sharpnessAmount = 0.0
        rawFilter.luminanceNoiseReductionAmount = 0.0
        rawFilter.colorNoiseReductionAmount = 0.15

        guard var outputImage = rawFilter.outputImage else {
            Task { @MainActor in self.isCapturing = false }
            return
        }

        if let lutFilter = lut?.makeFilter() {
            lutFilter.setValue(outputImage, forKey: kCIInputImageKey)
            if let filtered = lutFilter.outputImage {
                outputImage = filtered
            }
        }

        let colorSpace = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
        guard let jpegData = photoCIContext.jpegRepresentation(
            of: outputImage,
            colorSpace: colorSpace,
            options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.96]
        ) else {
            Task { @MainActor in
                self.isCapturing = false
                self.statusText = "影像編碼失敗"
            }
            return
        }

        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                Task { @MainActor in
                    self.isCapturing = false
                    self.statusText = "未開啟相簿寫入權限"
                }
                return
            }
            PHPhotoLibrary.shared().performChanges({
                let req = PHAssetCreationRequest.forAsset()
                req.addResource(with: .photo, data: jpegData, options: nil)
            }) { success, _ in
                Task { @MainActor in
                    self.isCapturing = false
                    let lutTag = lut?.name ?? "原圖"
                    self.statusText = success ? "已儲存 [\(lutTag)] 零銳化底片" : "存檔失敗"
                }
            }
        }
    }
}
