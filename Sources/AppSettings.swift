import SwiftUI
import AVFoundation
import Photos
import CoreLocation
import UIKit

// MARK: - 即時語言切換 (繁體中文 / English)
enum AppLanguage: String, CaseIterable, Identifiable, Sendable {
    case zhHant = "zh-Hant"
    case english = "en"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .zhHant: return "繁體中文"
        case .english: return "English"
        }
    }
}

// MARK: - 觀景窗螢幕顯示方式 (自動全螢幕 vs 裁切顯示)
enum ViewfinderDisplayMode: String, CaseIterable, Identifiable, Sendable {
    case cropFit = "crop"
    case fullScreenFill = "fill"

    var id: String { rawValue }

    func title(lang: AppLanguage) -> String {
        switch self {
        case .cropFit:
            return lang == .zhHant ? "裁切顯示 (實際比例)" : "Crop Frame (Exact Ratio)"
        case .fullScreenFill:
            return lang == .zhHant ? "自動全螢幕 (滿版填滿)" : "Auto Fullscreen (Fill)"
        }
    }
}

// MARK: - JPEG 壓縮品質設定
enum JpegQualityOption: String, CaseIterable, Identifiable, Sendable {
    case standard = "0.85"
    case high = "0.96"
    case maximum = "1.00"

    var id: String { rawValue }

    var compressionValue: CGFloat {
        switch self {
        case .standard: return 0.85
        case .high: return 0.96
        case .maximum: return 1.0
        }
    }

    func title(lang: AppLanguage) -> String {
        switch self {
        case .standard: return lang == .zhHant ? "標準 (85%)" : "Standard (85%)"
        case .high: return lang == .zhHant ? "高品質 (96%)" : "High (96%)"
        case .maximum: return lang == .zhHant ? "無損級 (100%)" : "Max (100%)"
        }
    }
}

// MARK: - 基本影片設定列舉 (供設定頁管理，並銜接錄影引擎)
enum VideoResolutionOption: String, CaseIterable, Identifiable, Sendable {
    case uhd4K = "4K"
    case fhd1080p = "1080p"

    var id: String { rawValue }
}

enum VideoFPSOption: Int, CaseIterable, Identifiable, Sendable {
    case fps24 = 24
    case fps30 = 30
    case fps60 = 60

    var id: Int { rawValue }
    var label: String { "\(rawValue) fps" }
}

enum VideoCodecOption: String, CaseIterable, Identifiable, Sendable {
    case hevc = "HEVC"
    case h264 = "H.264"

    var id: String { rawValue }

    func title(lang: AppLanguage) -> String {
        switch self {
        case .hevc: return lang == .zhHant ? "HEVC (高效率廣色域)" : "HEVC (Wide Gamut)"
        case .h264: return lang == .zhHant ? "H.264 (高相容性)" : "H.264 (Compatible)"
        }
    }
}

// MARK: - 權限狀態模型
enum PermissionState: Sendable {
    case notDetermined
    case authorized
    case limited
    case denied

    func label(lang: AppLanguage) -> String {
        switch self {
        case .notDetermined: return lang == .zhHant ? "點擊授權" : "Allow"
        case .authorized: return lang == .zhHant ? "已授權" : "Authorized"
        case .limited: return lang == .zhHant ? "部分授權" : "Limited"
        case .denied: return lang == .zhHant ? "未開啟 (前往設定)" : "Denied (Settings)"
        }
    }

    var badgeColor: Color {
        switch self {
        case .authorized: return .green
        case .limited: return .yellow
        case .notDetermined: return .orange
        case .denied: return .red
        }
    }
}

// MARK: - 全域設定、即時定位與四項系統授權管理中心
@MainActor
final class AppSettingsStore: NSObject, ObservableObject {
    @AppStorage("appLanguage") var languageRaw: String = AppLanguage.zhHant.rawValue {
        didSet { objectWillChange.send() }
    }

    // 基本相片設定
    @AppStorage("viewfinderDisplayMode") var displayModeRaw: String = ViewfinderDisplayMode.cropFit.rawValue {
        didSet { objectWillChange.send() }
    }
    @AppStorage("jpegQuality") var jpegQualityRaw: String = JpegQualityOption.high.rawValue {
        didSet { objectWillChange.send() }
    }
    @AppStorage("showLiveLocation") var showLiveLocation: Bool = false {
        didSet {
            objectWillChange.send()
            syncLocationTracking()
        }
    }
    @AppStorage("embedLocationEXIF") var embedLocationEXIF: Bool = true {
        didSet {
            objectWillChange.send()
            syncLocationTracking()
        }
    }
    @AppStorage("showGridLines") var showGridLines: Bool = true {
        didSet { objectWillChange.send() }
    }
    @AppStorage("hapticsEnabled") var hapticsEnabled: Bool = true {
        didSet { objectWillChange.send() }
    }
    @AppStorage("mirrorFrontPhoto") var mirrorFrontPhoto: Bool = true {
        didSet { objectWillChange.send() }
    }

    // 基本影片設定
    @AppStorage("videoResolution") var videoResolutionRaw: String = VideoResolutionOption.uhd4K.rawValue {
        didSet { objectWillChange.send() }
    }
    @AppStorage("videoFPS") var videoFPSRaw: Int = VideoFPSOption.fps30.rawValue {
        didSet { objectWillChange.send() }
    }
    @AppStorage("videoCodec") var videoCodecRaw: String = VideoCodecOption.hevc.rawValue {
        didSet { objectWillChange.send() }
    }
    @AppStorage("videoStabilization") var videoStabilization: Bool = false {
        didSet { objectWillChange.send() }
    }
    @AppStorage("recordAudio") var recordAudio: Bool = true {
        didSet { objectWillChange.send() }
    }

    // 系統四項授權即時狀態
    @Published var cameraPermission: PermissionState = .notDetermined
    @Published var photoPermission: PermissionState = .notDetermined
    @Published var locationPermission: PermissionState = .notDetermined
    @Published var microphonePermission: PermissionState = .notDetermined

    // 即時位置資訊
    @Published var latestLocation: CLLocation? = nil
    @Published var liveLocationText: String = ""

    private let locationManager = CLLocationManager()
    private let geocoder = CLGeocoder()
    private var lastGeocodeTime: Date = .distantPast

    var language: AppLanguage {
        get { AppLanguage(rawValue: languageRaw) ?? .zhHant }
        set { languageRaw = newValue.rawValue }
    }

    var displayMode: ViewfinderDisplayMode {
        get { ViewfinderDisplayMode(rawValue: displayModeRaw) ?? .cropFit }
        set { displayModeRaw = newValue.rawValue }
    }

    var jpegQuality: JpegQualityOption {
        get { JpegQualityOption(rawValue: jpegQualityRaw) ?? .high }
        set { jpegQualityRaw = newValue.rawValue }
    }

    var videoResolution: VideoResolutionOption {
        get { VideoResolutionOption(rawValue: videoResolutionRaw) ?? .uhd4K }
        set { videoResolutionRaw = newValue.rawValue }
    }

    var videoFPS: VideoFPSOption {
        get { VideoFPSOption(rawValue: videoFPSRaw) ?? .fps30 }
        set { videoFPSRaw = newValue.rawValue }
    }

    var videoCodec: VideoCodecOption {
        get { VideoCodecOption(rawValue: videoCodecRaw) ?? .hevc }
        set { videoCodecRaw = newValue.rawValue }
    }

    override init() {
        super.init()
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        refreshAllPermissions()
        syncLocationTracking()

        NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.refreshAllPermissions()
                self?.syncLocationTracking()
            }
        }
    }

    /// 雙語快速翻譯輔助函式
    func tr(_ zh: String, _ en: String) -> String {
        language == .zhHant ? zh : en
    }

    // MARK: - 權限狀態檢查與請求
    func refreshAllPermissions() {
        // 1. 相機
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .notDetermined: cameraPermission = .notDetermined
        case .authorized: cameraPermission = .authorized
        case .denied, .restricted: cameraPermission = .denied
        @unknown default: cameraPermission = .denied
        }

        // 2. 相簿 (完整讀寫權限，供存檔、仿色讀取與後續內建編輯器使用)
        switch PHPhotoLibrary.authorizationStatus(for: .readWrite) {
        case .notDetermined: photoPermission = .notDetermined
        case .authorized: photoPermission = .authorized
        case .limited: photoPermission = .limited
        case .denied, .restricted: photoPermission = .denied
        @unknown default: photoPermission = .denied
        }

        // 3. 麥克風 (錄影收音)
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .notDetermined: microphonePermission = .notDetermined
        case .authorized: microphonePermission = .authorized
        case .denied, .restricted: microphonePermission = .denied
        @unknown default: microphonePermission = .denied
        }

        // 4. 位置
        switch locationManager.authorizationStatus {
        case .notDetermined: locationPermission = .notDetermined
        case .authorizedAlways, .authorizedWhenInUse: locationPermission = .authorized
        case .denied, .restricted: locationPermission = .denied
        @unknown default: locationPermission = .denied
        }
    }

    func handleCameraPermissionTap(onGranted: (() -> Void)? = nil) {
        if cameraPermission == .notDetermined {
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                Task { @MainActor in
                    self?.refreshAllPermissions()
                    if granted { onGranted?() }
                }
            }
        } else {
            openSystemAppSettings()
        }
    }

    func handlePhotoPermissionTap() {
        if photoPermission == .notDetermined {
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { [weak self] _ in
                Task { @MainActor in
                    self?.refreshAllPermissions()
                }
            }
        } else {
            openSystemAppSettings()
        }
    }

    func handleMicrophonePermissionTap() {
        if microphonePermission == .notDetermined {
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] _ in
                Task { @MainActor in
                    self?.refreshAllPermissions()
                }
            }
        } else {
            openSystemAppSettings()
        }
    }

    func handleLocationPermissionTap() {
        if locationPermission == .notDetermined {
            locationManager.requestWhenInUseAuthorization()
        } else {
            openSystemAppSettings()
        }
    }

    func openSystemAppSettings() {
        guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
        UIApplication.shared.open(url)
    }

    // MARK: - 即時位置追蹤管理
    func syncLocationTracking() {
        let needsLocation = showLiveLocation || embedLocationEXIF
        guard needsLocation else {
            locationManager.stopUpdatingLocation()
            liveLocationText = ""
            return
        }

        let status = locationManager.authorizationStatus
        if status == .authorizedWhenInUse || status == .authorizedAlways {
            locationManager.startUpdatingLocation()
        } else if showLiveLocation && status == .notDetermined {
            locationManager.requestWhenInUseAuthorization()
        }
    }
}

extension AppSettingsStore: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in
            self.refreshAllPermissions()
            self.syncLocationTracking()
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last else { return }
        Task { @MainActor in
            self.latestLocation = loc
            let lat = loc.coordinate.latitude
            let lon = loc.coordinate.longitude
            let coordStr = String(
                format: "%.2f°%@, %.2f°%@",
                abs(lat), lat >= 0 ? "N" : "S",
                abs(lon), lon >= 0 ? "E" : "W"
            )
            if self.liveLocationText.isEmpty {
                self.liveLocationText = coordStr
            }

            // 每 25 秒最多反向地理編碼一次行政區名稱，省電且避免超過系統頻率限制
            if Date().timeIntervalSince(self.lastGeocodeTime) > 25 {
                self.lastGeocodeTime = Date()
                self.geocoder.reverseGeocodeLocation(loc) { [weak self] placemarks, _ in
                    guard let place = placemarks?.first else { return }
                    let area = place.locality ?? place.subAdministrativeArea ?? place.administrativeArea
                    Task { @MainActor in
                        if let area, !area.isEmpty {
                            self?.liveLocationText = "\(area) · \(coordStr)"
                        } else {
                            self?.liveLocationText = coordStr
                        }
                    }
                }
            }
        }
    }
}
