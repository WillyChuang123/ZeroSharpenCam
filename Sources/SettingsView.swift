import SwiftUI

struct SettingsView: View {
    @ObservedObject var settings: AppSettingsStore
    @ObservedObject var cam: CameraEngine
    @Environment(\.dismiss) private var dismiss

    @State private var showTutorialSheet = false
    @Environment(\.colorScheme) private var colorScheme
    /// 設定頁外觀：dark（預設，維持原本風格）/ light / system
    @State private var showLUTManagerSheet = false
    /// 全 App 共用的外觀：dark（預設）/ light / system
    @AppStorage(ZSCAppearance.storageKey) private var appearanceRaw: String = "dark"

    private var preferredScheme: ColorScheme? { ZSCAppearance.scheme(for: appearanceRaw) }
    /// 這個 view 自己套用 preferredColorScheme，所以強調色要用「實際生效」的外觀
    private var effScheme: ColorScheme { ZSCAppearance.scheme(for: appearanceRaw) ?? colorScheme }


    var body: some View {
        NavigationStack {
            Form {
                // 1. 快速語言切換 (繁體中文 / English)
                Section {
                    Picker(settings.tr("介面語言", "Language"), selection: Binding(
                        get: { settings.language },
                        set: { newLang in
                            settings.language = newLang
                            cam.reloadLUTCatalog(lang: newLang)
                        }
                    )) {
                        ForEach(AppLanguage.allCases) { lang in
                            Text(lang.displayName).tag(lang)
                        }
                    }
                    .pickerStyle(.segmented)

                    Picker(settings.tr("App 外觀", "Appearance"), selection: $appearanceRaw) {
                        Text(settings.tr("深色", "Dark")).tag("dark")
                        Text(settings.tr("淺色", "Light")).tag("light")
                        Text(settings.tr("跟隨系統", "System")).tag("system")
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text(settings.tr("語言 / Language", "Language / 語言"))
                } footer: {
                    Text(settings.tr(
                        "外觀會套用在相機、相片集與設定頁。預設為深色；「跟隨系統」會依 iPhone 的外觀自動切換。",
                        "Applies to the camera, Gallery and Settings. Dark by default; System follows your iPhone's appearance."
                    ))
                }

                // 2. 基本相片設定
                Section {
                    ViewfinderModePicker(settings: settings, cam: cam)

                    Toggle(settings.tr("同畫面焦段裁切框線 (旁軸模式)", "In-Frame Focal Crop Lines"), isOn: Binding(
                        get: { settings.showFocalFramelineInPlace },
                        set: { enabled in
                            settings.showFocalFramelineInPlace = enabled
                            cam.renderer.setFramelineMode(enabled)
                        }
                    ))

                    Toggle(settings.tr("顯示即時亮度直方圖", "Show Live Histogram"), isOn: Binding(
                        get: { settings.showLiveHistogram },
                        set: { enabled in
                            settings.showLiveHistogram = enabled
                            cam.activeHistogramEnabled = enabled
                        }
                    ))

                    Toggle(settings.tr("顯示電子水平儀", "Show Horizon Level"), isOn: $settings.showHorizonLevel)

                    Toggle(settings.tr("九宮格構圖線", "Composition Grid"), isOn: $settings.showGridLines)

                    Picker(settings.tr("預設儲存格式", "Default Format"), selection: Binding(
                        get: { cam.saveFormat },
                        set: { cam.setSaveFormat($0, lang: settings.language, showHint: true) }
                    )) {
                        ForEach(PhotoSaveFormat.allCases) { fmt in
                            Text(fmt.rawValue).tag(fmt)
                        }
                    }

                    Picker(settings.tr("JPEG 輸出品質", "JPEG Quality"), selection: Binding(
                        get: { settings.jpegQuality },
                        set: { newQ in
                            settings.jpegQuality = newQ
                            cam.activeJpegQuality = newQ.compressionValue
                        }
                    )) {
                        ForEach(JpegQualityOption.allCases) { q in
                            Text(q.title(lang: settings.language)).tag(q)
                        }
                    }

                    Toggle(settings.tr("保留上次拍攝設定 (焦距/濾鏡/格式)", "Preserve Last Camera Settings"), isOn: Binding(
                        get: { settings.preserveLastCameraSettings },
                        set: { enabled in
                            settings.preserveLastCameraSettings = enabled
                            cam.activePreserveLastSettings = enabled
                            if enabled {
                                cam.persistCurrentCameraStateIfEnabled()
                            }
                        }
                    ))

                    Toggle(settings.tr("畫面顯示即時位置", "Show Live Location"), isOn: $settings.showLiveLocation)

                    Toggle(settings.tr("相片與影片寫入 GPS 座標", "Embed GPS Location"), isOn: $settings.embedLocationEXIF)

                    Toggle(settings.tr("觸覺震動回饋", "Haptic Feedback"), isOn: $settings.hapticsEnabled)

                    Button {
                        showLUTManagerSheet = true
                    } label: {
                        HStack {
                            Text(settings.tr("濾鏡清單管理（隱藏不常用）", "Manage Filter List (Hide Unused)"))
                                .foregroundColor(.primary)
                            Spacer()
                            if !cam.hiddenLUTIDs.isEmpty {
                                Text(settings.tr("已隱藏 \(cam.hiddenLUTIDs.count)", "\(cam.hiddenLUTIDs.count) hidden"))
                                    .font(.system(size: 12))
                                    .foregroundColor(.secondary)
                            }
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(.secondary)
                        }
                    }
                } header: {
                    Text(settings.tr("基本相片設定", "Photo Settings"))
                } footer: {
                    Text(settings.tr(
                        "RAW 固定為 12MP 原始解析度，不加任何銳化。「保留上次拍攝設定」只會把焦距、濾鏡、比例與格式記在這支手機上。",
                        "RAW is fixed at 12MP with no sharpening. \"Preserve Last Camera Settings\" only remembers your focal length, filter, ratio and format on this phone."
                    ))
                }

                // 3. 基本影片設定
                Section {
                    Picker(settings.tr("影片解析度", "Resolution"), selection: Binding(
                        get: { settings.videoResolution },
                        set: {
                            settings.videoResolution = $0
                            cam.activeVideoResolution = $0
                            if cam.captureMode == .video { cam.reconfigureSessionForActiveMode() }
                        }
                    )) {
                        ForEach(VideoResolutionOption.allCases) { res in
                            Text(res.rawValue).tag(res)
                        }
                    }

                    Picker(settings.tr("幀率 (FPS)", "Frame Rate"), selection: Binding(
                        get: { settings.videoFPS },
                        set: {
                            settings.videoFPS = $0
                            cam.activeVideoFPS = $0
                            if cam.captureMode == .video { cam.reconfigureSessionForActiveMode() }
                        }
                    )) {
                        ForEach(VideoFPSOption.allCases) { fps in
                            Text(fps.label).tag(fps)
                        }
                    }

                    Picker(settings.tr("影片編碼", "Video Codec"), selection: Binding(
                        get: { settings.videoCodec },
                        set: {
                            settings.videoCodec = $0
                            cam.activeVideoCodec = $0
                        }
                    )) {
                        ForEach(VideoCodecOption.allCases) { codec in
                            Text(codec.title(lang: settings.language)).tag(codec)
                        }
                    }

                    Toggle(settings.tr("標準光學防手震", "Video Stabilization"), isOn: Binding(
                        get: { settings.videoStabilization },
                        set: {
                            settings.videoStabilization = $0
                            cam.activeVideoStabilization = $0
                            if cam.captureMode == .video { cam.reconfigureSessionForActiveMode() }
                        }
                    ))

                    Toggle(settings.tr("錄影同步麥克風收音", "Record Audio"), isOn: Binding(
                        get: { settings.recordAudio },
                        set: {
                            settings.recordAudio = $0
                            cam.activeRecordAudio = $0
                            if cam.captureMode == .video { cam.reconfigureSessionForActiveMode() }
                        }
                    ))
                } header: {
                    Text(settings.tr("基本影片設定", "Video Settings"))
                }

                // 4. 系統授權與本機資安說明
                Section {
                    PermissionRow(
                        icon: "camera",
                        title: settings.tr("相機權限", "Camera"),
                        subtitle: settings.tr("拍攝 RAW、錄影與即時預覽", "Pure RAW photo, video & live preview"),
                        state: settings.cameraPermission,
                        lang: settings.language
                    ) {
                        settings.handleCameraPermissionTap {
                            cam.checkPermissionsAndSetup()
                        }
                    }

                    PermissionRow(
                        icon: "photo.on.rectangle",
                        title: settings.tr("相簿讀寫權限", "Photo Library"),
                        subtitle: settings.tr("於相片集加入既有照片編輯與提取風格", "Add album photos to Gallery & extract styles"),
                        state: settings.photoPermission,
                        lang: settings.language
                    ) {
                        settings.handlePhotoPermissionTap()
                    }

                    PermissionRow(
                        icon: "location",
                        title: settings.tr("位置權限", "Location"),
                        subtitle: settings.tr("即時位置顯示與寫入相片/影片 GPS", "Live location badge & media GPS"),
                        state: settings.locationPermission,
                        lang: settings.language
                    ) {
                        settings.handleLocationPermissionTap()
                    }

                    PermissionRow(
                        icon: "mic",
                        title: settings.tr("麥克風權限", "Microphone"),
                        subtitle: settings.tr("錄製影片時同步收音", "Audio recording for video mode"),
                        state: settings.microphonePermission,
                        lang: settings.language
                    ) {
                        settings.handleMicrophonePermissionTap()
                    }
                } header: {
                    Text(settings.tr("系統授權與隱私保護", "Permissions & Privacy"))
                } footer: {
                    Text(settings.tr(
                        "全程在手機上運算，App 不會連網，也不會上傳你的相片、聲音或位置。",
                        "Everything runs on your phone. The app never goes online or uploads your photos, audio or location."
                    ))
                }

                // 5. 底部保留：操作手勢說明與 iPhone 捷徑設置指南
                Section {
                    Button {
                        showTutorialSheet = true
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "book")
                                .symbolRenderingMode(.monochrome)
                                .font(.system(size: 15, weight: .medium))
                                .foregroundColor(Color.zscAccent(effScheme))
                                .frame(width: 26)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(settings.tr("操作手勢教學與 iPhone 捷徑設置", "Gesture Guide & Quick-Launch Shortcuts"))
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundColor(.primary)
                                Text(settings.tr("手勢操作、動作按鈕與快速開啟相機", "Gestures, Action Button & quick camera launch"))
                                    .font(.system(size: 11))
                                    .foregroundColor(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(.secondary)
                        }
                        .padding(.vertical, 2)
                    }
                } header: {
                    Text(settings.tr("使用說明與捷徑", "Guide & Shortcuts"))
                }

                if cam.isSimulatorMode {
                    Section {
                        Toggle(
                            settings.tr("模擬可變光圈鏡頭 (f/1.4–f/4.0)", "Simulate Variable Aperture"),
                            isOn: $cam.isVariableApertureSupported
                        )
                    } header: {
                        Text(settings.tr("模擬器測試項目", "Simulator Debug"))
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(ZSCPalette.background(effScheme).ignoresSafeArea())
            .navigationTitle(settings.tr("相機設定", "Settings"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(settings.tr("完成", "Done")) {
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .foregroundColor(Color.zscAccent(effScheme))
                }
            }
            .onAppear {
                settings.refreshAllPermissions()
            }
            .sheet(isPresented: $showTutorialSheet) {
                TutorialGuideView(settings: settings)
            }
            .sheet(isPresented: $showLUTManagerSheet) {
                LUTListManagerView(cam: cam, settings: settings)
            }
        }
        .onValueChange(of: appearanceRaw) { raw in
            // 立即套用到所有視窗，設定頁本身也會同步更新
            ZSCAppearance.applyWindowStyle(raw)
        }
    }
}

private struct PermissionRow: View {
    @Environment(\.colorScheme) private var colorScheme
    let icon: String
    let title: String
    let subtitle: String
    let state: PermissionState
    let lang: AppLanguage
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .symbolRenderingMode(.monochrome)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(Color.zscAccent(colorScheme))
                    .frame(width: 26)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(.primary)
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }

                Spacer()

                HStack(spacing: 5) {
                    Circle()
                        .fill(state.badgeColor)
                        .frame(width: 7, height: 7)
                    Text(state.label(lang: lang))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(state.badgeColor)
                }
            }
            .padding(.vertical, 2)
        }
    }
}

/// 獨立成子視圖：只觀察 settings，不觀察 cam。
/// cam 會持續發布即時畫面/直方圖等狀態，若整個 Form 跟著重繪，
/// 開啟中的 Picker 會被反覆重建而造成灰白閃爍。
private struct ViewfinderModePicker: View {
    @ObservedObject var settings: AppSettingsStore
    let cam: CameraEngine   // 刻意不用 @ObservedObject

    var body: some View {
        Picker(settings.tr("觀景窗顯示方式", "Viewfinder Display"), selection: $settings.displayMode) {
            ForEach(ViewfinderDisplayMode.allCases) { mode in
                Text(mode.title(lang: settings.language)).tag(mode)
            }
        }
        .pickerStyle(.menu)
        .onValueChange(of: settings.displayMode) { newMode in
            cam.renderer.setDisplayMode(newMode)
        }
    }
}