import SwiftUI
import AVFoundation
import CoreImage
import CoreLocation
import CoreMotion
import ImageIO
import Metal
import Photos
import UniformTypeIdentifiers
import UIKit

struct PersistedGalleryIndexEntry: Codable, Sendable {
    let localIdentifier: String
    let isVideo: Bool
    let formatLabel: String
    let bayerBadge: String
    let lutName: String
    let resolutionText: String
    let focalLengthText: String?
    let locationText: String?
    let timestamp: Date
    let isImportedFromAlbum: Bool
    let isTrueRaw: Bool
}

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

private struct PreviewLUTSpec: Sendable {
    let dimension: Int
    let cubeData: Data
    let intensity: Float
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
    let baseEquivalentMM: CGFloat
}

struct CapturedPhotoSummary: Identifiable, @unchecked Sendable {
    let id = UUID()
    var previewImage: UIImage
    var rawImageData: Data?
    var assetLocalIdentifier: String?
    let isVideo: Bool
    let formatLabel: String
    let bayerBadge: String
    let lutName: String
    let resolutionText: String
    let focalLengthText: String?
    let locationText: String?
    let timestamp: Date
    var isImportedFromAlbum: Bool = false
    var isTrueRaw: Bool = true

    init(
        previewImage: UIImage,
        rawImageData: Data?,
        assetLocalIdentifier: String? = nil,
        isVideo: Bool,
        formatLabel: String,
        bayerBadge: String,
        lutName: String,
        resolutionText: String,
        focalLengthText: String? = nil,
        locationText: String?,
        timestamp: Date,
        isImportedFromAlbum: Bool = false,
        isTrueRaw: Bool = true
    ) {
        self.previewImage = previewImage
        self.rawImageData = rawImageData
        self.assetLocalIdentifier = assetLocalIdentifier
        self.isVideo = isVideo
        self.formatLabel = formatLabel
        self.bayerBadge = bayerBadge
        self.lutName = lutName
        self.resolutionText = resolutionText
        self.focalLengthText = focalLengthText
        self.locationText = locationText
        self.timestamp = timestamp
        self.isImportedFromAlbum = isImportedFromAlbum
        self.isTrueRaw = isTrueRaw
    }
}

private struct PendingCaptureContext: Sendable {
    let lut: LUTItem?
    let lutIntensity: Float
    let saveFormat: PhotoSaveFormat
    let aspectRatio: PhotoAspectRatio
    let cropZoomFactor: CGFloat
    let focalLengthText: String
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
    @Published var isTransitioningLens = false {
        didSet { renderer.setTransitionBlur(isTransitioningLens) }
    }

    // MARK: - 即時亮度直方圖、電子水平儀與橫向 UI 自動旋轉
    @Published var histogramBins: [Float] = Array(repeating: 0.06, count: 32)
    @Published var hasHighlightClipping: Bool = false
    @Published var horizonTiltDegrees: Double = 0.0
    @Published var isHorizonLevel: Bool = true
    @Published var uiRotationDegrees: Double = 0.0
    @Published var isSystemCameraControlFullscreen: Bool = false

    // MARK: - 拍攝設定
    @Published var saveFormat: PhotoSaveFormat = .jpeg
    @Published var aspectRatio: PhotoAspectRatio = .fourThree {
        didSet {
            if captureMode == .video {
                renderer.setTargetPortraitRatio(9.0 / 16.0, boxRatio: nil)
            } else {
                renderer.setTargetPortraitRatio(aspectRatio.portraitWidthToHeight)
            }
            persistCurrentCameraStateIfEnabled()
        }
    }
    @Published var flashOption: FlashOption = .off {
        didSet { persistCurrentCameraStateIfEnabled() }
    }
    @Published var selfTimer: SelfTimerOption = .off {
        didSet { persistCurrentCameraStateIfEnabled() }
    }
    @Published var countdownRemaining: Int = 0

    // MARK: - 鏡頭自動偵測、35mm 等效焦距無段縮放與經典街拍焦段切換
    @Published var rearLenses: [CameraLensOption] = []
    @Published var currentLens: CameraLensOption = CameraLensOption(
        id: "back_24mm",
        label: "24mm",
        deviceType: .builtInWideAngleCamera,
        position: .back,
        aperture: 1.78,
        baseEquivalentMM: 24
    )
    @Published var currentEquivalentMM: CGFloat = 24
    @Published var isUsingFrontCamera = false
    @Published var hasFrontCamera = false

    // MARK: - LUT 濾鏡與強度（純 DNG 模式下自動鎖定無濾鏡原圖，切回 JPG / R+J 自動恢復）
    @Published var availableLUTs: [LUTItem] = []
    /// 使用者在「濾鏡清單管理」中隱藏的項目 id（只是不顯示在相機轉盤，檔案不會被刪除）
    @Published var hiddenLUTIDs: Set<String> = LUTManager.loadHiddenLUTIDs()

    /// 相機轉盤實際顯示的濾鏡；目前正在使用的濾鏡即使被隱藏也會保留，避免轉盤索引錯亂
    var visibleLUTs: [LUTItem] {
        availableLUTs.filter { !hiddenLUTIDs.contains($0.id) || $0.id == selectedLUT?.id }
    }

    func setLUTHidden(_ item: LUTItem, hidden: Bool) {
        if hidden {
            hiddenLUTIDs.insert(item.id)
            if selectedLUT?.id == item.id { selectedLUT = nil }
        } else {
            hiddenLUTIDs.remove(item.id)
        }
        LUTManager.saveHiddenLUTIDs(hiddenLUTIDs)
    }

    func setLUTsHidden(_ items: [LUTItem], hidden: Bool) {
        for item in items {
            if hidden {
                hiddenLUTIDs.insert(item.id)
                if selectedLUT?.id == item.id { selectedLUT = nil }
            } else {
                hiddenLUTIDs.remove(item.id)
            }
        }
        LUTManager.saveHiddenLUTIDs(hiddenLUTIDs)
    }

    func showAllLUTs() {
        hiddenLUTIDs.removeAll()
        LUTManager.saveHiddenLUTIDs(hiddenLUTIDs)
    }
    @Published var selectedLUT: LUTItem? = nil {
        didSet {
            syncPreviewLUT()
            persistCurrentCameraStateIfEnabled()
        }
    }
    @Published var lutIntensity: Float = 1.0 {
        didSet {
            syncPreviewLUT()
            if !isScrubbingLUTIntensityActive {
                persistCurrentCameraStateIfEnabled()
            }
        }
    }
    var isScrubbingLUTIntensityActive: Bool = false
    private var stashedLUTBeforeDNG: LUTItem? = nil
    private var isRestoringPersistedState = false
    private var hasRestoredPersistedState = false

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
    var activePreserveLastSettings: Bool = true
    nonisolated(unsafe) var activeHistogramEnabled: Bool = true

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
    private var lensBlurTimeoutTask: Task<Void, Never>?
    private var transitionToken: UInt64 = 0
    private var simulatorBaseImage: CIImage?
    private let motionManager = CMMotionManager()
    private var hasHydratedGalleryOnce = false
    private static let galleryIndexDefaultsKey = "zsc_gallery_index_v1"

    private nonisolated let previewLUTLock = NSLock()
    nonisolated(unsafe) private var activePreviewLUTSpec: PreviewLUTSpec? = nil
    nonisolated(unsafe) private var activeTargetEquivalentMM: CGFloat = 24.0
    nonisolated(unsafe) private var backUltraWideBaseMM: CGFloat = 13.0
    nonisolated(unsafe) private var backWideBaseMM: CGFloat = 24.0
    nonisolated(unsafe) private var backTeleBaseMM: CGFloat = 77.0
    nonisolated(unsafe) private var frontLensBaseMM: CGFloat = 24.0
    nonisolated(unsafe) private var isLensSwitchInFlight: Bool = false
    nonisolated(unsafe) private var activeTransitionToken: UInt64 = 0
    nonisolated(unsafe) private var pendingTransitionDeviceType: AVCaptureDevice.DeviceType? = nil
    nonisolated(unsafe) private var pendingTransitionPosition: AVCaptureDevice.Position? = nil
    nonisolated(unsafe) private var arrivedTransitionFrames: Int = 0
    nonisolated(unsafe) private var lastHistogramTimestamp: CFAbsoluteTime = 0
    nonisolated(unsafe) var activeHistogramThrottled: Bool = false
    nonisolated(unsafe) private var hardwareFocalSliderStorage: AnyObject? = nil
    nonisolated(unsafe) private var hardwareFocalSliderBounds: ClosedRange<Float> = 13.0...120.0
    nonisolated(unsafe) private var hardwareEVSliderStorage: AnyObject? = nil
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
        startMotionAndHorizonTracking()
        hydratePersistedGalleryFromPhotoKit()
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
            renderer.setTargetPortraitRatio(9.0 / 16.0, boxRatio: nil)
            syncDNGFilterLockState(lang: lang, showHint: false)
            if activeRecordAudio && AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                Task { @MainActor [weak self] in
                    _ = await AVCaptureDevice.requestAccess(for: .audio)
                    self?.reconfigureSessionForActiveMode()
                }
                return
            }
        } else {
            renderer.setTargetPortraitRatio(aspectRatio.portraitWidthToHeight)
            syncDNGFilterLockState(lang: lang, showHint: false)
        }
        reconfigureSessionForActiveMode()
        persistCurrentCameraStateIfEnabled()
    }

    // MARK: - 儲存格式切換與純 DNG 原圖無濾鏡鎖定
    var isPureDNGNoFilterLocked: Bool {
        captureMode == .photo && saveFormat == .dng
    }

    func setSaveFormat(_ newFormat: PhotoSaveFormat, lang: AppLanguage, showHint: Bool = true) {
        guard newFormat != saveFormat else { return }
        saveFormat = newFormat
        syncDNGFilterLockState(lang: lang, showHint: showHint)
        persistCurrentCameraStateIfEnabled()
    }

    func cycleSaveFormat(lang: AppLanguage) {
        let all = PhotoSaveFormat.allCases
        if let idx = all.firstIndex(of: saveFormat) {
            let next = all[(idx + 1) % all.count]
            setSaveFormat(next, lang: lang, showHint: true)
        }
    }

    private func syncDNGFilterLockState(lang: AppLanguage, showHint: Bool) {
        if isPureDNGNoFilterLocked {
            if selectedLUT != nil {
                stashedLUTBeforeDNG = selectedLUT
                selectedLUT = nil
            }
            if showHint {
                showToast(
                    lang == .zhHant
                        ? "純 DNG 模式：固定無濾鏡原圖（切回 JPG / R+J 自動恢復濾鏡）"
                        : "Pure DNG: Ungraded RAW (LUT restores in JPG / R+J)"
                )
            }
        } else {
            if selectedLUT == nil, let stashed = stashedLUTBeforeDNG {
                selectedLUT = availableLUTs.first(where: { $0.id == stashed.id }) ?? stashed
                stashedLUTBeforeDNG = nil
                if showHint, let restored = selectedLUT {
                    showToast(
                        lang == .zhHant
                            ? "已恢復濾鏡 [\(restored.name)]"
                            : "Restored LUT [\(restored.name)]"
                    )
                }
            }
        }
    }

    // MARK: - 本機儲存／還原上次拍攝設定（100% 存放於本機 UserDefaults）
    func persistCurrentCameraStateIfEnabled() {
        guard activePreserveLastSettings, !isRestoringPersistedState else { return }
        let ud = UserDefaults.standard
        ud.set(saveFormat.rawValue, forKey: "zsc_last_saveFormat")
        ud.set(aspectRatio.rawValue, forKey: "zsc_last_aspectRatio")
        ud.set(Double(currentEquivalentMM), forKey: "zsc_last_focalMM")
        ud.set(selectedLUT?.id ?? "", forKey: "zsc_last_lutID")
        ud.set(stashedLUTBeforeDNG?.id ?? "", forKey: "zsc_last_stashedLutID")
        ud.set(lutIntensity, forKey: "zsc_last_lutIntensity")
        ud.set(flashOption.rawValue, forKey: "zsc_last_flash")
        ud.set(selfTimer.rawValue, forKey: "zsc_last_selfTimer")
    }

    func restorePersistedCameraStateIfNeeded(enabled: Bool, lang: AppLanguage) {
        activePreserveLastSettings = enabled
        guard enabled, !hasRestoredPersistedState else { return }
        hasRestoredPersistedState = true
        let ud = UserDefaults.standard
        guard ud.object(forKey: "zsc_last_saveFormat") != nil else { return }

        isRestoringPersistedState = true
        defer { isRestoringPersistedState = false }

        if let ratioRaw = ud.string(forKey: "zsc_last_aspectRatio"),
           let ratio = PhotoAspectRatio(rawValue: ratioRaw) {
            aspectRatio = ratio
        }
        if let flashRaw = ud.string(forKey: "zsc_last_flash"),
           let flash = FlashOption(rawValue: flashRaw) {
            flashOption = flash
        }
        let timerVal = ud.integer(forKey: "zsc_last_selfTimer")
        if let timer = SelfTimerOption(rawValue: timerVal) {
            selfTimer = timer
        }
        if ud.object(forKey: "zsc_last_lutIntensity") != nil {
            lutIntensity = max(0.05, min(1.0, ud.float(forKey: "zsc_last_lutIntensity")))
        }
        if let stashedID = ud.string(forKey: "zsc_last_stashedLutID"), !stashedID.isEmpty {
            stashedLUTBeforeDNG = availableLUTs.first(where: { $0.id == stashedID })
        }
        if let lutID = ud.string(forKey: "zsc_last_lutID"), !lutID.isEmpty {
            selectedLUT = availableLUTs.first(where: { $0.id == lutID })
        }
        if let fmtRaw = ud.string(forKey: "zsc_last_saveFormat"),
           let fmt = PhotoSaveFormat(rawValue: fmtRaw) {
            saveFormat = fmt
            syncDNGFilterLockState(lang: lang, showHint: false)
        }
        let savedMM = ud.double(forKey: "zsc_last_focalMM")
        if savedMM >= 12.0 {
            setEquivalentFocalLength(CGFloat(savedMM), persist: false)
        }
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

    // MARK: - 自動偵測機型所有實體光學鏡頭（以 35mm 等效焦距 mm 表示）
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

        var wideBaseMM: CGFloat = 24
        if let wideDev = discovery.devices.first(where: { $0.deviceType == .builtInWideAngleCamera }) {
            let est = Self.estimateEquivalentFocalMM(fovDegrees: Double(wideDev.activeFormat.videoFieldOfView), fallback: 24)
            wideBaseMM = est >= 25.2 ? 26 : 24
        }

        let teleMultiplier = Self.detectTelephotoOpticalMultiplier()
        var detected: [CameraLensOption] = []

        for device in discovery.devices {
            switch device.deviceType {
            case .builtInUltraWideCamera:
                let estUW = Self.estimateEquivalentFocalMM(fovDegrees: Double(device.activeFormat.videoFieldOfView), fallback: 13)
                let uwMM: CGFloat = (estUW >= 13.6 && estUW <= 15.5) ? 14 : 13
                backUltraWideBaseMM = uwMM
                detected.append(CameraLensOption(
                    id: "back_\(Int(uwMM))mm",
                    label: "\(Int(uwMM))mm",
                    deviceType: .builtInUltraWideCamera,
                    position: .back,
                    aperture: device.lensAperture,
                    baseEquivalentMM: uwMM
                ))
            case .builtInWideAngleCamera:
                backWideBaseMM = wideBaseMM
                detected.append(CameraLensOption(
                    id: "back_\(Int(wideBaseMM))mm",
                    label: "\(Int(wideBaseMM))mm",
                    deviceType: .builtInWideAngleCamera,
                    position: .back,
                    aperture: device.lensAperture,
                    baseEquivalentMM: wideBaseMM
                ))
            case .builtInTelephotoCamera:
                let rawTeleMM = Self.snapTelephotoFocalMM(wideBaseMM * CGFloat(teleMultiplier))
                backTeleBaseMM = rawTeleMM
                detected.append(CameraLensOption(
                    id: "back_\(Int(rawTeleMM))mm",
                    label: "\(Int(rawTeleMM))mm",
                    deviceType: .builtInTelephotoCamera,
                    position: .back,
                    aperture: device.lensAperture,
                    baseEquivalentMM: rawTeleMM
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
            let estFront = Self.estimateEquivalentFocalMM(fovDegrees: Double(frontDev.activeFormat.videoFieldOfView), fallback: 24)
            let frontMM = max(20, min(28, estFront.rounded()))
            frontLensBaseMM = frontMM
            frontLensOption = CameraLensOption(
                id: "front_\(Int(frontMM))mm",
                label: "\(Int(frontMM))mm",
                deviceType: .builtInWideAngleCamera,
                position: .front,
                aperture: frontDev.lensAperture,
                baseEquivalentMM: frontMM
            )
        }

        if detected.isEmpty {
            activateSimulatorMode()
        } else {
            rearLenses = detected
            let defaultWide = detected.first(where: { $0.deviceType == .builtInWideAngleCamera }) ?? detected[0]
            currentLens = defaultWide
            lastRearLens = defaultWide
            currentEquivalentMM = defaultWide.baseEquivalentMM
            activeTargetEquivalentMM = defaultWide.baseEquivalentMM
            renderer.setTargetEquivalentMM(defaultWide.baseEquivalentMM)
            currentAperture = defaultWide.aperture
        }
    }

    private static func estimateEquivalentFocalMM(fovDegrees: Double, fallback: CGFloat) -> CGFloat {
        guard fovDegrees > 8.0 && fovDegrees < 150.0 else { return fallback }
        // 35mm 全片幅 4:3 等效水平寬度約 34.61mm (對角線 43.27mm × 0.8)
        let rad = fovDegrees * .pi / 180.0
        let focal = (34.613 / 2.0) / tan(rad / 2.0)
        return CGFloat(focal)
    }

    private static func snapTelephotoFocalMM(_ rawMM: CGFloat) -> CGFloat {
        let standardAppleTeles: [CGFloat] = [48, 50, 52, 65, 72, 77, 100, 120]
        if let closest = standardAppleTeles.min(by: { abs($0 - rawMM) < abs($1 - rawMM) }),
           abs(closest - rawMM) <= 4.0 {
            return closest
        }
        return rawMM.rounded()
    }

    private static func detectTelephotoOpticalMultiplier() -> Double {
        if let triple = AVCaptureDevice.default(.builtInTripleCamera, for: .video, position: .back) {
            if let last = triple.virtualDeviceSwitchOverVideoZoomFactors.last {
                return last.doubleValue * 0.5
            }
        }
        if let dual = AVCaptureDevice.default(.builtInDualCamera, for: .video, position: .back) {
            if let last = dual.virtualDeviceSwitchOverVideoZoomFactors.last {
                return last.doubleValue
            }
        }
        return 3.0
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
        let minMM = Float(minEquivalentMM)
        let maxMM = Float(maxEquivalentMM)
        let initMM = Float(currentEquivalentMM)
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

            // iOS 18+ 支援 iPhone 16/17/18 側邊實體「相機控制鈕 (Camera Control)」手指滑動無段調焦距與曝光補償
            if #available(iOS 18.0, *), self.session.supportsControls {
                for ctrl in self.session.controls {
                    self.session.removeControl(ctrl)
                }
                let safeMax = max(minMM + 1, maxMM)
                let sliderBounds = minMM...safeMax
                self.hardwareFocalSliderBounds = sliderBounds

                let focalSlider = AVCaptureSlider("Focal mm", symbolName: "camera.aperture", in: sliderBounds)
                focalSlider.setActionQueue(self.sessionQueue) { [weak self] newMM in
                    Task { @MainActor [weak self] in
                        self?.setEquivalentFocalLength(
                            CGFloat(newMM),
                            isInteractivePinch: false,
                            persist: true,
                            syncHardwareControl: false
                        )
                    }
                }
                focalSlider.value = min(safeMax, max(minMM, initMM))
                if self.session.canAddControl(focalSlider) {
                    self.session.addControl(focalSlider)
                    self.hardwareFocalSliderStorage = focalSlider
                }

                let evSlider = AVCaptureSlider("EV", symbolName: "plusminus.circle", in: -2.0...2.0)
                evSlider.setActionQueue(self.sessionQueue) { [weak self] newEV in
                    Task { @MainActor [weak self] in
                        self?.setExposureBias(newEV, syncHardwareControl: false)
                    }
                }
                evSlider.value = 0.0
                if self.session.canAddControl(evSlider) {
                    self.session.addControl(evSlider)
                    self.hardwareEVSliderStorage = evSlider
                }

                self.session.setControlsDelegate(self, queue: self.sessionQueue)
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

    // MARK: - 35mm 等效焦距計算、雙指無段縮放與街拍焦段 (26 / 28 / 35 / 50mm) 快速切換
    var formattedFocalMM: String {
        "\(Int(currentEquivalentMM.rounded()))mm"
    }

    var minEquivalentMM: CGFloat {
        if isUsingFrontCamera {
            return currentLens.baseEquivalentMM
        }
        return rearLenses.map(\.baseEquivalentMM).min() ?? 24
    }

    var maxEquivalentMM: CGFloat {
        if isUsingFrontCamera {
            return min(50, currentLens.baseEquivalentMM * 2.1)
        }
        let maxOptical = rearLenses.map(\.baseEquivalentMM).max() ?? 26
        return max(120, min(240, maxOptical * 2.5))
    }

    var currentCropZoomFactor: CGFloat {
        max(1.0, currentEquivalentMM / max(10.0, currentLens.baseEquivalentMM))
    }

    /// 提供畫面快速切換按鈕清單：涵蓋超廣角、原生廣角、攝影師經典 26mm / 28mm / 35mm / 50mm 以及實體望遠鏡頭
    var quickFocalPresetsMM: [Int] {
        if isUsingFrontCamera {
            let base = Int(currentLens.baseEquivalentMM.rounded())
            return Array(Set([base, 28, 35])).sorted()
        }

        var set = Set<Int>([26, 28, 35, 50])
        for lens in rearLenses {
            set.insert(Int(lens.baseEquivalentMM.rounded()))
        }
        return set.sorted()
    }

    func setEquivalentFocalLength(
        _ targetMM: CGFloat,
        isInteractivePinch: Bool = false,
        persist: Bool = true,
        syncHardwareControl: Bool = true
    ) {
        let clampedMM = max(minEquivalentMM, min(maxEquivalentMM, targetMM))
        currentEquivalentMM = clampedMM
        activeTargetEquivalentMM = clampedMM

        if syncHardwareControl, #available(iOS 18.0, *) {
            let val = Float(clampedMM)
            sessionQueue.async { [weak self] in
                guard let self, let slider = self.hardwareFocalSliderStorage as? AVCaptureSlider else { return }
                let bounds = self.hardwareFocalSliderBounds
                slider.value = min(bounds.upperBound, max(bounds.lowerBound, val))
            }
        }

        var didTriggerLensSwitch = false
        if !isUsingFrontCamera && !isRecordingVideo {
            if isInteractivePinch {
                // 雙指縮放進行中採用遲滯區間（Hysteresis）與單一佇列保護，徹底避免在 24mm 交界來回切換鏡頭造成閃爍與忽大忽小
                if !isLensSwitchInFlight, let desired = chooseRearLensWithHysteresis(for: clampedMM) {
                    if desired != currentLens {
                        didTriggerLensSwitch = true
                        switchLens(to: desired, preserveTargetMM: clampedMM)
                    }
                }
            } else {
                let candidate = rearLenses.last(where: { $0.baseEquivalentMM <= clampedMM + 0.25 })
                    ?? rearLenses.first
                    ?? currentLens
                if candidate != currentLens {
                    didTriggerLensSwitch = true
                    switchLens(to: candidate, preserveTargetMM: clampedMM)
                }
            }
        }

        // 未切換實體鏡頭時才立刻更新渲染焦距；有切換實體鏡頭時改由新鏡頭首幀抵達再同步，避免模糊期間舊畫面比例跳動
        if !didTriggerLensSwitch {
            renderer.setTargetEquivalentMM(clampedMM)
        }

        if isSimulatorMode {
            renderSimulatorFrame()
        }
        if persist && !isInteractivePinch {
            persistCurrentCameraStateIfEnabled()
        }
    }

    /// 雙指縮放放開後，平順落位至最佳原生光學鏡頭（因逐幀帶有 frameBaseMM，切換過程畫面比例完全不跳動）
    func settleOptimalLensAfterPinch() {
        if !isUsingFrontCamera && !isRecordingVideo {
            let candidate = rearLenses.last(where: { $0.baseEquivalentMM <= currentEquivalentMM + 0.25 })
                ?? rearLenses.first
                ?? currentLens
            if candidate != currentLens {
                switchLens(to: candidate, preserveTargetMM: currentEquivalentMM)
            }
        }
        persistCurrentCameraStateIfEnabled()
    }

    private func chooseRearLensWithHysteresis(for mm: CGFloat) -> CameraLensOption? {
        guard rearLenses.count > 1 else { return rearLenses.first }
        let currBase = currentLens.baseEquivalentMM

        // 往下縮小至更廣角鏡頭：一旦低於目前鏡頭原生廣角極限 (< currBase - 0.2mm) 才切換至更廣鏡頭
        if mm < currBase - 0.2 {
            return rearLenses.last(where: { $0.baseEquivalentMM <= mm + 0.25 }) ?? rearLenses.first
        }

        // 往上放大至更長焦鏡頭：需超過下一顆實體鏡頭基礎焦距 12%（例如 24mm 需超過 27mm）才切換，避免在 23~26mm 頻繁震盪
        if let nextLonger = rearLenses.first(where: { $0.baseEquivalentMM > currBase + 1.0 }),
           mm >= nextLonger.baseEquivalentMM * 1.12 {
            return rearLenses.last(where: { mm >= $0.baseEquivalentMM * 1.08 }) ?? nextLonger
        }

        return currentLens
    }

    func cycleNextFocalPreset() {
        let presets = quickFocalPresetsMM
        guard !presets.isEmpty else { return }
        let curr = Int(currentEquivalentMM.rounded())
        if let next = presets.first(where: { $0 > curr + 1 }) {
            setEquivalentFocalLength(CGFloat(next))
        } else if let first = presets.first {
            setEquivalentFocalLength(CGFloat(first))
        }
    }

    func switchLens(to lens: CameraLensOption, preserveTargetMM: CGFloat? = nil) {
        guard !isRecordingVideo else { return }
        let targetMM = preserveTargetMM ?? lens.baseEquivalentMM
        currentEquivalentMM = targetMM
        activeTargetEquivalentMM = targetMM

        guard lens != currentLens else {
            renderer.setTargetEquivalentMM(targetMM)
            if isSimulatorMode { renderSimulatorFrame() }
            return
        }
        currentLens = lens
        isUsingFrontCamera = (lens.position == .front)
        if lens.position == .back {
            lastRearLens = lens
        }
        resetExposureAndLocksStateOnly()

        if isSimulatorMode {
            renderer.setTargetEquivalentMM(targetMM)
            withAnimation(.easeOut(duration: 0.08)) { isTransitioningLens = true }
            currentAperture = lens.aperture
            supportsPureBayerRaw = (lens.position == .back)
            sensorFormatBadge = lens.position == .back ? "SIM RGGB 14-bit [rgg4] · 12MP" : "SIM FRONT YUV"
            shortSensorSpec = lens.position == .back ? "RGGB 12MP" : "YUV"
            renderSimulatorFrame()
            lensBlurTimeoutTask?.cancel()
            lensBlurTimeoutTask = Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 180_000_000)
                withAnimation(.easeOut(duration: 0.2)) { self?.isTransitioningLens = false }
            }
            return
        }

        // 遞增本次切換序號並立即凍結模糊（待新鏡頭送出 3 幀穩定畫面後才解除）
        transitionToken &+= 1
        let currentToken = transitionToken
        withAnimation(.easeOut(duration: 0.09)) {
            isTransitioningLens = true
        }
        videoQueue.async { [weak self] in
            self?.activeTransitionToken = currentToken
            self?.pendingTransitionDeviceType = lens.deviceType
            self?.pendingTransitionPosition = lens.position
            self?.arrivedTransitionFrames = 0
        }

        // 僅作硬體異常防卡死保底（1.5 秒），正常情況會由新鏡頭穩定幀提前取消
        lensBlurTimeoutTask?.cancel()
        lensBlurTimeoutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard let self, !Task.isCancelled, self.transitionToken == currentToken else { return }
            self.videoQueue.async { [weak self] in
                guard let self, self.activeTransitionToken == currentToken else { return }
                self.pendingTransitionDeviceType = nil
                self.pendingTransitionPosition = nil
            }
            self.renderer.setTargetEquivalentMM(self.activeTargetEquivalentMM)
            withAnimation(.easeOut(duration: 0.22)) {
                self.isTransitioningLens = false
            }
        }

        let isPhotoMode = (captureMode == .photo)
        let stab = (!isPhotoMode && activeVideoStabilization)
        let mirrorPhoto = activeMirrorFrontPhoto
        isLensSwitchInFlight = true

        sessionQueue.async { [weak self] in
            guard let self else { return }
            defer { self.isLensSwitchInFlight = false }
            guard let newDevice = AVCaptureDevice.default(lens.deviceType, for: .video, position: lens.position),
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
            switchLens(to: target, preserveTargetMM: target.baseEquivalentMM)
        } else if let front = frontLensOption {
            switchLens(to: front, preserveTargetMM: front.baseEquivalentMM)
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

        let zoom = currentCropZoomFactor
        let unzoomedX = 0.5 + (max(0.0, min(1.0, normalizedPoint.x)) - 0.5) / zoom
        let unzoomedY = 0.5 + (max(0.0, min(1.0, normalizedPoint.y)) - 0.5) / zoom
        let clampedX = max(0.0, min(1.0, unzoomedX))
        let clampedY = max(0.0, min(1.0, unzoomedY))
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

    func setExposureBias(_ bias: Float, syncHardwareControl: Bool = true) {
        let clamped = max(-2.0, min(2.0, bias))
        evBias = clamped
        if syncHardwareControl, #available(iOS 18.0, *) {
            sessionQueue.async { [weak self] in
                if let slider = self?.hardwareEVSliderStorage as? AVCaptureSlider {
                    slider.value = clamped
                }
            }
        }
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

    // MARK: - LUT 管理（執行緒安全之不可變 PreviewLUTSpec + GPU 即時強度混合，零延遲不掉幀）
    private func syncPreviewLUT() {
        let spec: PreviewLUTSpec?
        if !isPureDNGNoFilterLocked, let chosen = selectedLUT, lutIntensity > 0.005 {
            spec = PreviewLUTSpec(
                dimension: chosen.dimension,
                cubeData: chosen.cubeData,
                intensity: max(0.0, min(1.0, lutIntensity))
            )
        } else {
            spec = nil
        }

        previewLUTLock.lock()
        activePreviewLUTSpec = spec
        previewLUTLock.unlock()

        if isSimulatorMode {
            renderSimulatorFrame()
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
        syncPreviewLUT()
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
        // 先於主執行緒將任意來源 UIImage (含 HEIC / CIImage / EXIF 旋轉) 正規化為 128×128 點陣 CGImage，避免傳遞 48MP 原圖並確保 100% 可讀取
        let sampleDim = CGSize(width: 128, height: 128)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1.0
        let normalizedUI = UIGraphicsImageRenderer(size: sampleDim, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: sampleDim))
        }
        guard let cg = normalizedUI.cgImage ?? image.cgImage else {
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
                if self.isPureDNGNoFilterLocked {
                    self.stashedLUTBeforeDNG = self.availableLUTs.first(where: { $0.id == created.id }) ?? created
                } else {
                    self.selectedLUT = self.availableLUTs.first(where: { $0.id == created.id }) ?? created
                    self.lutIntensity = 1.0
                    self.syncPreviewLUT()
                }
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

    /// 以已產生好的 .cube 文字建立自訂風格（配對校準使用）。成功回傳新建立的濾鏡並直接套用。
    @discardableResult
    func addCustomStyleFromCubeContent(_ cube: String, customName: String?, lang: AppLanguage) -> LUTItem? {
        do {
            let result = try LUTManager.addCustomStyleFromCubeContent(
                cube,
                customName: customName,
                allowOverwriteOldest: true,
                lang: lang
            )
            let created = result.item
            availableLUTs = LUTManager.loadAllLUTs(lang: lang)
            let resolved = availableLUTs.first(where: { $0.id == created.id }) ?? created
            if isPureDNGNoFilterLocked {
                stashedLUTBeforeDNG = resolved
            } else {
                selectedLUT = resolved
                lutIntensity = 1.0
                syncPreviewLUT()
            }
            let maxSlots = LUTManager.maxCustomStyleCount
            if let overwritten = result.overwrittenName {
                showToast(
                    lang == .zhHant
                        ? "✓ 已覆蓋最舊 [\(overwritten)] → 新增 [\(resolved.name)] (\(customStyleCount)/\(maxSlots))"
                        : "✓ Overwrote [\(overwritten)] → [\(resolved.name)] (\(customStyleCount)/\(maxSlots))"
                )
            } else {
                showToast(
                    lang == .zhHant
                        ? "✓ 已新增 [\(resolved.name)] (\(customStyleCount)/\(maxSlots))"
                        : "✓ Added [\(resolved.name)] (\(customStyleCount)/\(maxSlots))"
                )
            }
            return resolved
        } catch {
            showToast(error.localizedDescription)
            return nil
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

    // MARK: - 電子水平儀與橫向 UI 自動旋轉 (CoreMotion 免額外權限、100% 本機感測)
    private func startMotionAndHorizonTracking() {
        guard motionManager.isDeviceMotionAvailable, !motionManager.isDeviceMotionActive else { return }
        // 省電與減少發燒：12Hz 已足以追蹤水平儀，原本 28Hz 會讓介面頻繁重繪
        motionManager.deviceMotionUpdateInterval = 1.0 / 12.0
        motionManager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let g = motion?.gravity else { return }
            let gx = g.x, gy = g.y, gz = g.z
            Task { @MainActor [weak self] in
                self?.processGravityVector(gx: gx, gy: gy, gz: gz)
            }
        }
    }

    private func processGravityVector(gx: Double, gy: Double, gz: Double) {
        // 手機平放桌面時維持既有方向不亂跳
        guard abs(gz) < 0.86 else { return }

        // 1. 具遲滯防抖之橫向／直向 UI 旋轉角度判別 (0° 直立, 90° 橫向機頂朝左, -90° 橫向機頂朝右)
        var targetUI: Double = uiRotationDegrees
        if abs(gx) > abs(gy) + 0.16 {
            targetUI = (gx < 0) ? 90.0 : -90.0
        } else if abs(gy) > abs(gx) + 0.16 {
            targetUI = 0.0
        }
        if targetUI != uiRotationDegrees {
            withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                uiRotationDegrees = targetUI
            }
        }

        // 2. 相對於當前拍攝水平線的傾斜角度 (-30° ~ +30°)
        let rawAngleDeg = atan2(gx, -gy) * 180.0 / .pi
        // 找出距離最近的 90° 基準軸 (-180, -90, 0, 90, 180)
        let nearestCardinal = (rawAngleDeg / 90.0).rounded() * 90.0
        let tilt = max(-30.0, min(30.0, rawAngleDeg - nearestCardinal))
        let newTilt = horizonTiltDegrees * 0.65 + tilt * 0.35
        // 變化很小時不更新，避免整個介面不斷重繪
        if abs(newTilt - horizonTiltDegrees) > 0.12 {
            horizonTiltDegrees = newTilt
        }
        let levelNow = abs(horizonTiltDegrees) <= 0.85
        if levelNow != isHorizonLevel {
            isHorizonLevel = levelNow
        }
    }

    /// App 不在前景時停止感測器，回到前景再恢復（減少耗電與發燒）
    func setPerformanceThrottled(_ throttled: Bool) {
        activeHistogramThrottled = throttled
        if throttled {
            motionManager.stopDeviceMotionUpdates()
        } else {
            startMotionAndHorizonTracking()
        }
    }

    // MARK: - 零重複空間 PhotoKit 相片集索引持久化（App 僅存 PHAsset localIdentifier，重開即可完整載入且 0MB 額外空間）
    func appendGalleryItem(_ summary: CapturedPhotoSummary) {
        if let localID = summary.assetLocalIdentifier, !localID.isEmpty {
            galleryItems.removeAll { $0.assetLocalIdentifier == localID }
        }
        var stored = summary
        // 若已有系統相簿 localIdentifier 且具備相簿讀取權限，釋放舊項目的記憶體原檔 Data 以節省 RAM（需要分享或編輯時即時從系統相簿串流讀取！）
        lastCapturedPhoto = stored
        galleryItems.insert(stored, at: 0)
        if galleryItems.count > 120 {
            galleryItems.removeLast(galleryItems.count - 120)
        }

        let canReadLibrary = {
            let st = PHPhotoLibrary.authorizationStatus(for: .readWrite)
            return st == .authorized || st == .limited
        }()
        if canReadLibrary && galleryItems.count > 6 {
            for idx in 6..<galleryItems.count where galleryItems[idx].assetLocalIdentifier != nil {
                galleryItems[idx].rawImageData = nil
            }
        }
        savePersistedGalleryIndex()
    }

    func removeGalleryItem(_ summary: CapturedPhotoSummary, deleteFromSystemPhotos: Bool = false) {
        removeGalleryItems([summary], deleteFromSystemPhotos: deleteFromSystemPhotos)
    }

    func removeGalleryItems(_ targets: [CapturedPhotoSummary], deleteFromSystemPhotos: Bool = false) {
        let targetIDs = Set(targets.map(\.id))
        let assetIDs = targets.compactMap(\.assetLocalIdentifier).filter { !$0.isEmpty }
        galleryItems.removeAll { targetIDs.contains($0.id) }
        lastCapturedPhoto = galleryItems.first
        savePersistedGalleryIndex()

        if deleteFromSystemPhotos && !assetIDs.isEmpty {
            Task.detached(priority: .userInitiated) {
                let fetched = PHAsset.fetchAssets(withLocalIdentifiers: assetIDs, options: nil)
                guard fetched.count > 0 else { return }
                try? await PHPhotoLibrary.shared().performChanges {
                    PHAssetChangeRequest.deleteAssets(fetched)
                }
            }
        }
    }

    private func savePersistedGalleryIndex() {
        let entries: [PersistedGalleryIndexEntry] = galleryItems.compactMap { item in
            guard let localID = item.assetLocalIdentifier, !localID.isEmpty else { return nil }
            return PersistedGalleryIndexEntry(
                localIdentifier: localID,
                isVideo: item.isVideo,
                formatLabel: item.formatLabel,
                bayerBadge: item.bayerBadge,
                lutName: item.lutName,
                resolutionText: item.resolutionText,
                focalLengthText: item.focalLengthText,
                locationText: item.locationText,
                timestamp: item.timestamp,
                isImportedFromAlbum: item.isImportedFromAlbum,
                isTrueRaw: item.isTrueRaw
            )
        }
        if let encoded = try? JSONEncoder().encode(entries) {
            UserDefaults.standard.set(encoded, forKey: Self.galleryIndexDefaultsKey)
        }
    }

    /// 於啟動或取得相簿讀取權限後，直接從 iOS 系統相簿讀取本 App 拍攝／匯入的相片縮圖（完全不複製檔案、不佔雙倍手機容量！）
    func hydratePersistedGalleryFromPhotoKit() {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized || status == .limited else { return }
        guard let data = UserDefaults.standard.data(forKey: Self.galleryIndexDefaultsKey),
              let entries = try? JSONDecoder().decode([PersistedGalleryIndexEntry].self, from: data),
              !entries.isEmpty else { return }

        let existingAssetIDs = Set(galleryItems.compactMap(\.assetLocalIdentifier))
        let missingEntries = entries.filter { !existingAssetIDs.contains($0.localIdentifier) }
        guard !missingEntries.isEmpty else { return }

        let fetchResult = PHAsset.fetchAssets(withLocalIdentifiers: missingEntries.map(\.localIdentifier), options: nil)
        var assetsByID: [String: PHAsset] = [:]
        fetchResult.enumerateObjects { asset, _, _ in
            assetsByID[asset.localIdentifier] = asset
        }

        let validEntries = missingEntries.filter { assetsByID[$0.localIdentifier] != nil }
        guard !validEntries.isEmpty else {
            // 若使用者已在系統相簿刪光，同步清理本機索引
            if galleryItems.isEmpty {
                UserDefaults.standard.removeObject(forKey: Self.galleryIndexDefaultsKey)
            }
            return
        }

        Task { @MainActor [weak self] in
            guard let self else { return }
            var loadedItems: [CapturedPhotoSummary] = []
            for entry in validEntries {
                guard let asset = assetsByID[entry.localIdentifier] else { continue }
                if let thumb = await Self.requestThumbnailImage(for: asset, targetDimension: 900) {
                    loadedItems.append(CapturedPhotoSummary(
                        previewImage: thumb,
                        rawImageData: nil,
                        assetLocalIdentifier: entry.localIdentifier,
                        isVideo: entry.isVideo,
                        formatLabel: entry.formatLabel,
                        bayerBadge: entry.bayerBadge,
                        lutName: entry.lutName,
                        resolutionText: entry.resolutionText,
                        focalLengthText: entry.focalLengthText,
                        locationText: entry.locationText,
                        timestamp: entry.timestamp,
                        isImportedFromAlbum: entry.isImportedFromAlbum,
                        isTrueRaw: entry.isTrueRaw
                    ))
                }
            }
            guard !loadedItems.isEmpty else { return }
            let currentIDs = Set(self.galleryItems.compactMap(\.assetLocalIdentifier))
            let deduped = loadedItems.filter {
                guard let id = $0.assetLocalIdentifier else { return true }
                return !currentIDs.contains(id)
            }
            self.galleryItems.append(contentsOf: deduped)
            self.galleryItems.sort { $0.timestamp > $1.timestamp }
            self.lastCapturedPhoto = self.galleryItems.first
            self.savePersistedGalleryIndex()
        }
    }

    /// 按需從系統相簿串流載入原始 DNG / JPG 完整檔案資料（供全螢幕高清放大、原生分享與暗房編輯使用，零重複佔用儲存空間）
    func loadFullImageData(for summary: CapturedPhotoSummary) async -> Data? {
        if let inMemory = summary.rawImageData {
            return inMemory
        }
        guard let localID = summary.assetLocalIdentifier, !localID.isEmpty else { return nil }
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized || status == .limited else { return nil }
        let fetched = PHAsset.fetchAssets(withLocalIdentifiers: [localID], options: nil)
        guard let asset = fetched.firstObject else { return nil }
        return await Self.streamPrimaryAssetResourceData(for: asset, preferRaw: summary.isTrueRaw)
    }

    func loadHighResDisplayImage(for summary: CapturedPhotoSummary) async -> UIImage? {
        if summary.rawImageData != nil {
            return summary.previewImage
        }
        guard let localID = summary.assetLocalIdentifier, !localID.isEmpty else {
            return summary.previewImage
        }
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard status == .authorized || status == .limited else {
            return summary.previewImage
        }
        let fetched = PHAsset.fetchAssets(withLocalIdentifiers: [localID], options: nil)
        guard let asset = fetched.firstObject else { return summary.previewImage }
        return await Self.requestThumbnailImage(for: asset, targetDimension: 2600) ?? summary.previewImage
    }

    private nonisolated static func requestThumbnailImage(for asset: PHAsset, targetDimension: CGFloat) async -> UIImage? {
        await withCheckedContinuation { continuation in
            let opts = PHImageRequestOptions()
            opts.deliveryMode = .highQualityFormat
            opts.resizeMode = .fast
            opts.isNetworkAccessAllowed = false
            opts.isSynchronous = false
            let size = CGSize(width: targetDimension, height: targetDimension)
            var didResume = false
            PHImageManager.default().requestImage(
                for: asset,
                targetSize: size,
                contentMode: .aspectFit,
                options: opts
            ) { image, info in
                let isDegraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
                if !isDegraded && !didResume {
                    didResume = true
                    continuation.resume(returning: image)
                }
            }
        }
    }

    private nonisolated static func streamPrimaryAssetResourceData(for asset: PHAsset, preferRaw: Bool) async -> Data? {
        let resources = PHAssetResource.assetResources(for: asset)
        let chosen: PHAssetResource?
        if preferRaw {
            chosen = resources.first(where: {
                $0.type == .alternatePhoto || $0.uniformTypeIdentifier.lowercased().contains("raw") || $0.originalFilename.lowercased().hasSuffix(".dng")
            }) ?? resources.first
        } else {
            chosen = resources.first(where: { $0.type == .photo }) ?? resources.first
        }
        guard let targetResource = chosen else { return nil }

        return await withCheckedContinuation { continuation in
            let reqOpts = PHAssetResourceRequestOptions()
            reqOpts.isNetworkAccessAllowed = false
            var buffer = Data()
            PHAssetResourceManager.default().requestData(
                for: targetResource,
                options: reqOpts,
                dataReceivedHandler: { chunk in
                    buffer.append(chunk)
                },
                completionHandler: { error in
                    if error == nil && !buffer.isEmpty {
                        continuation.resume(returning: buffer)
                    } else {
                        continuation.resume(returning: nil)
                    }
                }
            )
        }
    }

    func importLibraryPhotoToGallery(data: Data, assetIdentifier: String? = nil, lang: AppLanguage) {
        let detected = Self.detectImportedImageFormat(data: data, lang: lang)
        guard let uiImg = UIImage(data: data) else { return }
        let w = Int(uiImg.size.width * uiImg.scale)
        let h = Int(uiImg.size.height * uiImg.scale)
        let item = CapturedPhotoSummary(
            previewImage: uiImg,
            rawImageData: data,
            assetLocalIdentifier: assetIdentifier,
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

                    let videoIDBox = CreatedAssetIDBox()
                    let savedOK: Bool
                    do {
                        try await PHPhotoLibrary.shared().performChanges {
                            let req = PHAssetCreationRequest.forAsset()
                            req.location = loc
                            req.addResource(with: .video, fileURL: url, options: nil)
                            videoIDBox.rawID = req.placeholderForCreatedAsset?.localIdentifier
                        }
                        savedOK = true
                    } catch {
                        savedOK = false
                    }
                    try? FileManager.default.removeItem(at: url)
                    let capturedVideoID = videoIDBox.rawID

                    await MainActor.run { [weak self] in
                        guard let self else { return }
                        if savedOK {
                            self.showToast(lang == .zhHant ? "✓ 影片已儲存至相簿" : "✓ Video Saved")
                            if let cgBox {
                                self.appendGalleryItem(CapturedPhotoSummary(
                                    previewImage: UIImage(cgImage: cgBox.cgImage),
                                    rawImageData: nil,
                                    assetLocalIdentifier: capturedVideoID,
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

        let activeLUTForCapture: LUTItem? = isPureDNGNoFilterLocked ? nil : selectedLUT
        let context = PendingCaptureContext(
            lut: activeLUTForCapture,
            lutIntensity: lutIntensity,
            saveFormat: saveFormat,
            aspectRatio: aspectRatio,
            cropZoomFactor: currentCropZoomFactor,
            focalLengthText: formattedFocalMM,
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

            // 純 Bayer RAW 拍攝時，AVFoundation 強制要求實體 device.videoZoomFactor 必須為 1.0
            if pureRawFormat != nil, let dev = self.currentDevice, dev.videoZoomFactor != 1.0 {
                if (try? dev.lockForConfiguration()) != nil {
                    dev.videoZoomFactor = 1.0
                    dev.unlockForConfiguration()
                }
            }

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
            CameraLensOption(id: "sim_13mm", label: "13mm", deviceType: .builtInUltraWideCamera, position: .back, aperture: 2.2, baseEquivalentMM: 13),
            CameraLensOption(id: "sim_24mm", label: "24mm", deviceType: .builtInWideAngleCamera, position: .back, aperture: 1.78, baseEquivalentMM: 24),
            CameraLensOption(id: "sim_77mm", label: "77mm", deviceType: .builtInTelephotoCamera, position: .back, aperture: 2.8, baseEquivalentMM: 77),
            CameraLensOption(id: "sim_120mm", label: "120mm", deviceType: .builtInTelephotoCamera, position: .back, aperture: 2.8, baseEquivalentMM: 120)
        ]
        rearLenses = simLenses
        currentLens = simLenses[1]
        lastRearLens = simLenses[1]
        currentEquivalentMM = 24
        activeTargetEquivalentMM = 24
        backUltraWideBaseMM = 13
        backWideBaseMM = 24
        backTeleBaseMM = 77
        frontLensBaseMM = 24
        renderer.setTargetEquivalentMM(24)
        frontLensOption = CameraLensOption(id: "sim_front", label: "24mm", deviceType: .builtInWideAngleCamera, position: .front, aperture: 1.9, baseEquivalentMM: 24)
        currentAperture = 1.78
        sensorFormatBadge = "SIM RGGB 14-bit [rgg4] · 12MP"
        shortSensorSpec = "RGGB 12MP"

        simulatorBaseImage = Self.makeSimulatorTestScene()
        renderSimulatorFrame()
    }

    private func renderSimulatorFrame() {
        guard isSimulatorMode, var img = simulatorBaseImage else { return }

        let simOpticalScale = max(0.75, min(2.2, currentLens.baseEquivalentMM / 24.0))
        if abs(simOpticalScale - 1.0) > 0.01 {
            let ext = img.extent
            let cx = ext.midX, cy = ext.midY
            img = img
                .transformed(by: CGAffineTransform(translationX: -cx, y: -cy)
                    .scaledBy(x: max(1.0, simOpticalScale), y: max(1.0, simOpticalScale))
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

        if !isPureDNGNoFilterLocked, let filter = selectedLUT?.makeFilter(intensity: lutIntensity) {
            filter.setValue(img, forKey: kCIInputImageKey)
            if let out = filter.outputImage { img = out }
        }

        renderer.updateFrame(img, frameBaseMM: currentLens.baseEquivalentMM)
    }

    private func captureSimulatedPhoto() {
        isCapturing = true
        let chosenLUT: LUTItem? = isPureDNGNoFilterLocked ? nil : selectedLUT
        let fmt = saveFormat
        let ratio = aspectRatio
        let zoom = currentCropZoomFactor
        let focalText = formattedFocalMM
        let locText = activeLocationText

        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 200_000_000)
            guard let self, let rawBase = self.simulatorBaseImage else { return }

            // 1. 無濾鏡 RAW 原圖縮圖（供 DNG 與 RAW+JPG 中的 DNG 項目使用）
            let rawCG = self.photoCIContext.createCGImage(rawBase, from: rawBase.extent)
            let rawUI = rawCG.map { UIImage(cgImage: $0) }

            // 2. 經焦距裁切 + 比例裁切 + LUT 調色之零銳化 JPG
            var graded = MetalCameraRenderer.centerZoomCrop(image: rawBase, zoomFactor: zoom)
            graded = MetalCameraRenderer.centerCrop(image: graded, portraitWidthToHeight: ratio.portraitWidthToHeight)
            if let filter = chosenLUT?.makeFilter(intensity: self.lutIntensity) {
                filter.setValue(graded, forKey: kCIInputImageKey)
                if let out = filter.outputImage { graded = out }
            }

            if fmt == .dng {
                if let rawUI {
                    self.appendGalleryItem(CapturedPhotoSummary(
                        previewImage: rawUI,
                        rawImageData: rawUI.jpegData(compressionQuality: 1.0),
                        isVideo: false,
                        formatLabel: "DNG",
                        bayerBadge: self.sensorFormatBadge,
                        lutName: "RAW",
                        resolutionText: "\(Int(rawBase.extent.width))×\(Int(rawBase.extent.height))",
                        focalLengthText: "\(Int(self.currentLens.baseEquivalentMM.rounded()))mm",
                        locationText: locText,
                        timestamp: Date(),
                        isTrueRaw: true
                    ))
                }
            } else if fmt == .rawPlusJpeg {
                if let rawUI {
                    self.appendGalleryItem(CapturedPhotoSummary(
                        previewImage: rawUI,
                        rawImageData: rawUI.jpegData(compressionQuality: 1.0),
                        isVideo: false,
                        formatLabel: "DNG",
                        bayerBadge: self.sensorFormatBadge,
                        lutName: "RAW",
                        resolutionText: "\(Int(rawBase.extent.width))×\(Int(rawBase.extent.height))",
                        focalLengthText: "\(Int(self.currentLens.baseEquivalentMM.rounded()))mm",
                        locationText: locText,
                        timestamp: Date(),
                        isTrueRaw: true
                    ))
                }
                if let cg = self.photoCIContext.createCGImage(graded, from: graded.extent) {
                    let uiImg = UIImage(cgImage: cg)
                    self.appendGalleryItem(CapturedPhotoSummary(
                        previewImage: uiImg,
                        rawImageData: uiImg.jpegData(compressionQuality: 0.96),
                        isVideo: false,
                        formatLabel: "JPG",
                        bayerBadge: self.sensorFormatBadge,
                        lutName: chosenLUT?.name ?? "OFF",
                        resolutionText: "\(Int(graded.extent.width))×\(Int(graded.extent.height))",
                        focalLengthText: focalText,
                        locationText: locText,
                        timestamp: Date(),
                        isTrueRaw: false
                    ))
                }
            } else {
                if let cg = self.photoCIContext.createCGImage(graded, from: graded.extent) {
                    let uiImg = UIImage(cgImage: cg)
                    self.appendGalleryItem(CapturedPhotoSummary(
                        previewImage: uiImg,
                        rawImageData: uiImg.jpegData(compressionQuality: 0.96),
                        isVideo: false,
                        formatLabel: "JPG",
                        bayerBadge: self.sensorFormatBadge,
                        lutName: chosenLUT?.name ?? "OFF",
                        resolutionText: "\(Int(graded.extent.width))×\(Int(graded.extent.height))",
                        focalLengthText: focalText,
                        locationText: locText,
                        timestamp: Date(),
                        isTrueRaw: false
                    ))
                }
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

        // 1. 直接從該幀所屬 AVCaptureConnection 讀取實際拍攝此幀的實體鏡頭基礎焦距，切換期間丟棄舊鏡頭殘餘幀並待新鏡頭穩定後才解除模糊
        let frameBaseMM: CGFloat
        if let srcDevice = (connection.inputPorts.first?.input as? AVCaptureDeviceInput)?.device {
            if let expectedType = pendingTransitionDeviceType,
               let expectedPos = pendingTransitionPosition {
                if srcDevice.deviceType == expectedType && srcDevice.position == expectedPos {
                    arrivedTransitionFrames += 1
                    if arrivedTransitionFrames == 1 {
                        // 新鏡頭首幀抵達時才套用目標焦距，避免模糊期間舊畫面比例跳動
                        renderer.setTargetEquivalentMM(activeTargetEquivalentMM)
                    }
                    if arrivedTransitionFrames >= 3 {
                        let completedToken = activeTransitionToken
                        pendingTransitionDeviceType = nil
                        pendingTransitionPosition = nil
                        Task { @MainActor [weak self] in
                            guard let self, self.transitionToken == completedToken else { return }
                            self.lensBlurTimeoutTask?.cancel()
                            self.lensBlurTimeoutTask = nil
                            withAnimation(.easeOut(duration: 0.22)) {
                                self.isTransitioningLens = false
                            }
                        }
                    }
                } else {
                    // 切換進行中：直接丟棄舊鏡頭管線內殘留的緩衝幀，徹底杜絕舊焦段畫面閃現
                    return
                }
            }

            if srcDevice.position == .front {
                frameBaseMM = frontLensBaseMM
            } else {
                switch srcDevice.deviceType {
                case .builtInUltraWideCamera:
                    frameBaseMM = backUltraWideBaseMM
                case .builtInTelephotoCamera:
                    frameBaseMM = backTeleBaseMM
                default:
                    frameBaseMM = backWideBaseMM
                }
            }
        } else {
            frameBaseMM = backWideBaseMM
        }

        // 2. 以不可變之 functional applyingFilter + GPU CIDissolveTransition 套用即時 3D LUT（無跨執行緒 CIFilter 競爭、無 CPU 大陣列重算阻塞）
        previewLUTLock.lock()
        let lutSpec = activePreviewLUTSpec
        previewLUTLock.unlock()

        if let spec = lutSpec {
            let cs = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
            let fullGraded = image.applyingFilter("CIColorCubeWithColorSpace", parameters: [
                "inputCubeDimension": spec.dimension,
                "inputCubeData": spec.cubeData,
                "inputColorSpace": cs
            ])
            if spec.intensity >= 0.995 {
                image = fullGraded
            } else {
                let srcExtent = image.extent
                image = image
                    .applyingFilter("CIDissolveTransition", parameters: [
                        kCIInputTargetImageKey: fullGraded,
                        kCIInputTimeKey: spec.intensity
                    ])
                    .cropped(to: srcExtent)
            }
        }

        renderer.updateFrame(image, frameBaseMM: frameBaseMM)

        // 3. 節流計算 32-bin 即時亮度直方圖 (~7fps, GPU CIAreaHistogram 僅 512 bytes，完全不影響 60fps 預覽)
        let nowTS = CFAbsoluteTimeGetCurrent()
        if activeHistogramEnabled && !activeHistogramThrottled && (nowTS - lastHistogramTimestamp) >= 0.3 {
            lastHistogramTimestamp = nowTS
            // 先縮到約 160px 寬再統計，計算量不到原本的 1%
            let fullExt = image.extent
            let hScale = min(1.0, 160.0 / max(1.0, fullExt.width))
            let histSource = hScale < 1.0
                ? image.transformed(by: CGAffineTransform(scaleX: hScale, y: hScale))
                : image
            let ext = histSource.extent
            if ext.width > 16, ext.height > 16,
               let histFilter = CIFilter(name: "CIAreaHistogram", parameters: [
                   kCIInputImageKey: histSource,
                   kCIInputExtentKey: CIVector(cgRect: ext),
                   "inputCount": 32,
                   "inputScale": 1.0
               ]),
               let histOut = histFilter.outputImage {
                var rawFloats = [Float](repeating: 0, count: 32 * 4)
                photoCIContext.render(
                    histOut,
                    toBitmap: &rawFloats,
                    rowBytes: 32 * 4 * MemoryLayout<Float>.size,
                    bounds: CGRect(x: 0, y: 0, width: 32, height: 1),
                    format: .RGBAf,
                    colorSpace: nil
                )
                var lumaBins = [Float](repeating: 0, count: 32)
                var peak: Float = 0.0001
                for i in 0..<32 {
                    let r = max(0, rawFloats[i * 4])
                    let g = max(0, rawFloats[i * 4 + 1])
                    let b = max(0, rawFloats[i * 4 + 2])
                    let y = sqrtf(0.2126 * r + 0.7152 * g + 0.0722 * b)
                    lumaBins[i] = y
                    if y > peak { peak = y }
                }
                let normalized = lumaBins.map { min(1.0, max(0.03, $0 / peak)) }
                let clipped = (rawFloats[31 * 4] + rawFloats[31 * 4 + 1] + rawFloats[31 * 4 + 2]) > 0.08
                Task { @MainActor [weak self] in
                    self?.histogramBins = normalized
                    self?.hasHighlightClipping = clipped
                }
            }
        }

        if isRecordingOnVideoQueue {
            let targetMM = activeTargetEquivalentMM
            let frameZoom = max(1.0, targetMM / max(10.0, frameBaseMM))
            let zoomedVideoImage = MetalCameraRenderer.centerZoomCrop(image: image, zoomFactor: frameZoom)
            if activeVideoWriter == nil, let cfg = pendingVideoConfig {
                let evenW = max(2, (Int(zoomedVideoImage.extent.width) / 2) * 2)
                let evenH = max(2, (Int(zoomedVideoImage.extent.height) / 2) * 2)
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
            activeVideoWriter?.appendVideoImage(zoomedVideoImage, presentationTime: pts)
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
        let cropZoom = context?.cropZoomFactor ?? 1.0
        let focalText = context?.focalLengthText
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
            if rawFilter.isLocalToneMapSupported {
                rawFilter.localToneMapAmount = 0.0
            }
            workingImage = rawFilter.outputImage
        } else {
            workingImage = CIImage(data: fileData, options: [.applyOrientationProperty: true])
        }

        guard let ungradedRawCI = workingImage else {
            Task { @MainActor [weak self] in self?.isCapturing = false }
            return
        }

        let effectiveFormat: PhotoSaveFormat = isVerifiedRaw ? saveFmt : .jpeg
        let colorSpace = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()

        // A. 若儲存包含 DNG (純 DNG 或 RAW+JPG)，準備完全無濾鏡、無數位裁切的純 RAW 原圖預覽縮圖，確保與相簿 DNG 及編輯器 100% 一致
        var ungradedRawPreviewData: Data? = nil
        let rawExtent = ungradedRawCI.extent
        let rawResolutionText = "\(Int(rawExtent.width))×\(Int(rawExtent.height))"
        if effectiveFormat == .dng || effectiveFormat == .rawPlusJpeg {
            let maxPreviewDim: CGFloat = 1920
            let scale = min(1.0, maxPreviewDim / max(rawExtent.width, rawExtent.height))
            let previewCI = scale < 0.999
                ? ungradedRawCI.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
                : ungradedRawCI
            ungradedRawPreviewData = photoCIContext.jpegRepresentation(
                of: previewCI,
                colorSpace: colorSpace,
                options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.92]
            )
        }

        // B. 零銳化 + 等效焦距裁切 + 比例裁切 + 3D LUT 調色之廣色域 JPEG
        var outputImage = MetalCameraRenderer.centerZoomCrop(image: ungradedRawCI, zoomFactor: cropZoom)
        outputImage = MetalCameraRenderer.centerCrop(
            image: outputImage,
            portraitWidthToHeight: ratio.portraitWidthToHeight
        )

        if effectiveFormat != .dng, let lutFilter = chosenLUT?.makeFilter(intensity: lutStrength) {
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

        let processedJpegData: Data
        if effectiveFormat == .dng {
            processedJpegData = ungradedRawPreviewData ?? Data()
        } else {
            guard let jpg = photoCIContext.jpegRepresentation(
                of: outputImage,
                colorSpace: colorSpace,
                options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: jpegQuality]
            ) else {
                Task { @MainActor [weak self] in self?.isCapturing = false }
                return
            }
            processedJpegData = jpg
        }

        let stamp = Int(Date().timeIntervalSince1970)
        let lutTag = (effectiveFormat == .dng) ? "RAW" : (chosenLUT?.name ?? "OFF")
        let rawThumbDataSnapshot = ungradedRawPreviewData

        Task.detached(priority: .userInitiated) { [weak self] in
            let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard status == .authorized || status == .limited else {
                await MainActor.run { [weak self] in
                    self?.isCapturing = false
                    self?.showToast("Photo Permission Needed")
                }
                return
            }

            let saveResult = await Self.saveToPhotoLibraryAsync(
                effectiveFormat: effectiveFormat,
                rawData: fileData,
                jpegData: processedJpegData,
                location: captureLoc,
                stamp: stamp
            )

            await MainActor.run { [weak self] in
                guard let self else { return }
                self.isCapturing = false
                if saveResult.success {
                    self.showToast("✓ \(saveResult.savedTag)")
                    switch effectiveFormat {
                    case .dng:
                        if let rawPreview = rawThumbDataSnapshot.flatMap({ UIImage(data: $0) }) {
                            self.appendGalleryItem(CapturedPhotoSummary(
                                previewImage: rawPreview,
                                rawImageData: fileData,
                                assetLocalIdentifier: saveResult.rawLocalID,
                                isVideo: false,
                                formatLabel: "DNG",
                                bayerBadge: sensorCode,
                                lutName: "RAW",
                                resolutionText: rawResolutionText,
                                focalLengthText: focalText,
                                locationText: locText,
                                timestamp: Date(),
                                isTrueRaw: true
                            ))
                        }

                    case .rawPlusJpeg:
                        // 先插入 DNG 原圖、再插入套用濾鏡後的 JPG，讓相片集直接並排呈現兩張獨立檔案！
                        if let rawPreview = rawThumbDataSnapshot.flatMap({ UIImage(data: $0) }) {
                            self.appendGalleryItem(CapturedPhotoSummary(
                                previewImage: rawPreview,
                                rawImageData: fileData,
                                assetLocalIdentifier: saveResult.rawLocalID,
                                isVideo: false,
                                formatLabel: "DNG",
                                bayerBadge: sensorCode,
                                lutName: "RAW",
                                resolutionText: rawResolutionText,
                                focalLengthText: focalText,
                                locationText: locText,
                                timestamp: Date(),
                                isTrueRaw: true
                            ))
                        }
                        if let jpgPreview = UIImage(data: processedJpegData) {
                            self.appendGalleryItem(CapturedPhotoSummary(
                                previewImage: jpgPreview,
                                rawImageData: processedJpegData,
                                assetLocalIdentifier: saveResult.jpgLocalID,
                                isVideo: false,
                                formatLabel: "JPG",
                                bayerBadge: sensorCode,
                                lutName: lutTag,
                                resolutionText: resolutionText,
                                focalLengthText: focalText,
                                locationText: locText,
                                timestamp: Date(),
                                isTrueRaw: false
                            ))
                        }

                    case .jpeg:
                        if let thumbUIImage = UIImage(data: processedJpegData) {
                            self.appendGalleryItem(CapturedPhotoSummary(
                                previewImage: thumbUIImage,
                                rawImageData: processedJpegData,
                                assetLocalIdentifier: saveResult.jpgLocalID,
                                isVideo: false,
                                formatLabel: "JPG",
                                bayerBadge: isVerifiedRaw ? sensorCode : "YUV Standard",
                                lutName: lutTag,
                                resolutionText: resolutionText,
                                focalLengthText: focalText,
                                locationText: locText,
                                timestamp: Date(),
                                isTrueRaw: false
                            ))
                        }
                    }
                } else {
                    self.showToast("Save Failed")
                }
            }
        }
    }

    private final class CreatedAssetIDBox: @unchecked Sendable {
        var rawID: String? = nil
        var jpgID: String? = nil
    }

    private nonisolated static func saveToPhotoLibraryAsync(
        effectiveFormat: PhotoSaveFormat,
        rawData: Data,
        jpegData: Data,
        location: CLLocation?,
        stamp: Int
    ) async -> (success: Bool, savedTag: String, rawLocalID: String?, jpgLocalID: String?) {
        let idBox = CreatedAssetIDBox()
        do {
            try await PHPhotoLibrary.shared().performChanges {
                switch effectiveFormat {
                case .jpeg:
                    let req = PHAssetCreationRequest.forAsset()
                    req.location = location
                    let jpgOpts = PHAssetResourceCreationOptions()
                    jpgOpts.uniformTypeIdentifier = "public.jpeg"
                    jpgOpts.originalFilename = "ZSC_\(stamp).JPG"
                    req.addResource(with: .photo, data: jpegData, options: jpgOpts)
                    idBox.jpgID = req.placeholderForCreatedAsset?.localIdentifier

                case .dng:
                    let req = PHAssetCreationRequest.forAsset()
                    req.location = location
                    let rawOpts = PHAssetResourceCreationOptions()
                    rawOpts.uniformTypeIdentifier = "com.adobe.raw-image"
                    rawOpts.originalFilename = "ZSC_\(stamp).DNG"
                    req.addResource(with: .photo, data: rawData, options: rawOpts)
                    idBox.rawID = req.placeholderForCreatedAsset?.localIdentifier

                case .rawPlusJpeg:
                    let reqRaw = PHAssetCreationRequest.forAsset()
                    reqRaw.location = location
                    let rawOpts = PHAssetResourceCreationOptions()
                    rawOpts.uniformTypeIdentifier = "com.adobe.raw-image"
                    rawOpts.originalFilename = "ZSC_\(stamp).DNG"
                    reqRaw.addResource(with: .photo, data: rawData, options: rawOpts)
                    idBox.rawID = reqRaw.placeholderForCreatedAsset?.localIdentifier

                    let reqJpg = PHAssetCreationRequest.forAsset()
                    reqJpg.location = location
                    let jpgOpts = PHAssetResourceCreationOptions()
                    jpgOpts.uniformTypeIdentifier = "public.jpeg"
                    jpgOpts.originalFilename = "ZSC_\(stamp).JPG"
                    reqJpg.addResource(with: .photo, data: jpegData, options: jpgOpts)
                    idBox.jpgID = reqJpg.placeholderForCreatedAsset?.localIdentifier
                }
            }
            return (
                true,
                effectiveFormat == .rawPlusJpeg ? "RAW + JPG" : effectiveFormat.rawValue,
                idBox.rawID,
                idBox.jpgID
            )
        } catch {
            return (false, effectiveFormat.rawValue, nil, nil)
        }
    }
}

@available(iOS 18.0, *)
extension CameraEngine: AVCaptureSessionControlsDelegate {
    nonisolated func sessionControlsDidBecomeActive(_ session: AVCaptureSession) {}

    nonisolated func sessionControlsWillEnterFullscreenAppearance(_ session: AVCaptureSession) {
        Task { @MainActor [weak self] in
            self?.isSystemCameraControlFullscreen = true
        }
    }

    nonisolated func sessionControlsWillExitFullscreenAppearance(_ session: AVCaptureSession) {
        Task { @MainActor [weak self] in
            self?.isSystemCameraControlFullscreen = false
        }
    }

    nonisolated func sessionControlsDidBecomeInactive(_ session: AVCaptureSession) {
        Task { @MainActor [weak self] in
            self?.isSystemCameraControlFullscreen = false
        }
    }
}