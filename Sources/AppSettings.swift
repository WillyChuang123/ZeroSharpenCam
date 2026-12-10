import SwiftUI
import AVFoundation
import Photos
import CoreLocation
import UIKit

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

@MainActor
final class AppSettingsStore: NSObject, ObservableObject {
    @Published var languageRaw: String = AppSettingsStore.loadString("appLanguage", AppLanguage.zhHant.rawValue) {
        didSet {
            UserDefaults.standard.set(languageRaw, forKey: "appLanguage")
        }
    }

    @Published var displayModeRaw: String = AppSettingsStore.loadString("viewfinderDisplayMode", ViewfinderDisplayMode.cropFit.rawValue) {
        didSet {
            UserDefaults.standard.set(displayModeRaw, forKey: "viewfinderDisplayMode")
        }
    }

    @Published var jpegQualityRaw: String = AppSettingsStore.loadString("jpegQuality", JpegQualityOption.high.rawValue) {
        didSet {
            UserDefaults.standard.set(jpegQualityRaw, forKey: "jpegQuality")
        }
    }

    @Published var showLiveLocation: Bool = AppSettingsStore.loadBool("showLiveLocation", false) {
        didSet {
            UserDefaults.standard.set(showLiveLocation, forKey: "showLiveLocation")
            syncLocationTracking()
        }
    }

    @Published var embedLocationEXIF: Bool = AppSettingsStore.loadBool("embedLocationEXIF", true) {
        didSet {
            UserDefaults.standard.set(embedLocationEXIF, forKey: "embedLocationEXIF")
            syncLocationTracking()
        }
    }

    @Published var showGridLines: Bool = AppSettingsStore.loadBool("showGridLines", true) {
        didSet {
            UserDefaults.standard.set(showGridLines, forKey: "showGridLines")
        }
    }

    @Published var showLiveHistogram: Bool = AppSettingsStore.loadBool("showLiveHistogram", true) {
        didSet {
            UserDefaults.standard.set(showLiveHistogram, forKey: "showLiveHistogram")
        }
    }

    @Published var showHorizonLevel: Bool = AppSettingsStore.loadBool("showHorizonLevel", true) {
        didSet {
            UserDefaults.standard.set(showHorizonLevel, forKey: "showHorizonLevel")
        }
    }

    @Published var showFocalFramelineInPlace: Bool = AppSettingsStore.loadBool("showFocalFramelineInPlace", false) {
        didSet {
            UserDefaults.standard.set(showFocalFramelineInPlace, forKey: "showFocalFramelineInPlace")
        }
    }

    @Published var hapticsEnabled: Bool = AppSettingsStore.loadBool("hapticsEnabled", true) {
        didSet {
            UserDefaults.standard.set(hapticsEnabled, forKey: "hapticsEnabled")
        }
    }

    @Published var mirrorFrontPhoto: Bool = AppSettingsStore.loadBool("mirrorFrontPhoto", true) {
        didSet {
            UserDefaults.standard.set(mirrorFrontPhoto, forKey: "mirrorFrontPhoto")
        }
    }

    @Published var preserveLastCameraSettings: Bool = AppSettingsStore.loadBool("preserveLastCameraSettings", true) {
        didSet {
            UserDefaults.standard.set(preserveLastCameraSettings, forKey: "preserveLastCameraSettings")
        }
    }

    @Published var videoResolutionRaw: String = AppSettingsStore.loadString("videoResolution", VideoResolutionOption.uhd4K.rawValue) {
        didSet {
            UserDefaults.standard.set(videoResolutionRaw, forKey: "videoResolution")
        }
    }

    @Published var videoFPSRaw: Int = AppSettingsStore.loadInt("videoFPS", VideoFPSOption.fps30.rawValue) {
        didSet {
            UserDefaults.standard.set(videoFPSRaw, forKey: "videoFPS")
        }
    }

    @Published var videoCodecRaw: String = AppSettingsStore.loadString("videoCodec", VideoCodecOption.hevc.rawValue) {
        didSet {
            UserDefaults.standard.set(videoCodecRaw, forKey: "videoCodec")
        }
    }

    @Published var videoStabilization: Bool = AppSettingsStore.loadBool("videoStabilization", false) {
        didSet {
            UserDefaults.standard.set(videoStabilization, forKey: "videoStabilization")
        }
    }

    @Published var recordAudio: Bool = AppSettingsStore.loadBool("recordAudio", true) {
        didSet {
            UserDefaults.standard.set(recordAudio, forKey: "recordAudio")
        }
    }

    private static func loadBool(_ key: String, _ fallback: Bool) -> Bool {
        UserDefaults.standard.object(forKey: key) == nil ? fallback : UserDefaults.standard.bool(forKey: key)
    }

    private static func loadString(_ key: String, _ fallback: String) -> String {
        UserDefaults.standard.string(forKey: key) ?? fallback
    }

    private static func loadInt(_ key: String, _ fallback: Int) -> Int {
        UserDefaults.standard.object(forKey: key) == nil ? fallback : UserDefaults.standard.integer(forKey: key)
    }

    @Published var cameraPermission: PermissionState = .notDetermined
    @Published var photoPermission: PermissionState = .notDetermined
    @Published var locationPermission: PermissionState = .notDetermined
    @Published var microphonePermission: PermissionState = .notDetermined

    @Published var latestLocation: CLLocation? = nil
    @Published var liveLocationText: String = ""

    private let locationManager = CLLocationManager()
    private let geocoder = CLGeocoder()
    private var lastGeocodeTime: Date = .distantPast
    private var foregroundObserverTask: Task<Void, Never>?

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

        foregroundObserverTask = Task { @MainActor [weak self] in
            for await _ in NotificationCenter.default.notifications(named: UIApplication.willEnterForegroundNotification) {
                guard let self else { break }
                self.refreshAllPermissions()
                self.syncLocationTracking()
            }
        }
    }

    func tr(_ zh: String, _ en: String) -> String {
        language == .zhHant ? zh : en
    }

    func refreshAllPermissions() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .notDetermined: cameraPermission = .notDetermined
        case .authorized: cameraPermission = .authorized
        case .denied, .restricted: cameraPermission = .denied
        @unknown default: cameraPermission = .denied
        }

        switch PHPhotoLibrary.authorizationStatus(for: .readWrite) {
        case .notDetermined: photoPermission = .notDetermined
        case .authorized: photoPermission = .authorized
        case .limited: photoPermission = .limited
        case .denied, .restricted: photoPermission = .denied
        @unknown default: photoPermission = .denied
        }

        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .notDetermined: microphonePermission = .notDetermined
        case .authorized: microphonePermission = .authorized
        case .denied, .restricted: microphonePermission = .denied
        @unknown default: microphonePermission = .denied
        }

        switch locationManager.authorizationStatus {
        case .notDetermined: locationPermission = .notDetermined
        case .authorizedAlways, .authorizedWhenInUse: locationPermission = .authorized
        case .denied, .restricted: locationPermission = .denied
        @unknown default: locationPermission = .denied
        }
    }

    func handleCameraPermissionTap(onGranted: (() -> Void)? = nil) {
        if cameraPermission == .notDetermined {
            Task { @MainActor in
                let granted = await AVCaptureDevice.requestAccess(for: .video)
                self.refreshAllPermissions()
                if granted { onGranted?() }
            }
        } else {
            openSystemAppSettings()
        }
    }

    func handlePhotoPermissionTap() {
        if photoPermission == .notDetermined {
            Task { @MainActor in
                _ = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
                self.refreshAllPermissions()
            }
        } else {
            openSystemAppSettings()
        }
    }

    func handleMicrophonePermissionTap() {
        if microphonePermission == .notDetermined {
            Task { @MainActor in
                _ = await AVCaptureDevice.requestAccess(for: .audio)
                self.refreshAllPermissions()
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

    private func handleUpdatedLocation(_ loc: CLLocation) {
        latestLocation = loc
        let lat = loc.coordinate.latitude
        let lon = loc.coordinate.longitude
        let coordStr = String(
            format: "%.2f°%@, %.2f°%@",
            abs(lat), lat >= 0 ? "N" : "S",
            abs(lon), lon >= 0 ? "E" : "W"
        )
        if liveLocationText.isEmpty {
            liveLocationText = coordStr
        }

        if Date().timeIntervalSince(lastGeocodeTime) > 25 {
            lastGeocodeTime = Date()
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let placemarks = try? await self.geocoder.reverseGeocodeLocation(loc),
                   let place = placemarks.first {
                    let area = place.locality ?? place.subAdministrativeArea ?? place.administrativeArea
                    if let area, !area.isEmpty {
                        self.liveLocationText = "\(area) · \(coordStr)"
                    } else {
                        self.liveLocationText = coordStr
                    }
                }
            }
        }
    }
}

extension AppSettingsStore: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor [weak self] in
            self?.refreshAllPermissions()
            self?.syncLocationTracking()
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last else { return }
        Task { @MainActor [weak self] in
            self?.handleUpdatedLocation(loc)
        }
    }
}
