import SwiftUI
import AVFoundation
import CoreImage
import CoreLocation
import ImageIO
import Metal
import Photos
import UniformTypeIdentifiers
import UIKit

struct DetectedPhotoFormatInfo: Sendable {
    let isTrueRaw: Bool
    let formatLabel: String
    let detailBadge: String
}

struct SendableCGImageBox: @unchecked Sendable {
    let cgImage: CGImage
}

private struct SendableCaptureDeviceBox: @unchecked Sendable {
    let device: AVCaptureDevice
}

enum CameraCaptureMode: String, CaseIterable, Identifiable, Sendable {
    case photo
    case video

    var id: String { rawValue }

    func title(lang: AppLanguage) -> String {
        switch self {
        case .photo: return lang == .zhHant ? "拍照" : "PHOTO"
        case .video: return lang == .zhHant ? "錄影" : "VIDEO"
        }
    }
}

enum PhotoSaveFormat: String, CaseIterable, Identifiable, Sendable {
    case jpeg = "JPG"
    case dng = "DNG"
    case rawPlusJpeg = "RAW+JPG"

    var id: String { rawValue }

    var shortTag: String {
        switch self {
        case .jpeg: return "JPG"
        case .dng: return "DNG"
        case .rawPlusJpeg: return "R+J"
        }
    }
}

enum PhotoAspectRatio: String, CaseIterable, Identifiable, Sendable {
    case fourThree = "4:3"
    case threeTwo = "3:2"
    case sixteenNine = "16:9"
    case oneOne = "1:1"

    var id: String { rawValue }

    var portraitWidthToHeight: CGFloat {
        switch self {
        case .fourThree: return 3.0 / 4.0
        case .threeTwo: return 2.0 / 3.0
        case .sixteenNine: return 9.0 / 16.0
        case .oneOne: return 1.0
        }
    }
}

enum FlashOption: String, CaseIterable, Identifiable, Sendable {
    case off
    case auto
    case on

    var id: String {
        switch self {
        case .off: return "off"
        case .auto: return "auto"
        case .on: return "on"
        }
    }

    var symbolName: String {
        switch self {
        case .off: return "bolt.slash"
        case .auto: return "bolt.badge.a"
        case .on: return "bolt"
        }
    }

    func shortLabel(lang: AppLanguage) -> String? {
        switch self {
        case .off: return nil
        case .auto: return "A"
        case .on: return lang == .zhHant ? "開" : "ON"
        }
    }

    var avFlashMode: AVCaptureDevice.FlashMode {
        switch self {
        case .off: return .off
        case .auto: return .auto
        case .on: return .on
        }
    }
}

enum SelfTimerOption: Int, CaseIterable, Identifiable, Sendable {
    case off = 0
    case threeSec = 3
    case tenSec = 10

    var id: Int { rawValue }

    var shortLabel: String? {
        rawValue == 0 ? nil : "\(rawValue)s"
    }
}

enum ManualParameter: String, CaseIterable, Identifiable, Sendable {
    case aperture
    case shutter
    case iso
    case whiteBalance
    case focus

    var id: String { rawValue }

    func title(lang: AppLanguage) -> String {
        switch self {
        case .aperture: return lang == .zhHant ? "光圈" : "Aperture"
        case .shutter: return lang == .zhHant ? "快門" : "Shutter"
        case .iso: return "ISO"
        case .whiteBalance: return lang == .zhHant ? "白平衡" : "WB"
        case .focus: return lang == .zhHant ? "對焦" : "Focus"
        }
    }
}

struct CameraLensOption: Identifiable, Equatable, Sendable {
    let id: String
    let label: String
    let deviceType: AVCaptureDevice.DeviceType
    let position: AVCaptureDevice.Position
    let aperture: Float
}

struct CapturedPhotoSummary: Identifiable, @unchecked Sendable {
    let id = UUID()
    let previewImage: UIImage
    let rawImageData: Data?
    let isVideo: Bool
    let formatLabel: String
    let bayerBadge: String
    let lutName: String
    let resolutionText: String
    let locationText: String?
    let timestamp: Date
    var isImportedFromAlbum: Bool = false
    var isTrueRaw: Bool = true
}

private struct PendingCaptureContext: Sendable {
    let lut: LUTItem?
    let lutIntensity: Float
    let saveFormat: PhotoSaveFormat
    let aspectRatio: PhotoAspectRatio
    let sensorBadge: String
    let jpegQuality: CGFloat
    let location: CLLocation?
    let locationText: String?
}

private struct PendingVideoConfig: Sendable {
    let codec: VideoCodecOption
    let fps: Int
    let includeAudio: Bool
    let location: CLLocation?
    let locationText: String?
    let lutName: String
    let resolutionLabel: String
}

@MainActor
final class CameraEngine: NSObject, ObservableObject {
    // MARK: - 模式與狀態 (@MainActor UI 狀態)
    @Published var captureMode: CameraCaptureMode = .photo
    @Published var isCapturing = false
    @Published var isRecordingVideo = false
    @Published var recordingSeconds: Int = 0

    @Published var toastMessage: String? = nil
    @Published var sensorFormatBadge = "RGGB 14-bit [rgg4] · 12MP"
    @Published var shortSensorSpec = "RAW 12MP"
    @Published var supportsPureBayerRaw = true
    @Published var isSimulatorMode = false

    // MARK: - 拍攝設定
    @Published var saveFormat: PhotoSaveFormat = .jpeg
    @Published var aspectRatio: PhotoAspectRatio = .fourThree {
        didSet { renderer.setTargetPortraitRatio(aspectRatio.portraitWidthToHeight) }
    }
    @Published var flashOption: FlashOption = .off
    @Published var selfTimer: SelfTimerOption = .off
    @Published var countdownRemaining: Int = 0

    // MARK: - 鏡頭自動偵測與點選循環切換
    @Published var rearLenses: [CameraLensOption] = []
    @Published var currentLens: CameraLensOption = CameraLensOption(
        id: "back_1x",
        label: "1x",
        deviceType: .builtInWideAngleCamera,
        position: .back,
        aperture: 1.78
    )
    @Published var isUsingFrontCamera = false
    @Published var hasFrontCamera = false

    // MARK: - LUT 濾鏡與強度
    @Published var availableLUTs: [LUTItem] = []
    @Published var selectedLUT: LUTItem? = nil {
        didSet { syncPreviewLUT() }
    }
    @Published var lutIntensity: Float = 1.0 {
        didSet { syncPreviewLUT() }
    }

    // MARK: - 曝光補償與 AE/AF 鎖定
    @Published var evBias: Float = 0.0
    @Published var isAEAFLocked = false

    // MARK: - 專業手動控制
    @Published var currentAperture: Float = 1.78
    @Published var isVariableApertureSupported = false

    @Published var isManualExposure = false
    @Published var shutterSeconds: Double = 1.0 / 125.0
    @Published var minShutterSeconds: Double = 1.0 / 8000.0
    @Published var maxShutterSeconds: Double = 0.5

    @Published var isoValue: Float = 100
    @Published var minISOValue: Float = 32
    @Published var maxISOValue: Float = 3200

    @Published var isManualWB = false
    @Published var wbKelvin: Float = 5200
    @Published var wbTint: Float = 0

    @Published var isManualFocus = false
    @Published var focusLensPosition: Float = 0.5

    // MARK: - 最新拍攝成品與相片集清單
    @Published var lastCapturedPhoto: CapturedPhotoSummary? = nil
    @Published var galleryItems: [CapturedPhotoSummary] = []

    // 同步自 AppSettingsStore 的設定參數
    var activeJpegQuality: CGFloat = 0.96
    var activeCaptureLocation: CLLocation? = nil
    var activeLocationText: String? = nil
    var activeVideoResolution: VideoResolutionOption = .uhd4K
    var activeVideoFPS: VideoFPSOption = .fps30
    var activeVideoCodec: VideoCodecOption = .hevc
    var activeVideoStabilization: Bool = false
    var activeRecordAudio: Bool = true
    var activeMirrorFrontPhoto: Bool = true

    // MARK: - 跨佇列硬體管線成員 (明確標註 nonisolated / nonisolated(unsafe) 以符合 Swift 6 嚴格並行檢查)
    nonisolated let renderer = MetalCameraRenderer()

    nonisolated(unsafe) private let session = AVCaptureSession()
    nonisolated(unsafe) private let photoOutput = AVCapturePhotoOutput()
    nonisolated(unsafe) private let videoOutput = AVCaptureVideoDataOutput()
    nonisolated(unsafe) private let audioOutput = AVCaptureAudioDataOutput()
    private nonisolated let sessionQueue = DispatchQueue(label: "cam.session.queue", qos: .userInitiated)
    private nonisolated let videoQueue = DispatchQueue(label: "cam.video.queue", qos: .userInteractive)
    nonisolated(unsafe) private let photoCIContext: CIContext

    nonisolated(unsafe) private var currentDevice: AVCaptureDevice?
    nonisolated(unsafe) private var currentInput: AVCaptureDeviceInput?
    nonisolated(unsafe) private var audioDeviceInput: AVCaptureDeviceInput?
    private var rotationCoordinatorStorage: AnyObject?
    private var previewRotationObs: NSKeyValueObservation?
    private var captureRotationObs: NSKeyValueObservation?

    private var frontLensOption: CameraLensOption?
    private var lastRearLens: CameraLensOption?

    private var countdownTask: Task<Void, Never>?
    private var toastTask: Task<Void, Never>?
    private var telemetryTask: Task<Void, Never>?
    private var recordingTimerTask: Task<Void, Never>?
    private var simulatorBaseImage: CIImage?

    nonisolated(unsafe) private var activePreviewFilter: CIFilter?
    nonisolated(unsafe) private var isRecordingOnVideoQueue = false
    nonisolated(unsafe) private var activeVideoWriter: LUTVideoWriter?
    nonisolated(unsafe) private var pendingVideoConfig: PendingVideoConfig?

    private nonisolated let pendingLock = NSLock()
    nonisolated(unsafe) private var pendingCaptures: [Int64: PendingCaptureContext] = [:]

    override init() {
        if let mtl = MTLCreateSystemDefaultDevice() {
            self.photoCIContext = CIContext(mtlDevice: mtl, options: [.cacheIntermediates: false])
        } else {
            self.photoCIContext = CIContext(options: [.useSoftwareRenderer: false])
        }
        super.init()
        LUTManager.purgeStaleTemporaryMediaFiles()
        self.availableLUTs = LUTManager.loadAllLUTs()
        self.renderer.setTargetPortraitRatio(aspectRatio.portraitWidthToHeight)
        self.renderer.onPreviewLayerReady = { [weak self] in
            Task { @MainActor [weak self] in
                if let self, let dev = self.currentDevice {
                    self.bindRotationCoordinator(for: dev)
                }
            }
        }
        discoverHardwareLenses()
        checkPermissionsAndSetup()
    }

    func showToast(_ text: String, duration: Double = 1.6) {
        toastTask?.cancel()
        toastMessage = text
        toastTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(duration * 1_000_000_000))
            if !Task.isCancelled {
                self?.toastMessage = nil
            }
        }
    }

    static func formatDuration(_ totalSeconds: Int) -> String {
        let mins = totalSeconds / 60
        let secs = totalSeconds % 60
        return String(format: "%02d:%02d", mins, secs)
    }

    // MARK: - 拍照 / 錄影模式無縫切換
    func setCaptureMode(_ mode: CameraCaptureMode, lang: AppLanguage) {
        guard mode != captureMode else { return }
        if isRecordingVideo {
            stopVideoRecording(lang: lang)
        }
        captureMode = mode

        if mode == .video {
            renderer.setTargetPortraitRatio(9.0 / 16.0)
            if activeRecordAudio && AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                Task { @MainActor [weak self] in
                    _ = await AVCaptureDevice.requestAccess(for: .audio)
                    self?.reconfigureSessionForActiveMode()
                }
                return
            }
        } else {
            renderer.setTargetPortraitRatio(aspectRatio.portraitWidthToHeight)
        }
        reconfigureSessionForActiveMode()
    }

    func reconfigureSessionForActiveMode() {
        guard !isSimulatorMode else {
            renderSimulatorFrame()
            return
        }
        let mode = captureMode
        let res = activeVideoResolution
        let fps = activeVideoFPS.rawValue
        let stab = activeVideoStabilization
        let wantAudio = activeRecordAudio
        let mirrorPhoto = activeMirrorFrontPhoto
        let lens = currentLens

        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.session.beginConfiguration()

            if mode == .photo {
                if let aIn = self.audioDeviceInput {
                    self.session.removeInput(aIn)
                    self.audioDeviceInput = nil
                }
                if self.session.canSetSessionPreset(.photo) {
                    self.session.sessionPreset = .photo
                }
                if #available(iOS 14.3, *) {
                    self.photoOutput.isAppleProRAWEnabled = false
                }
            } else {
                let desiredPreset: AVCaptureSession.Preset = (res == .uhd4K) ? .hd4K3840x2160 : .hd1920x1080
                if self.session.canSetSessionPreset(desiredPreset) {
                    self.session.sessionPreset = desiredPreset
                } else if self.session.canSetSessionPreset(.hd1920x1080) {
                    self.session.sessionPreset = .hd1920x1080
                }

                if wantAudio && AVCaptureDevice.authorizationStatus(for: .audio) == .authorized {
                    if self.audioDeviceInput == nil,
                       let mic = AVCaptureDevice.default(for: .audio),
                       let micIn = try? AVCaptureDeviceInput(device: mic),
                       self.session.canAddInput(micIn) {
                        self.session.addInput(micIn)
                        self.audioDeviceInput = micIn
                    }
                    self.audioOutput.setSampleBufferDelegate(self, queue: self.videoQueue)
                    if !self.session.outputs.contains(self.audioOutput),
                       self.session.canAddOutput(self.audioOutput) {
                        self.session.addOutput(self.audioOutput)
                    }
                }

                if let dev = self.currentDevice {
                    let supportsFPS = dev.activeFormat.videoSupportedFrameRateRanges.contains {
                        $0.minFrameRate <= Double(fps) && Double(fps) <= $0.maxFrameRate
                    }
                    if supportsFPS {
                        let frameDur = CMTimeMake(value: 1, timescale: Int32(fps))
                        if (try? dev.lockForConfiguration()) != nil {
                            dev.activeVideoMinFrameDuration = frameDur
                            dev.activeVideoMaxFrameDuration = frameDur
                            dev.unlockForConfiguration()
                        }
                    }
                }
            }

            self.applyMirroringAndStabilization(
                position: lens.position,
                stabilization: mode == .video && stab,
                mirrorPhoto: mirrorPhoto
            )
            self.session.commitConfiguration()
            self.applyMirroringAndStabilization(
                position: lens.position,
                stabilization: mode == .video && stab,
                mirrorPhoto: mirrorPhoto
            )

            if let dev = self.currentDevice {
                let devBox = SendableCaptureDeviceBox(device: dev)
                Task { @MainActor [weak self] in
                    self?.bindRotationCoordinator(for: devBox.device)
                }
                self.refreshDeviceCapabilities(device: dev, lens: lens)
            }
        }
    }

    // MARK: - 自動偵測機型所有實體光學鏡頭
    private func discoverHardwareLenses() {
        let discovery = AVCaptureDevice.DiscoverySession(
            deviceTypes: [
                .builtInUltraWideCamera,
                .builtInWideAngleCamera,
                .builtInTelephotoCamera
            ],
            mediaType: .video,
            position: .back
        )

        let teleMultiplierLabel = Self.detectTelephotoOpticalLabel()
        var detected: [CameraLensOption] = []

        for device in discovery.devices {
            switch device.deviceType {
            case .builtInUltraWideCamera:
                detected.append(CameraLensOption(
                    id: "back_0.5x",
                    label: "0.5x",
                    deviceType: .builtInUltraWideCamera,
                    position: .back,
                    aperture: device.lensAperture
                ))
            case .builtInWideAngleCamera:
                detected.append(CameraLensOption(
                    id: "back_1x",
                    label: "1x",
                    deviceType: .builtInWideAngleCamera,
                    position: .back,
                    aperture: device.lensAperture
                ))
            case .builtInTelephotoCamera:
                detected.append(CameraLensOption(
                    id: "back_tele",
                    label: teleMultiplierLabel,
                    deviceType: .builtInTelephotoCamera,
                    position: .back,
                    aperture: device.lensAperture
                ))
            default:
                break
            }
        }

        let order: [AVCaptureDevice.DeviceType] = [
            .builtInUltraWideCamera,
            .builtInWideAngleCamera,
            .builtInTelephotoCamera
        ]
        detected.sort {
            (order.firstIndex(of: $0.deviceType) ?? 99) < (order.firstIndex(of: $1.deviceType) ?? 99)
        }

        if let frontDev = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .front) {
            hasFrontCamera = true
            frontLensOption = CameraLensOption(
                id: "front_1x",
                label: "Front",
                deviceType: .builtInWideAngleCamera,
                position: .front,
                aperture: frontDev.lensAperture
            )
        }

        if detected.isEmpty {
            activateSimulatorMode()
        } else {
            rearLenses = detected
            let defaultWide = detected.first(where: { $0.deviceType == .builtInWideAngleCamera }) ?? detected[0]
            currentLens = defaultWide
            lastRearLens = defaultWide
            currentAperture = defaultWide.aperture
        }
    }

    private static func detectTelephotoOpticalLabel() -> String {
        if let triple = AVCaptureDevice.default(.builtInTripleCamera, for: .video, position: .back) {
            if let last = triple.virtualDeviceSwitchOverVideoZoomFactors.last {
                return formatZoomFactor(last.doubleValue * 0.5)
            }
        }
        if let dual = AVCaptureDevice.default(.builtInDualCamera, for: .video, position: .back) {
            if let last = dual.virtualDeviceSwitchOverVideoZoomFactors.last {
                return formatZoomFactor(last.doubleValue)
            }
        }
        return "3x"
    }

    private static func formatZoomFactor(_ value: Double) -> String {
        let rounded = (value * 10).rounded() / 10
        if abs(rounded - rounded.rounded()) < 0.08 {
            return "\(Int(rounded.rounded()))x"
        }
        return String(format: "%.1fx", rounded)
    }

    // MARK: - 權限與 Session
    func checkPermissionsAndSetup() {
        guard !isSimulatorMode else { return }

        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            if !session.isRunning {
                configureSession(with: currentLens)
                startTelemetryLoop()
            }
        case .notDetermined:
            Task { @MainActor [weak self] in
                let granted = await AVCaptureDevice.requestAccess(for: .video)
                guard let self, granted else { return }
                self.configureSession(with: self.currentLens)
                self.startTelemetryLoop()
            }
        default:
            break
        }
    }

    private func configureSession(with lens: CameraLensOption) {
        let mirrorPhoto = activeMirrorFrontPhoto
        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.session.beginConfiguration()
            self.session.sessionPreset = .photo

            guard let device = AVCaptureDevice.default(lens.deviceType, for: .video, position: lens.position),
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

            self.applyMirroringAndStabilization(
                position: lens.position,
                stabilization: false,
                mirrorPhoto: mirrorPhoto
            )
            self.session.commitConfiguration()
            self.applyMirroringAndStabilization(
                position: lens.position,
                stabilization: false,
                mirrorPhoto: mirrorPhoto
            )
            self.session.startRunning()

            let devBox = SendableCaptureDeviceBox(device: device)
            Task { @MainActor [weak self] in
                self?.bindRotationCoordinator(for: devBox.device)
            }
            self.refreshDeviceCapabilities(device: device, lens: lens)
        }
    }

    private nonisolated func applyMirroringAndStabilization(
        position: AVCaptureDevice.Position,
        stabilization: Bool,
        mirrorPhoto: Bool
    ) {
        let isFront = (position == .front)

        if let videoConn = videoOutput.connection(with: .video) {
            if videoConn.isVideoMirroringSupported {
                videoConn.automaticallyAdjustsVideoMirroring = false
                videoConn.isVideoMirrored = isFront
            }
            if videoConn.isVideoStabilizationSupported {
                videoConn.preferredVideoStabilizationMode = stabilization ? .standard : .off
            }
            if #unavailable(iOS 17.0), videoConn.isVideoOrientationSupported {
                videoConn.videoOrientation = .portrait
            }
        }

        if let photoConn = photoOutput.connection(with: .video) {
            if photoConn.isVideoMirroringSupported {
                photoConn.automaticallyAdjustsVideoMirroring = false
                photoConn.isVideoMirrored = isFront && mirrorPhoto
            }
            if #unavailable(iOS 17.0), photoConn.isVideoOrientationSupported {
                photoConn.videoOrientation = .portrait
            }
        }
    }

    /// 於 @MainActor 建立 AVCaptureDevice.RotationCoordinator（確保安全讀取 MTKView.layer 與視窗方向，並自動適配 iPhone 17 新型 0° 前鏡頭與傳統 90° 感光元件）
    private func bindRotationCoordinator(for device: AVCaptureDevice) {
        guard #available(iOS 17.0, *) else { return }
        previewRotationObs?.invalidate()
        captureRotationObs?.invalidate()

        let layer = renderer.mtkView?.layer ?? renderer.previewLayer
        let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: layer)
        rotationCoordinatorStorage = coordinator

        let hasLayer = (layer != nil)
        let initialPreviewAngle = hasLayer
            ? coordinator.videoRotationAngleForHorizonLevelPreview
            : coordinator.videoRotationAngleForHorizonLevelCapture
        let initialCaptureAngle = coordinator.videoRotationAngleForHorizonLevelCapture

        applyRotationAnglesOnSessionQueue(previewAngle: initialPreviewAngle, captureAngle: initialCaptureAngle)

        if hasLayer {
            previewRotationObs = coordinator.observe(\.videoRotationAngleForHorizonLevelPreview, options: [.new]) { [weak self] _, change in
                guard let angle = change.newValue else { return }
                self?.applyRotationAnglesOnSessionQueue(previewAngle: angle, captureAngle: nil)
            }
        }

        captureRotationObs = coordinator.observe(\.videoRotationAngleForHorizonLevelCapture, options: [.new]) { [weak self] _, change in
            guard let angle = change.newValue else { return }
            self?.applyRotationAnglesOnSessionQueue(
                previewAngle: hasLayer ? nil : angle,
                captureAngle: angle
            )
        }
    }

    private nonisolated func applyRotationAnglesOnSessionQueue(previewAngle: CGFloat?, captureAngle: CGFloat?) {
        guard #available(iOS 17.0, *) else { return }
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if let pAngle = previewAngle,
               let videoConn = self.videoOutput.connection(with: .video),
               videoConn.isVideoRotationAngleSupported(pAngle) {
                videoConn.videoRotationAngle = pAngle
            }
            if let cAngle = captureAngle,
               let photoConn = self.photoOutput.connection(with: .video),
               photoConn.isVideoRotationAngleSupported(cAngle) {
                photoConn.videoRotationAngle = cAngle
            }
        }
    }

    private nonisolated func refreshDeviceCapabilities(device: AVCaptureDevice, lens: CameraLensOption) {
        let rawFormats = photoOutput.availableRawPhotoPixelFormatTypes.filter {
            !AVCapturePhotoOutput.isAppleProRAWPixelFormat($0)
        }
        let hasPureRaw = !rawFormats.isEmpty
        let fullBadge = rawFormats.first.map { Self.describeBayerFormat($0) } ?? "8-bit YUV"
        let shortSpec = rawFormats.first.map { Self.shortBayerPattern($0) } ?? "YUV"

        let format = device.activeFormat
        let minDur = max(1.0 / 8000.0, format.minExposureDuration.seconds)
        let maxDur = min(1.0, max(0.05, format.maxExposureDuration.seconds))
        let minI = format.minISO
        let maxI = format.maxISO
        let aperture = device.lensAperture

        Task { @MainActor [weak self] in
            guard let self else { return }
            self.supportsPureBayerRaw = hasPureRaw
            self.sensorFormatBadge = fullBadge
            self.shortSensorSpec = hasPureRaw ? "\(shortSpec) 12MP" : "YUV"
            self.currentAperture = aperture
            self.minShutterSeconds = minDur
            self.maxShutterSeconds = maxDur
            self.minISOValue = minI
            self.maxISOValue = maxI
        }
    }

    // MARK: - 單鍵循環焦段與前後切換
    func cycleNextRearLens() {
        guard !isRecordingVideo else { return }
        if isUsingFrontCamera {
            toggleFrontBackCamera()
            return
        }
        guard rearLenses.count > 1 else { return }
        if let idx = rearLenses.firstIndex(of: currentLens) {
            let next = rearLenses[(idx + 1) % rearLenses.count]
            switchLens(to: next)
        } else if let first = rearLenses.first {
            switchLens(to: first)
        }
    }

    func switchLens(to lens: CameraLensOption) {
        guard lens != currentLens, !isRecordingVideo else { return }
        currentLens = lens
        isUsingFrontCamera = (lens.position == .front)
        if lens.position == .back {
            lastRearLens = lens
        }
        resetExposureAndLocksStateOnly()

        if isSimulatorMode {
            currentAperture = lens.aperture
            supportsPureBayerRaw = (lens.position == .back)
            sensorFormatBadge = lens.position == .back ? "SIM RGGB 14-bit [rgg4] · 12MP" : "SIM FRONT YUV"
            shortSensorSpec = lens.position == .back ? "RGGB 12MP" : "YUV"
            renderSimulatorFrame()
            return
        }

        let isPhotoMode = (captureMode == .photo)
        let stab = (!isPhotoMode && activeVideoStabilization)
        let mirrorPhoto = activeMirrorFrontPhoto

        sessionQueue.async { [weak self] in
            guard let self,
                  let newDevice = AVCaptureDevice.default(lens.deviceType, for: .video, position: lens.position),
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

            if isPhotoMode {
                if #available(iOS 14.3, *) {
                    self.photoOutput.isAppleProRAWEnabled = false
                }
            }
            self.applyMirroringAndStabilization(
                position: lens.position,
                stabilization: stab,
                mirrorPhoto: mirrorPhoto
            )
            self.session.commitConfiguration()
            self.applyMirroringAndStabilization(
                position: lens.position,
                stabilization: stab,
                mirrorPhoto: mirrorPhoto
            )

            let devBox = SendableCaptureDeviceBox(device: newDevice)
            Task { @MainActor [weak self] in
                self?.bindRotationCoordinator(for: devBox.device)
            }
            self.refreshDeviceCapabilities(device: newDevice, lens: lens)
        }
    }

    func toggleFrontBackCamera() {
        guard !isRecordingVideo else { return }
        if isUsingFrontCamera {
            let target = lastRearLens ?? rearLenses.first ?? currentLens
            switchLens(to: target)
        } else if let front = frontLensOption {
            switchLens(to: front)
        }
    }

    private func resetExposureAndLocksStateOnly() {
        evBias = 0.0
        isAEAFLocked = false
        isManualExposure = false
        isManualWB = false
        isManualFocus = false
    }

    // MARK: - 點選對焦、AE/AF 鎖定與 EV 曝光補償
    func focus(at normalizedPoint: CGPoint, lockAEAF: Bool = false) {
        isAEAFLocked = lockAEAF
        if !lockAEAF {
            isManualFocus = false
        }
        guard !isSimulatorMode else { return }

        let clampedX = max(0.0, min(1.0, normalizedPoint.x))
        let clampedY = max(0.0, min(1.0, normalizedPoint.y))
        let devicePoint = CGPoint(
            x: clampedY,
            y: isUsingFrontCamera ? clampedX : (1.0 - clampedX)
        )
        let manualExp = isManualExposure

        sessionQueue.async { [weak self] in
            guard let self, let device = self.currentDevice else { return }
            do {
                try device.lockForConfiguration()
                if device.isFocusPointOfInterestSupported {
                    device.focusPointOfInterest = devicePoint
                    device.focusMode = lockAEAF ? .locked : .autoFocus
                }
                if !manualExp && device.isExposurePointOfInterestSupported {
                    device.exposurePointOfInterest = devicePoint
                    device.exposureMode = lockAEAF ? .locked : .continuousAutoExposure
                }
                device.unlockForConfiguration()
            } catch {}
        }
    }

    func setExposureBias(_ bias: Float) {
        let clamped = max(-2.0, min(2.0, bias))
        evBias = clamped
        if isSimulatorMode {
            renderSimulatorFrame()
            return
        }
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

    // MARK: - 專業手動控制
    func setManualShutter(_ seconds: Double) {
        let clamped = max(minShutterSeconds, min(maxShutterSeconds, seconds))
        shutterSeconds = clamped
        isManualExposure = true
        applyCustomExposure(durationSeconds: clamped, iso: isoValue)
    }

    func setManualISO(_ iso: Float) {
        let clamped = max(minISOValue, min(maxISOValue, iso))
        isoValue = clamped
        isManualExposure = true
        applyCustomExposure(durationSeconds: shutterSeconds, iso: clamped)
    }

    func resetAutoExposure() {
        isManualExposure = false
        evBias = 0.0
        if isSimulatorMode {
            shutterSeconds = 1.0 / 125.0
            isoValue = 100
            renderSimulatorFrame()
            return
        }
        sessionQueue.async { [weak self] in
            guard let device = self?.currentDevice else { return }
            do {
                try device.lockForConfiguration()
                if device.isExposureModeSupported(.continuousAutoExposure) {
                    device.exposureMode = .continuousAutoExposure
                }
                device.setExposureTargetBias(0.0, completionHandler: nil)
                device.unlockForConfiguration()
            } catch {}
        }
    }

    private func applyCustomExposure(durationSeconds: Double, iso: Float) {
        if isSimulatorMode {
            renderSimulatorFrame()
            return
        }
        sessionQueue.async { [weak self] in
            guard let device = self?.currentDevice,
                  device.isExposureModeSupported(.custom) else { return }
            let format = device.activeFormat
            let safeSec = max(format.minExposureDuration.seconds, min(format.maxExposureDuration.seconds, durationSeconds))
            let safeISO = max(format.minISO, min(format.maxISO, iso))
            let cmDuration = CMTimeMakeWithSeconds(safeSec, preferredTimescale: 1_000_000)
            do {
                try device.lockForConfiguration()
                device.setExposureModeCustom(duration: cmDuration, iso: safeISO, completionHandler: nil)
                device.unlockForConfiguration()
            } catch {}
        }
    }

    func setManualWhiteBalance(kelvin: Float, tint: Float? = nil) {
        let safeK = max(2500, min(8500, kelvin))
        let safeTint = max(-50, min(50, tint ?? wbTint))
        wbKelvin = safeK
        wbTint = safeTint
        isManualWB = true

        if isSimulatorMode {
            renderSimulatorFrame()
            return
        }
        sessionQueue.async { [weak self] in
            guard let device = self?.currentDevice,
                  device.isWhiteBalanceModeSupported(.locked) else { return }
            let tempAndTint = AVCaptureDevice.WhiteBalanceTemperatureAndTintValues(
                temperature: safeK,
                tint: safeTint
            )
            var gains = device.deviceWhiteBalanceGains(for: tempAndTint)
            let maxG = device.maxWhiteBalanceGain
            gains.redGain = max(1.0, min(maxG, gains.redGain))
            gains.greenGain = max(1.0, min(maxG, gains.greenGain))
            gains.blueGain = max(1.0, min(maxG, gains.blueGain))

            do {
                try device.lockForConfiguration()
                device.setWhiteBalanceModeLocked(with: gains, completionHandler: nil)
                device.unlockForConfiguration()
            } catch {}
        }
    }

    func resetAutoWhiteBalance() {
        isManualWB = false
        wbTint = 0
        if isSimulatorMode {
            wbKelvin = 5200
            renderSimulatorFrame()
            return
        }
        sessionQueue.async { [weak self] in
            guard let device = self?.currentDevice else { return }
            do {
                try device.lockForConfiguration()
                if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
                    device.whiteBalanceMode = .continuousAutoWhiteBalance
                }
                device.unlockForConfiguration()
            } catch {}
        }
    }

    func setManualFocusPosition(_ position: Float) {
        let clamped = max(0.0, min(1.0, position))
        focusLensPosition = clamped
        isManualFocus = true
        if isSimulatorMode { return }
        sessionQueue.async { [weak self] in
            guard let device = self?.currentDevice,
                  device.isLockingFocusWithCustomLensPositionSupported else { return }
            do {
                try device.lockForConfiguration()
                device.setFocusModeLocked(lensPosition: clamped, completionHandler: nil)
                device.unlockForConfiguration()
            } catch {}
        }
    }

    func resetAutoFocus() {
        isManualFocus = false
        if isSimulatorMode { return }
        sessionQueue.async { [weak self] in
            guard let device = self?.currentDevice else { return }
            do {
                try device.lockForConfiguration()
                if device.isFocusModeSupported(.continuousAutoFocus) {
                    device.focusMode = .continuousAutoFocus
                }
                device.unlockForConfiguration()
            } catch {}
        }
    }

    // MARK: - 即時硬體參數回讀 (純 @MainActor 非同步迴圈，避免 Timer @Sendable 警告)
    private func startTelemetryLoop() {
        telemetryTask?.cancel()
        telemetryTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 400_000_000)
                guard let self, !Task.isCancelled else { break }
                self.pollLiveDeviceTelemetry()
            }
        }
    }

    private func pollLiveDeviceTelemetry() {
        guard let device = currentDevice else { return }
        if !isManualExposure {
            let dur = device.exposureDuration.seconds
            if dur.isFinite && dur > 0 { shutterSeconds = dur }
            let liveISO = device.iso
            if liveISO.isFinite && liveISO > 0 { isoValue = liveISO }
        }
        if !isManualFocus {
            focusLensPosition = device.lensPosition
        }
        if !isManualWB {
            let gains = device.deviceWhiteBalanceGains
            let maxG = device.maxWhiteBalanceGain
            if gains.redGain >= 1.0 && gains.greenGain >= 1.0 && gains.blueGain >= 1.0 &&
               gains.redGain <= maxG && gains.greenGain <= maxG && gains.blueGain <= maxG {
                let tt = device.temperatureAndTintValues(for: gains)
                if tt.temperature.isFinite && tt.temperature >= 1500 && tt.temperature <= 12000 {
                    wbKelvin = tt.temperature
                }
            }
        }
    }

    // MARK: - LUT 管理
    private func syncPreviewLUT() {
        let chosen = selectedLUT
        let strength = lutIntensity
        if isSimulatorMode {
            renderSimulatorFrame()
            return
        }
        videoQueue.async { [weak self] in
            self?.activePreviewFilter = chosen?.makeFilter(intensity: strength)
        }
    }

    var customStyleCount: Int {
        availableLUTs.filter { $0.sourceKind == .customStyle }.count
    }

    var oldestCustomStyleName: String? {
        LUTManager.oldestCustomStyleMeta()?.name
    }

    var suggestedCustomStyleCode: String {
        LUTManager.suggestedNextCustomStyleCode()
    }

    func localizedLUTName(_ lut: LUTItem?, lang: AppLanguage) -> String {
        guard let lut else { return lang == .zhHant ? "原圖" : "OFF" }
        return lut.name
    }

    func reloadLUTCatalog(lang: AppLanguage) {
        let prevID = selectedLUT?.id
        availableLUTs = LUTManager.loadAllLUTs(lang: lang)
        if let prevID {
            selectedLUT = availableLUTs.first(where: { $0.id == prevID })
        }
    }

    func importCubeLUT(from url: URL, lang: AppLanguage) {
        do {
            let imported = try LUTManager.importCubeFile(from: url)
            availableLUTs = LUTManager.loadAllLUTs(lang: lang)
            selectedLUT = availableLUTs.first(where: { $0.id == imported.id }) ?? imported
            lutIntensity = 1.0
            showToast(lang == .zhHant ? "已套用 \(imported.name)" : "Applied \(imported.name)")
        } catch {
            showToast(error.localizedDescription)
        }
    }

    func addCustomStyle(
        _ image: UIImage,
        customName: String?,
        allowOverwriteOldest: Bool = true,
        lang: AppLanguage
    ) {
        if customStyleCount >= LUTManager.maxCustomStyleCount && !allowOverwriteOldest {
            showToast(lang == .zhHant ? "自訂風格最多 \(LUTManager.maxCustomStyleCount) 組" : "Max \(LUTManager.maxCustomStyleCount) custom styles")
            return
        }
        guard let cg = image.cgImage else {
            showToast(lang == .zhHant ? "無法讀取照片像素" : "Cannot read photo pixels")
            return
        }

        showToast(lang == .zhHant ? "提取照片色調中..." : "Extracting style...")
        let cgBox = SendableCGImageBox(cgImage: cg)

        Task { @MainActor [weak self] in
            do {
                let result = try await Task.detached(priority: .userInitiated) {
                    try LUTManager.addCustomStyleFromCGImage(
                        cgBox.cgImage,
                        customName: customName,
                        allowOverwriteOldest: allowOverwriteOldest,
                        lang: lang
                    )
                }.value

                guard let self else { return }
                let created = result.item
                self.availableLUTs = LUTManager.loadAllLUTs(lang: lang)
                self.selectedLUT = self.availableLUTs.first(where: { $0.id == created.id }) ?? created
                self.lutIntensity = 1.0
                let maxSlots = LUTManager.maxCustomStyleCount
                if let overwritten = result.overwrittenName {
                    self.showToast(
                        lang == .zhHant
                            ? "✓ 已覆蓋最舊 [\(overwritten)] → 新增 [\(created.name)] (\(self.customStyleCount)/\(maxSlots))"
                            : "✓ Overwrote [\(overwritten)] → [\(created.name)] (\(self.customStyleCount)/\(maxSlots))"
                    )
                } else {
                    self.showToast(
                        lang == .zhHant
                            ? "✓ 已新增至原圖左方 [\(created.name)] (\(self.customStyleCount)/\(maxSlots))"
                            : "✓ Added [\(created.name)] (\(self.customStyleCount)/\(maxSlots))"
                    )
                }
            } catch {
                self?.showToast(error.localizedDescription)
            }
        }
    }

    func renameCustomStyle(_ item: LUTItem, newName: String, lang: AppLanguage) {
        LUTManager.renameCustomStyle(item, newName: newName)
        reloadLUTCatalog(lang: lang)
    }

    func removeLUT(_ item: LUTItem, lang: AppLanguage) {
        guard item.isRemovable else { return }
        if selectedLUT?.id == item.id {
            selectedLUT = nil
        }
        LUTManager.deleteUserLUT(item)
        availableLUTs = LUTManager.loadAllLUTs(lang: lang)
        showToast(lang == .zhHant ? "已移除 \(item.name)" : "Removed \(item.name)")
    }

    func appendGalleryItem(_ summary: CapturedPhotoSummary) {
        lastCapturedPhoto = summary
        galleryItems.insert(summary, at: 0)
        if galleryItems.count > 36 {
            galleryItems.removeLast(galleryItems.count - 36)
        }
    }

    func removeGalleryItem(_ summary: CapturedPhotoSummary) {
        galleryItems.removeAll { $0.id == summary.id }
        lastCapturedPhoto = galleryItems.first
    }

    func importLibraryPhotoToGallery(data: Data, lang: AppLanguage) {
        let detected = Self.detectImportedImageFormat(data: data, lang: lang)
        guard let uiImg = UIImage(data: data) else { return }
        let w = Int(uiImg.size.width * uiImg.scale)
        let h = Int(uiImg.size.height * uiImg.scale)
        let item = CapturedPhotoSummary(
            previewImage: uiImg,
            rawImageData: data,
            isVideo: false,
            formatLabel: detected.formatLabel,
            bayerBadge: detected.detailBadge,
            lutName: lang == .zhHant ? "原圖" : "OFF",
            resolutionText: "\(w)×\(h)",
            locationText: nil,
            timestamp: Date(),
            isImportedFromAlbum: true,
            isTrueRaw: detected.isTrueRaw
        )
        appendGalleryItem(item)
    }

    nonisolated static func detectImportedImageFormat(data: Data, lang: AppLanguage) -> DetectedPhotoFormatInfo {
        if let imgSource = CGImageSourceCreateWithData(data as CFData, nil),
           let utiCF = CGImageSourceGetType(imgSource) {
            let utiString = (utiCF as String).lowercased()
            let utType = UTType(utiCF as String)

            if utType?.conforms(to: .jpeg) == true || utiString.contains("jpeg") || utiString.contains("jpg") {
                return DetectedPhotoFormatInfo(
                    isTrueRaw: false,
                    formatLabel: "JPG",
                    detailBadge: lang == .zhHant ? "相簿載入 JPEG 相片" : "Imported JPEG Photo"
                )
            }
            if utType?.conforms(to: .heic) == true || utType?.conforms(to: .heif) == true || utiString.contains("heic") || utiString.contains("heif") {
                return DetectedPhotoFormatInfo(
                    isTrueRaw: false,
                    formatLabel: "HEIC",
                    detailBadge: lang == .zhHant ? "相簿載入 HEIC 相片" : "Imported HEIC Photo"
                )
            }
            if utType?.conforms(to: .png) == true || utiString.contains("png") {
                return DetectedPhotoFormatInfo(
                    isTrueRaw: false,
                    formatLabel: "PNG",
                    detailBadge: lang == .zhHant ? "相簿載入 PNG 相片" : "Imported PNG Photo"
                )
            }
            if utType?.conforms(to: .webP) == true || utiString.contains("webp") {
                return DetectedPhotoFormatInfo(
                    isTrueRaw: false,
                    formatLabel: "WEBP",
                    detailBadge: lang == .zhHant ? "相簿載入 WebP 相片" : "Imported WebP Photo"
                )
            }
            if utiString.contains("adobe.raw") || utiString.contains("dng") {
                return DetectedPhotoFormatInfo(
                    isTrueRaw: true,
                    formatLabel: "DNG",
                    detailBadge: lang == .zhHant ? "相簿載入 DNG 底片" : "Imported DNG RAW"
                )
            }
            if utType?.conforms(to: .rawImage) == true || utiString.contains("raw") {
                return DetectedPhotoFormatInfo(
                    isTrueRaw: true,
                    formatLabel: "RAW",
                    detailBadge: lang == .zhHant ? "相簿載入 RAW 原檔" : "Imported Camera RAW"
                )
            }
            if utType?.conforms(to: .tiff) == true || utiString.contains("tiff") {
                return DetectedPhotoFormatInfo(
                    isTrueRaw: false,
                    formatLabel: "TIFF",
                    detailBadge: lang == .zhHant ? "相簿載入 TIFF 相片" : "Imported TIFF Photo"
                )
            }
        }

        return DetectedPhotoFormatInfo(
            isTrueRaw: false,
            formatLabel: "JPG",
            detailBadge: lang == .zhHant ? "相簿載入相片" : "Imported Photo"
        )
    }

    // MARK: - 快門 / 錄影主按鈕觸發
    func triggerPrimaryAction(lang: AppLanguage) {
        if captureMode == .video {
            if isRecordingVideo {
                stopVideoRecording(lang: lang)
            } else {
                startVideoRecording(lang: lang)
            }
            return
        }

        if countdownRemaining > 0 {
            cancelCountdown()
            return
        }
        guard !isCapturing else { return }

        if selfTimer != .off {
            startCountdownAndCapture(seconds: selfTimer.rawValue)
        } else {
            executeCaptureNow()
        }
    }

    // MARK: - 即時 LUT 影片錄製開始與結束
    private func startVideoRecording(lang: AppLanguage) {
        guard !isRecordingVideo else { return }
        isRecordingVideo = true
        recordingSeconds = 0
        recordingTimerTask?.cancel()
        recordingTimerTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let self, !Task.isCancelled, self.isRecordingVideo else { break }
                self.recordingSeconds += 1
            }
        }

        if isSimulatorMode {
            showToast(lang == .zhHant ? "🔴 開始錄製即時 LUT 影片" : "🔴 Recording LUT Video")
            return
        }

        let hasMicAuth = (AVCaptureDevice.authorizationStatus(for: .audio) == .authorized)
        let cfg = PendingVideoConfig(
            codec: activeVideoCodec,
            fps: activeVideoFPS.rawValue,
            includeAudio: activeRecordAudio && hasMicAuth,
            location: activeCaptureLocation,
            locationText: activeLocationText,
            lutName: localizedLUTName(selectedLUT, lang: lang),
            resolutionLabel: "\(activeVideoResolution.rawValue) \(activeVideoFPS.rawValue)fps"
        )

        videoQueue.async { [weak self] in
            guard let self else { return }
            self.pendingVideoConfig = cfg
            self.activeVideoWriter = nil
            self.isRecordingOnVideoQueue = true
        }
    }

    func stopVideoRecording(lang: AppLanguage) {
        guard isRecordingVideo else { return }
        isRecordingVideo = false
        let finalDuration = recordingSeconds
        recordingTimerTask?.cancel()
        recordingTimerTask = nil

        if isSimulatorMode {
            if var img = simulatorBaseImage {
                if let filter = selectedLUT?.makeFilter(intensity: lutIntensity),
                   let out = (filter.setValue(img, forKey: kCIInputImageKey), filter.outputImage).1 {
                    img = out
                }
                img = MetalCameraRenderer.centerCrop(image: img, portraitWidthToHeight: 9.0 / 16.0)
                if let cg = photoCIContext.createCGImage(img, from: img.extent) {
                    appendGalleryItem(CapturedPhotoSummary(
                        previewImage: UIImage(cgImage: cg),
                        rawImageData: nil,
                        isVideo: true,
                        formatLabel: "MOV",
                        bayerBadge: "\(activeVideoResolution.rawValue) · \(activeVideoCodec.rawValue) · \(Self.formatDuration(finalDuration))",
                        lutName: localizedLUTName(selectedLUT, lang: lang),
                        resolutionText: "\(activeVideoResolution.rawValue) \(activeVideoFPS.rawValue)fps",
                        locationText: activeLocationText,
                        timestamp: Date()
                    ))
                }
            }
            showToast(lang == .zhHant ? "✓ 影片已儲存" : "✓ Video Saved")
            return
        }

        let loc = activeCaptureLocation
        let locText = activeLocationText
        let lutTag = localizedLUTName(selectedLUT, lang: lang)
        let specBadge = "\(activeVideoResolution.rawValue) · \(activeVideoCodec.rawValue) · \(activeVideoFPS.rawValue)fps"

        videoQueue.async { [weak self] in
            guard let self else { return }
            self.isRecordingOnVideoQueue = false
            self.pendingVideoConfig = nil
            guard let writer = self.activeVideoWriter else { return }
            self.activeVideoWriter = nil

            writer.finish { [weak self] finishedURL in
                guard let url = finishedURL else {
                    Task { @MainActor [weak self] in
                        self?.showToast(lang == .zhHant ? "錄影時間過短或編碼失敗" : "Video recording failed")
                    }
                    return
                }

                Task.detached(priority: .userInitiated) { [weak self] in
                    let asset = AVAsset(url: url)
                    let gen = AVAssetImageGenerator(asset: asset)
                    gen.appliesPreferredTrackTransform = true
                    let thumbCG = try? gen.copyCGImage(at: .zero, actualTime: nil)
                    let cgBox = thumbCG.map { SendableCGImageBox(cgImage: $0) }

                    let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
                    guard status == .authorized || status == .limited else {
                        try? FileManager.default.removeItem(at: url)
                        await MainActor.run { [weak self] in
                            self?.showToast(lang == .zhHant ? "請開啟相簿權限" : "Photo Permission Needed")
                        }
                        return
                    }

                    let savedOK: Bool
                    do {
                        try await PHPhotoLibrary.shared().performChanges {
                            let req = PHAssetCreationRequest.forAsset()
                            req.location = loc
                            req.addResource(with: .video, fileURL: url, options: nil)
                        }
                        savedOK = true
                    } catch {
                        savedOK = false
                    }
                    try? FileManager.default.removeItem(at: url)

                    await MainActor.run { [weak self] in
                        guard let self else { return }
                        if savedOK {
                            self.showToast(lang == .zhHant ? "✓ 影片已儲存至相簿" : "✓ Video Saved")
                            if let cgBox {
                                self.appendGalleryItem(CapturedPhotoSummary(
                                    previewImage: UIImage(cgImage: cgBox.cgImage),
                                    rawImageData: nil,
                                    isVideo: true,
                                    formatLabel: "MOV",
                                    bayerBadge: specBadge,
                                    lutName: lutTag,
                                    resolutionText: specBadge,
                                    locationText: locText,
                                    timestamp: Date()
                                ))
                            }
                        } else {
                            self.showToast(lang == .zhHant ? "影片寫入相簿失敗" : "Video Save Failed")
                        }
                    }
                }
            }
        }
    }

    func cancelCountdown() {
        countdownTask?.cancel()
        countdownTask = nil
        countdownRemaining = 0
    }

    private func startCountdownAndCapture(seconds: Int) {
        countdownRemaining = seconds
        let tickFeedback = UIImpactFeedbackGenerator(style: .light)
        countdownTask = Task { @MainActor [weak self] in
            guard let self else { return }
            while self.countdownRemaining > 0 {
                tickFeedback.impactOccurred()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                if Task.isCancelled { return }
                self.countdownRemaining -= 1
            }
            self.executeCaptureNow()
        }
    }

    private func executeCaptureNow() {
        guard !isCapturing else { return }

        if isSimulatorMode {
            captureSimulatedPhoto()
            return
        }

        let context = PendingCaptureContext(
            lut: selectedLUT,
            lutIntensity: lutIntensity,
            saveFormat: saveFormat,
            aspectRatio: aspectRatio,
            sensorBadge: sensorFormatBadge,
            jpegQuality: activeJpegQuality,
            location: activeCaptureLocation,
            locationText: activeLocationText
        )
        let desiredFlash = flashOption.avFlashMode

        sessionQueue.async { [weak self] in
            guard let self else { return }

            let pureRawFormat = self.photoOutput.availableRawPhotoPixelFormatTypes.first(where: {
                !AVCapturePhotoOutput.isAppleProRAWPixelFormat($0)
            })

            let settings: AVCapturePhotoSettings
            if let rawFmt = pureRawFormat {
                settings = AVCapturePhotoSettings(rawPixelFormatType: rawFmt)
            } else {
                settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.jpeg])
            }

            if self.photoOutput.supportedFlashModes.contains(desiredFlash) {
                settings.flashMode = desiredFlash
            }
            settings.photoQualityPrioritization = .speed

            self.pendingLock.lock()
            self.pendingCaptures[settings.uniqueID] = context
            self.pendingLock.unlock()

            Task { @MainActor [weak self] in
                self?.isCapturing = true
            }

            self.photoOutput.capturePhoto(with: settings, delegate: self)
        }
    }

    // MARK: - 格式化輔助
    static func formatShutter(_ seconds: Double) -> String {
        guard seconds > 0 && seconds.isFinite else { return "1/125" }
        if seconds >= 0.95 {
            return String(format: "%.1f\"", seconds)
        } else if seconds >= 0.3 {
            return String(format: "%.2f\"", seconds)
        }
        let inv = max(1, Int((1.0 / seconds).rounded()))
        return "1/\(inv)"
    }

    nonisolated static func shortBayerPattern(_ format: OSType) -> String {
        let bytes: [CChar] = [
            CChar(truncatingIfNeeded: (format >> 24) & 0xFF),
            CChar(truncatingIfNeeded: (format >> 16) & 0xFF),
            CChar(truncatingIfNeeded: (format >> 8) & 0xFF),
            CChar(truncatingIfNeeded: format & 0xFF),
            0
        ]
        let lower = String(cString: bytes).lowercased()
        if lower.contains("rgg") { return "RGGB" }
        if lower.contains("bgg") { return "BGGR" }
        if lower.contains("grb") { return "GRBG" }
        if lower.contains("gbr") { return "GBRG" }
        return "RAW"
    }

    nonisolated static func describeBayerFormat(_ format: OSType) -> String {
        let bytes: [CChar] = [
            CChar(truncatingIfNeeded: (format >> 24) & 0xFF),
            CChar(truncatingIfNeeded: (format >> 16) & 0xFF),
            CChar(truncatingIfNeeded: (format >> 8) & 0xFF),
            CChar(truncatingIfNeeded: format & 0xFF),
            0
        ]
        let code = String(cString: bytes).trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = code.lowercased()
        let pattern = shortBayerPattern(format)
        let depth: String
        if lower.hasSuffix("4") || lower.hasSuffix("p") { depth = "14-bit" }
        else if lower.hasSuffix("2") { depth = "12-bit" }
        else { depth = "RAW" }
        return "\(pattern) \(depth) [\(code)] · 12MP"
    }

    nonisolated static func makeGPSMetadataDictionary(from location: CLLocation) -> [String: Any] {
        let lat = location.coordinate.latitude
        let lon = location.coordinate.longitude
        var gps: [String: Any] = [
            kCGImagePropertyGPSLatitude as String: abs(lat),
            kCGImagePropertyGPSLatitudeRef as String: lat >= 0 ? "N" : "S",
            kCGImagePropertyGPSLongitude as String: abs(lon),
            kCGImagePropertyGPSLongitudeRef as String: lon >= 0 ? "E" : "W"
        ]
        if location.verticalAccuracy >= 0 {
            gps[kCGImagePropertyGPSAltitude as String] = abs(location.altitude)
            gps[kCGImagePropertyGPSAltitudeRef as String] = location.altitude < 0 ? 1 : 0
        }
        return gps
    }

    // MARK: - 模擬器虛擬感光元件
    private func activateSimulatorMode() {
        isSimulatorMode = true
        isVariableApertureSupported = false
        supportsPureBayerRaw = true
        hasFrontCamera = true

        let simLenses = [
            CameraLensOption(id: "sim_0.5x", label: "0.5x", deviceType: .builtInUltraWideCamera, position: .back, aperture: 2.2),
            CameraLensOption(id: "sim_1x", label: "1x", deviceType: .builtInWideAngleCamera, position: .back, aperture: 1.78),
            CameraLensOption(id: "sim_3x", label: "3x", deviceType: .builtInTelephotoCamera, position: .back, aperture: 2.8),
            CameraLensOption(id: "sim_5x", label: "5x", deviceType: .builtInTelephotoCamera, position: .back, aperture: 2.8)
        ]
        rearLenses = simLenses
        currentLens = simLenses[1]
        lastRearLens = simLenses[1]
        frontLensOption = CameraLensOption(id: "sim_front", label: "Front", deviceType: .builtInWideAngleCamera, position: .front, aperture: 1.9)
        currentAperture = 1.78
        sensorFormatBadge = "SIM RGGB 14-bit [rgg4] · 12MP"
        shortSensorSpec = "RGGB 12MP"

        simulatorBaseImage = Self.makeSimulatorTestScene()
        renderSimulatorFrame()
    }

    private func renderSimulatorFrame() {
        guard isSimulatorMode, var img = simulatorBaseImage else { return }

        let zoomScale: CGFloat
        switch currentLens.label {
        case "0.5x": zoomScale = 0.85
        case "3x": zoomScale = 1.35
        case "5x": zoomScale = 1.65
        default: zoomScale = 1.0
        }
        if zoomScale != 1.0 {
            let ext = img.extent
            let cx = ext.midX, cy = ext.midY
            img = img
                .transformed(by: CGAffineTransform(translationX: -cx, y: -cy)
                    .scaledBy(x: max(1.0, zoomScale), y: max(1.0, zoomScale))
                    .translatedBy(x: cx, y: cy))
                .cropped(to: ext)
        }

        var totalEV = Double(evBias)
        if isManualExposure {
            let baseProduct = (1.0 / 125.0) * 100.0
            let currentProduct = shutterSeconds * Double(isoValue)
            totalEV += log2(max(0.0625, min(16.0, currentProduct / baseProduct)))
        }
        if abs(totalEV) > 0.02, let expFilter = CIFilter(name: "CIExposureAdjust") {
            expFilter.setValue(img, forKey: kCIInputImageKey)
            expFilter.setValue(totalEV, forKey: "inputEV")
            if let out = expFilter.outputImage { img = out }
        }

        if isManualWB, let tempFilter = CIFilter(name: "CITemperatureAndTint") {
            tempFilter.setValue(img, forKey: kCIInputImageKey)
            tempFilter.setValue(CIVector(x: 5200, y: 0), forKey: "inputNeutral")
            tempFilter.setValue(CIVector(x: CGFloat(wbKelvin), y: CGFloat(wbTint)), forKey: "inputTargetNeutral")
            if let out = tempFilter.outputImage { img = out }
        }

        if let filter = selectedLUT?.makeFilter(intensity: lutIntensity) {
            filter.setValue(img, forKey: kCIInputImageKey)
            if let out = filter.outputImage { img = out }
        }

        renderer.updateFrame(img)
    }

    private func captureSimulatedPhoto() {
        isCapturing = true
        let chosenLUT = selectedLUT
        let fmt = saveFormat
        let ratio = aspectRatio
        let locText = activeLocationText

        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 200_000_000)
            guard let self, var img = self.simulatorBaseImage else { return }
            if let filter = chosenLUT?.makeFilter(intensity: self.lutIntensity) {
                filter.setValue(img, forKey: kCIInputImageKey)
                if let out = filter.outputImage { img = out }
            }
            img = MetalCameraRenderer.centerCrop(image: img, portraitWidthToHeight: ratio.portraitWidthToHeight)
            if let cg = self.photoCIContext.createCGImage(img, from: img.extent) {
                let uiImg = UIImage(cgImage: cg)
                self.appendGalleryItem(CapturedPhotoSummary(
                    previewImage: uiImg,
                    rawImageData: uiImg.jpegData(compressionQuality: 0.96),
                    isVideo: false,
                    formatLabel: fmt.rawValue,
                    bayerBadge: self.sensorFormatBadge,
                    lutName: chosenLUT?.name ?? "OFF",
                    resolutionText: "\(Int(img.extent.width))×\(Int(img.extent.height))",
                    locationText: locText,
                    timestamp: Date()
                ))
            }
            self.isCapturing = false
            self.showToast("✓ \(fmt.rawValue)")
        }
    }

    private static func makeSimulatorTestScene() -> CIImage {
        let size = CGSize(width: 900, height: 1200)
        let renderer = UIGraphicsImageRenderer(size: size)
        let uiImage = renderer.image { ctx in
            let cg = ctx.cgContext
            let colors = [
                UIColor(red: 0.14, green: 0.22, blue: 0.36, alpha: 1).cgColor,
                UIColor(red: 0.36, green: 0.44, blue: 0.54, alpha: 1).cgColor,
                UIColor(red: 0.88, green: 0.62, blue: 0.42, alpha: 1).cgColor,
                UIColor(red: 0.18, green: 0.16, blue: 0.17, alpha: 1).cgColor
            ] as CFArray
            if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0.0, 0.38, 0.68, 1.0]) {
                cg.drawLinearGradient(grad, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
            }
            cg.setFillColor(UIColor(red: 0.98, green: 0.84, blue: 0.58, alpha: 0.92).cgColor)
            cg.fillEllipse(in: CGRect(x: 520, y: 470, width: 150, height: 150))

            let mountain = UIBezierPath()
            mountain.move(to: CGPoint(x: 0, y: 760))
            mountain.addLine(to: CGPoint(x: 240, y: 590))
            mountain.addLine(to: CGPoint(x: 470, y: 690))
            mountain.addLine(to: CGPoint(x: 710, y: 560))
            mountain.addLine(to: CGPoint(x: 900, y: 680))
            mountain.addLine(to: CGPoint(x: 900, y: 1200))
            mountain.addLine(to: CGPoint(x: 0, y: 1200))
            mountain.close()
            UIColor(red: 0.11, green: 0.13, blue: 0.16, alpha: 1).setFill()
            mountain.fill()

            let swatches: [UIColor] = [
                UIColor(red: 0.76, green: 0.58, blue: 0.50, alpha: 1),
                UIColor(red: 0.78, green: 0.24, blue: 0.22, alpha: 1),
                UIColor(red: 0.88, green: 0.68, blue: 0.20, alpha: 1),
                UIColor(red: 0.24, green: 0.56, blue: 0.36, alpha: 1),
                UIColor(red: 0.20, green: 0.46, blue: 0.68, alpha: 1),
                UIColor(red: 0.92, green: 0.92, blue: 0.90, alpha: 1)
            ]
            for (idx, color) in swatches.enumerated() {
                let rect = CGRect(x: 150 + CGFloat(idx) * 102, y: 840, width: 92, height: 64)
                color.setFill()
                UIBezierPath(roundedRect: rect, cornerRadius: 10).fill()
            }
        }
        return CIImage(image: uiImage) ?? CIImage(color: CIColor.gray).cropped(to: CGRect(origin: .zero, size: size))
    }
}

// MARK: - 即時觀景窗與即時 LUT 影片音視訊寫入管線
extension CameraEngine: AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    nonisolated func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        if output === audioOutput {
            if isRecordingOnVideoQueue {
                activeVideoWriter?.appendAudioSampleBuffer(sampleBuffer)
            }
            return
        }

        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        var image = CIImage(cvPixelBuffer: pixelBuffer)

        if let filter = activePreviewFilter {
            filter.setValue(image, forKey: kCIInputImageKey)
            if let outputImg = filter.outputImage {
                image = outputImg
            }
        }

        renderer.updateFrame(image)

        if isRecordingOnVideoQueue {
            if activeVideoWriter == nil, let cfg = pendingVideoConfig {
                let evenW = max(2, (Int(image.extent.width) / 2) * 2)
                let evenH = max(2, (Int(image.extent.height) / 2) * 2)
                activeVideoWriter = LUTVideoWriter(
                    width: evenW,
                    height: evenH,
                    codec: cfg.codec,
                    fps: cfg.fps,
                    includeAudio: cfg.includeAudio,
                    location: cfg.location,
                    ciContext: photoCIContext
                )
            }
            let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
            activeVideoWriter?.appendVideoImage(image, presentationTime: pts)
        }
    }
}

extension CameraEngine: AVCapturePhotoCaptureDelegate {
    nonisolated func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        pendingLock.lock()
        let context = pendingCaptures.removeValue(forKey: photo.resolvedSettings.uniqueID)
        pendingLock.unlock()

        if let error {
            Task { @MainActor [weak self] in
                self?.isCapturing = false
                self?.showToast(error.localizedDescription)
            }
            return
        }

        guard let fileData = photo.fileDataRepresentation() else {
            Task { @MainActor [weak self] in self?.isCapturing = false }
            return
        }

        let chosenLUT = context?.lut
        let lutStrength = context?.lutIntensity ?? 1.0
        let saveFmt = context?.saveFormat ?? .jpeg
        let ratio = context?.aspectRatio ?? .fourThree
        let sensorCode = context?.sensorBadge ?? "RAW"
        let jpegQuality = context?.jpegQuality ?? 0.96
        let captureLoc = context?.location
        let locText = context?.locationText
        let isVerifiedRaw = photo.isRawPhoto

        var workingImage: CIImage?
        if isVerifiedRaw, let rawFilter = CIRAWFilter(imageData: fileData, identifierHint: nil) {
            rawFilter.sharpnessAmount = 0.0
            rawFilter.luminanceNoiseReductionAmount = 0.0
            rawFilter.colorNoiseReductionAmount = 0.15
            workingImage = rawFilter.outputImage
        } else {
            workingImage = CIImage(data: fileData, options: [.applyOrientationProperty: true])
        }

        guard var outputImage = workingImage else {
            Task { @MainActor [weak self] in self?.isCapturing = false }
            return
        }

        outputImage = MetalCameraRenderer.centerCrop(
            image: outputImage,
            portraitWidthToHeight: ratio.portraitWidthToHeight
        )

        if let lutFilter = chosenLUT?.makeFilter(intensity: lutStrength) {
            lutFilter.setValue(outputImage, forKey: kCIInputImageKey)
            if let filtered = lutFilter.outputImage {
                outputImage = filtered
            }
        }

        if let captureLoc {
            let gpsDict = Self.makeGPSMetadataDictionary(from: captureLoc)
            var props = outputImage.properties
            props[kCGImagePropertyGPSDictionary as String] = gpsDict
            outputImage = outputImage.settingProperties(props)
        }

        let extent = outputImage.extent
        let resolutionText = "\(Int(extent.width))×\(Int(extent.height))"
        let colorSpace = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()

        guard let processedJpegData = photoCIContext.jpegRepresentation(
            of: outputImage,
            colorSpace: colorSpace,
            options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: jpegQuality]
        ) else {
            Task { @MainActor [weak self] in self?.isCapturing = false }
            return
        }

        let effectiveFormat: PhotoSaveFormat = isVerifiedRaw ? saveFmt : .jpeg
        let stamp = Int(Date().timeIntervalSince1970)
        let lutTag = chosenLUT?.name ?? "OFF"

        Task.detached(priority: .userInitiated) { [weak self] in
            let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard status == .authorized || status == .limited else {
                await MainActor.run { [weak self] in
                    self?.isCapturing = false
                    self?.showToast("Photo Permission Needed")
                }
                return
            }

            let (success, savedTag) = await Self.saveToPhotoLibraryAsync(
                effectiveFormat: effectiveFormat,
                rawData: fileData,
                jpegData: processedJpegData,
                location: captureLoc,
                stamp: stamp
            )

            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isCapturing = false
                if success {
                    self.showToast("✓ \(savedTag)")
                    if let thumbUIImage = UIImage(data: processedJpegData) {
                        self.appendGalleryItem(CapturedPhotoSummary(
                            previewImage: thumbUIImage,
                            rawImageData: isVerifiedRaw ? fileData : processedJpegData,
                            isVideo: false,
                            formatLabel: savedTag,
                            bayerBadge: isVerifiedRaw ? sensorCode : "YUV Standard",
                            lutName: lutTag,
                            resolutionText: resolutionText,
                            locationText: locText,
                            timestamp: Date()
                        ))
                    }
                } else {
                    self.showToast("Save Failed")
                }
            }
        }
    }

    private nonisolated static func saveToPhotoLibraryAsync(
        effectiveFormat: PhotoSaveFormat,
        rawData: Data,
        jpegData: Data,
        location: CLLocation?,
        stamp: Int
    ) async -> (Bool, String) {
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let req = PHAssetCreationRequest.forAsset()
                req.location = location

                switch effectiveFormat {
                case .jpeg:
                    let jpgOpts = PHAssetResourceCreationOptions()
                    jpgOpts.uniformTypeIdentifier = "public.jpeg"
                    jpgOpts.originalFilename = "ZSC_\(stamp).JPG"
                    req.addResource(with: .photo, data: jpegData, options: jpgOpts)

                case .dng:
                    let rawOpts = PHAssetResourceCreationOptions()
                    rawOpts.uniformTypeIdentifier = "com.adobe.raw-image"
                    rawOpts.originalFilename = "ZSC_\(stamp).DNG"
                    req.addResource(with: .photo, data: rawData, options: rawOpts)

                case .rawPlusJpeg:
                    let jpgOpts = PHAssetResourceCreationOptions()
                    jpgOpts.uniformTypeIdentifier = "public.jpeg"
                    jpgOpts.originalFilename = "ZSC_\(stamp).JPG"
                    req.addResource(with: .photo, data: jpegData, options: jpgOpts)

                    let rawOpts = PHAssetResourceCreationOptions()
                    rawOpts.uniformTypeIdentifier = "com.adobe.raw-image"
                    rawOpts.originalFilename = "ZSC_\(stamp).DNG"
                    req.addResource(with: .alternatePhoto, data: rawData, options: rawOpts)
                }
            }
            return (true, effectiveFormat.rawValue)
        } catch {
            guard effectiveFormat == .rawPlusJpeg else {
                return (false, effectiveFormat.rawValue)
            }
            do {
                try await PHPhotoLibrary.shared().performChanges {
                    let reqRaw = PHAssetCreationRequest.forAsset()
                    reqRaw.location = location
                    let rawOpts = PHAssetResourceCreationOptions()
                    rawOpts.uniformTypeIdentifier = "com.adobe.raw-image"
                    rawOpts.originalFilename = "ZSC_\(stamp).DNG"
                    reqRaw.addResource(with: .photo, data: rawData, options: rawOpts)

                    let reqJpg = PHAssetCreationRequest.forAsset()
                    reqJpg.location = location
                    reqJpg.addResource(with: .photo, data: jpegData, options: nil)
                }
                return (true, "DNG+JPG")
            } catch {
                return (false, effectiveFormat.rawValue)
            }
        }
    }
}
