import SwiftUI

struct SettingsView: View {
    @ObservedObject var settings: AppSettingsStore
    @ObservedObject var cam: CameraEngine
    @Environment(\.dismiss) private var dismiss

    @State private var showTutorialSheet = false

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
                } header: {
                    Text(settings.tr("語言 / Language", "Language / 語言"))
                }

                // 2. 基本相片設定
                Section {
                    Picker(settings.tr("觀景窗顯示方式", "Viewfinder Display"), selection: Binding(
                        get: { settings.displayMode },
                        set: { newMode in
                            settings.displayMode = newMode
                            cam.renderer.setDisplayMode(newMode)
                        }
                    )) {
                        ForEach(ViewfinderDisplayMode.allCases) { mode in
                            Text(mode.title(lang: settings.language)).tag(mode)
                        }
                    }
                    .id("display_\(settings.languageRaw)")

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
                    .id("jpegq_\(settings.languageRaw)")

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

                    Toggle(settings.tr("九宮格構圖線", "Composition Grid"), isOn: $settings.showGridLines)

                    Toggle(settings.tr("觸覺震動回饋", "Haptic Feedback"), isOn: $settings.hapticsEnabled)
                } header: {
                    Text(settings.tr("基本相片設定", "Photo Settings"))
                } footer: {
                    Text(settings.tr(
                        "純 Bayer RAW 固定為 12MP 原生感光解析度（0.0 銳化 / 0.0 局部色調映射）。「保留上次拍攝設定」會將您上次使用的等效焦距、濾鏡、比例與格式 100% 儲存於手機本機沙盒，絕不外傳。",
                        "Pure Bayer RAW captures 12MP native data (0.0 sharpening / 0.0 local tone mapping). 'Preserve Last Camera Settings' stores your focal length, LUT, ratio, and format 100% locally on device."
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
                    .id("vcodec_\(settings.languageRaw)")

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
                        subtitle: settings.tr("拍攝 Bayer RAW、錄影與即時預覽", "Pure RAW photo, video & live preview"),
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
                        "100% 離線本機運算：本 App 無任何網路連線程式碼，所有相片、音訊、GPS 與自訂風格檔皆受 iOS 沙盒加密保護，絕不上傳雲端。",
                        "100% On-Device Processing: Zero network requests. All photos, audio, GPS, and style LUTs stay encrypted inside your iOS sandbox."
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
                                .foregroundColor(.yellow)
                                .frame(width: 26)

                            VStack(alignment: .leading, spacing: 2) {
                                Text(settings.tr("操作手勢教學與 iPhone 捷徑設置", "Gesture Guide & Quick-Launch Shortcuts"))
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundColor(.white)
                                Text(settings.tr("RAW 驗證、無限濾鏡捲軸、動作按鈕與鎖定畫面教學", "RAW check, infinite LUT dial, Action Button & Lock Screen"))
                                    .font(.system(size: 11))
                                    .foregroundColor(.gray)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(.gray)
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
            .navigationTitle(settings.tr("相機設定", "Settings"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(settings.tr("完成", "Done")) {
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .foregroundColor(.yellow)
                }
            }
            .onAppear {
                settings.refreshAllPermissions()
            }
            .sheet(isPresented: $showTutorialSheet) {
                TutorialGuideView(settings: settings)
            }
        }
        .preferredColorScheme(.dark)
    }
}

private struct PermissionRow: View {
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
                    .foregroundColor(.yellow)
                    .frame(width: 26)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(.white)
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundColor(.gray)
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
