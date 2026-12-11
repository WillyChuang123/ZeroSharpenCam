import SwiftUI
import PhotosUI
import UniformTypeIdentifiers
import UIKit

struct ContentView: View {
    @StateObject private var cam = CameraEngine()
    @StateObject private var settings = AppSettingsStore()

    // 對焦框、小太陽與雙指無段變焦狀態
    @State private var focusPoint: CGPoint?
    @State private var showFocusBox = false
    @State private var evDragStart: Float? = nil
    @State private var isDraggingViewfinderEV = false
    @State private var pinchBaseFocalMM: CGFloat? = nil
    @State private var isAdjustingFocalZoom = false
    @State private var lastHapticFocalPreset: Int? = nil

    // 懸浮毛玻璃介面狀態
    @State private var isControlsHidden = false
    @State private var showFilterMenu = false
    @State private var showSettingsSheet = false
    @State private var showGallerySheet = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    @State private var showLUTManagerSheet = false
    /// 全 App 共用外觀（dark 預設 / light / system）
    @AppStorage(ZSCAppearance.storageKey) private var appearanceRaw: String = "dark"

    /// 這個 view 自己套用 preferredColorScheme，所以要用「實際生效」的外觀而不是環境值
    private var effScheme: ColorScheme { ZSCAppearance.scheme(for: appearanceRaw) ?? colorScheme }
    private var accent: Color { Color.zscAccent(effScheme) }

    // 長按上下／左右滑動微調狀態
    @State private var scrubbingManualParam: ManualParameter? = nil
    @State private var manualDragAnchor: Double? = nil
    @State private var isScrubbingLUTIntensity = false
    @State private var lutDragAnchor: Float? = nil

    /// 控制列頁面：0＝快捷功能列（焦段/EV/比例/格式…）、1＝光學參數列（光圈/快門/ISO/白平衡/對焦）。
    /// 一次只顯示一排，騰出空間給取景區；記住上次的選擇。
    @AppStorage("zsc_control_bar_page") private var controlBarPage: Int = 0
    /// 長按切換鈕：只隱藏「快捷功能列＋光學參數列」，其餘按鈕（模式切換、快門列等）維持顯示
    @State private var barsHidden = false

    // LUT 圓鈕長按後的方向鎖定：上下＝強度、左右＝快速切換濾鏡
    @State private var lutSwipeAxisHorizontal: Bool? = nil
    @State private var lutSwipeStartIdx: Int? = nil
    @State private var lutSwipeConsumed: Int = 0
    @State private var lutSwipeLockY: CGFloat = 0
    @State private var isLongPressScrubbingFocal = false
    @State private var focalScrubAnchorIndex: Int = 0
    @State private var isScrubbingEVButton = false
    @State private var evButtonDragAnchor: Float? = nil

    // 無限循環漸層 LUT 捲軸狀態（以手勢起點索引錨點精準計算格數，徹底杜絕 120Hz 連續跳格）
    @State private var wheelDragOffsetX: CGFloat = 0
    @State private var wheelDragStartIdx: Int? = nil
    @State private var wheelConsumedSteps: Int = 0

    // 匯入 .cube 與最左側新增自訂風格（上限 5 組，滿額可自動覆蓋最舊或手動刪除）
    @State private var showCubeFileImporter = false
    @State private var newStylePhotoItem: PhotosPickerItem? = nil
    @State private var showOverwriteConfirmAlert = false
    @State private var showOverwritePhotoPicker = false
    @State private var pendingStylePhoto: UIImage? = nil
    @State private var showStyleNamingAlert = false
    @State private var styleNameDraft: String = ""
    @State private var renamingStyleTarget: LUTItem? = nil
    @State private var deletingStyleTarget: LUTItem? = nil

    private let shutterHaptic = UIImpactFeedbackGenerator(style: .medium)
    private let tickHaptic = UISelectionFeedbackGenerator()

    private static var cubeContentTypes: [UTType] {
        var types: [UTType] = [.data, .item]
        if let cube = UTType(filenameExtension: "cube") {
            types.insert(cube, at: 0)
        }
        return types
    }

    /// 環狀無限捲軸項目：index 0 為 nil (原圖/OFF)，右方為 3 字母底片與系統濾鏡，末端（即環狀 index -1 原圖正左方！）為最多 5 組自訂風格
    private var circularLUTRing: [LUTItem?] {
        [nil] + cam.visibleLUTs
    }

    private var currentRingIndex: Int {
        guard let sel = cam.selectedLUT else { return 0 }
        if let idx = cam.visibleLUTs.firstIndex(where: { $0.id == sel.id }) {
            return idx + 1
        }
        return 0
    }

    var body: some View {
        ZStack {
            (effScheme == .dark ? Color.black : Color(.systemGroupedBackground)).ignoresSafeArea()

            // 底層 1：固定全螢幕觀景窗 (任何選單或按鈕開關皆絕不改變影像大小)
            fixedViewfinderLayer
                .ignoresSafeArea()

            // 頂層 2：懸浮毛玻璃介面
            floatingGlassOverlay
                .environment(\.uiRotation, cam.uiRotationDegrees)
        }
        .preferredColorScheme(ZSCAppearance.scheme(for: appearanceRaw))
        .onAppear { applyViewfinderBackdrop() }
        .onValueChange(of: effScheme) { _ in applyViewfinderBackdrop() }
        .onAppear {
            cam.reloadLUTCatalog(lang: settings.language)
            syncSettingsToEngine()
            cam.restorePersistedCameraStateIfNeeded(
                enabled: settings.preserveLastCameraSettings,
                lang: settings.language
            )
            consumePendingLaunchMode()
        }
        .onValueChange(of: scenePhase) { phase in
            cam.setPerformanceThrottled(phase != .active)
            if phase == .active {
                consumePendingLaunchMode()
            }
        }
        .onOpenURL { url in
            guard url.scheme?.lowercased() == "zerosharpencam" else { return }
            let host = url.host?.lowercased() ?? ""
            if host == "video" {
                cam.setCaptureMode(.video, lang: settings.language)
            } else if host == "photo" {
                cam.setCaptureMode(.photo, lang: settings.language)
            }
        }
        .fileImporter(
            isPresented: $showCubeFileImporter,
            allowedContentTypes: Self.cubeContentTypes,
            allowsMultipleSelection: false
        ) { result in
            if case .success(let urls) = result, let first = urls.first {
                cam.importCubeLUT(from: first, lang: settings.language)
            }
        }
        .photosPicker(
            isPresented: $showOverwritePhotoPicker,
            selection: $newStylePhotoItem,
            matching: .images
        )
        .task(id: newStylePhotoItem) {
            guard let item = newStylePhotoItem else { return }
            if let data = try? await item.loadTransferable(type: Data.self),
               let uiImg = UIImage(data: data) {
                pendingStylePhoto = uiImg
                renamingStyleTarget = nil
                styleNameDraft = cam.suggestedCustomStyleCode
                showStyleNamingAlert = true
            }
            newStylePhotoItem = nil
        }
        .alert(
            settings.tr(
                "自訂風格已達 \(LUTManager.maxCustomStyleCount) 組上限",
                "Custom Styles Full (\(LUTManager.maxCustomStyleCount)/\(LUTManager.maxCustomStyleCount))"
            ),
            isPresented: $showOverwriteConfirmAlert
        ) {
            Button(settings.tr("取消", "Cancel"), role: .cancel) {}
            Button(settings.tr("選擇照片並覆蓋最舊", "Pick Photo & Overwrite Oldest")) {
                showOverwritePhotoPicker = true
            }
        } message: {
            let oldest = cam.oldestCustomStyleName ?? "C01"
            Text(settings.tr(
                "繼續新增將會依上傳先後順序，自動覆蓋最早建立的風格「\(oldest)」；您也可以選取任一自訂風格後點擊右上角「刪除」手動移除。",
                "Adding a new photo will automatically overwrite the earliest style \"\(oldest)\" in upload order, or you can select any custom style and tap Delete."
            ))
        }
        .alert(
            settings.tr("刪除此風格？", "Delete Style?"),
            isPresented: Binding(
                get: { deletingStyleTarget != nil },
                set: { if !$0 { deletingStyleTarget = nil } }
            )
        ) {
            Button(settings.tr("取消", "Cancel"), role: .cancel) {
                deletingStyleTarget = nil
            }
            Button(settings.tr("刪除", "Delete"), role: .destructive) {
                if let target = deletingStyleTarget {
                    cam.removeLUT(target, lang: settings.language)
                }
                deletingStyleTarget = nil
            }
        } message: {
            let targetName = deletingStyleTarget?.name ?? ""
            Text(settings.tr(
                "確定要刪除自訂濾鏡「\(targetName)」嗎？刪除後即釋出名額。",
                "Remove custom LUT \"\(targetName)\" and free up its slot?"
            ))
        }
        .alert(
            renamingStyleTarget != nil
                ? settings.tr("重新命名自訂風格", "Rename Custom Style")
                : (cam.customStyleCount >= LUTManager.maxCustomStyleCount
                    ? settings.tr("覆蓋最舊風格 (\(LUTManager.maxCustomStyleCount)/\(LUTManager.maxCustomStyleCount))", "Overwrite Oldest (\(LUTManager.maxCustomStyleCount)/\(LUTManager.maxCustomStyleCount))")
                    : settings.tr("新增自訂風格 (\(cam.customStyleCount + 1)/\(LUTManager.maxCustomStyleCount))", "New Custom Style (\(cam.customStyleCount + 1)/\(LUTManager.maxCustomStyleCount))")),
            isPresented: $showStyleNamingAlert
        ) {
            TextField(settings.tr("輸入簡短代號或名稱（可留預設）", "Short code or name"), text: $styleNameDraft)
            Button(settings.tr("取消", "Cancel"), role: .cancel) {
                pendingStylePhoto = nil
                renamingStyleTarget = nil
            }
            Button(settings.tr("儲存", "Save")) {
                if let target = renamingStyleTarget {
                    cam.renameCustomStyle(target, newName: styleNameDraft, lang: settings.language)
                    renamingStyleTarget = nil
                } else if let img = pendingStylePhoto {
                    cam.addCustomStyle(
                        img,
                        customName: styleNameDraft,
                        allowOverwriteOldest: true,
                        lang: settings.language
                    )
                    pendingStylePhoto = nil
                }
            }
        } message: {
            if renamingStyleTarget == nil && cam.customStyleCount >= LUTManager.maxCustomStyleCount {
                let oldest = cam.oldestCustomStyleName ?? "C01"
                Text(settings.tr(
                    "儲存後將自動覆蓋最早建立的「\(oldest)」，並將新風格排在「原圖」正左方。",
                    "Saving will replace the earliest style \"\(oldest)\" and place the new style left of Original."
                ))
            } else {
                Text(settings.tr(
                    "最多可儲存 \(LUTManager.maxCustomStyleCount) 組自訂風格（滿額後將依先後順序覆蓋最舊風格），儲存後自動排列在「原圖」左方。",
                    "Up to \(LUTManager.maxCustomStyleCount) custom styles can be saved (FIFO overwrite when full), placed directly left of Original."
                ))
            }
        }
        .sheet(isPresented: $showSettingsSheet, onDismiss: {
            syncSettingsToEngine()
        }) {
            SettingsView(settings: settings, cam: cam)
        }
        .sheet(isPresented: $showGallerySheet) {
            PhotoGalleryView(cam: cam, settings: settings)
        }
        .sheet(isPresented: $showLUTManagerSheet) {
            LUTListManagerView(cam: cam, settings: settings)
        }
    }

    /// 快捷指令（動作按鈕）指定的啟動模式
    private func consumePendingLaunchMode() {
        guard let mode = UserDefaults.standard.string(forKey: "zsc_pending_launch_mode") else { return }
        UserDefaults.standard.removeObject(forKey: "zsc_pending_launch_mode")
        cam.setCaptureMode(mode == "video" ? .video : .photo, lang: settings.language)
    }

    private func syncSettingsToEngine() {
        cam.renderer.setDisplayMode(settings.displayMode)
        cam.renderer.setFramelineMode(settings.showFocalFramelineInPlace)
        cam.activeHistogramEnabled = settings.showLiveHistogram
        cam.activeJpegQuality = settings.jpegQuality.compressionValue
        cam.activeCaptureLocation = settings.embedLocationEXIF ? settings.latestLocation : nil
        cam.activeLocationText = settings.liveLocationText.isEmpty ? nil : settings.liveLocationText
        cam.activeVideoResolution = settings.videoResolution
        cam.activeVideoFPS = settings.videoFPS
        cam.activeVideoCodec = settings.videoCodec
        cam.activeVideoStabilization = settings.videoStabilization
        cam.activeRecordAudio = settings.recordAudio
        cam.activeMirrorFrontPhoto = settings.mirrorFrontPhoto
        cam.activePreserveLastSettings = settings.preserveLastCameraSettings
    }

    private func fireTickHaptic() {
        if settings.hapticsEnabled {
            tickHaptic.selectionChanged()
        }
    }

    /// 觀景窗外框以外的留白底色（渲染器內繪製，需與 App 外觀同步）
    private func applyViewfinderBackdrop() {
        let color: UIColor = (effScheme == .dark)
            ? .black
            : UIColor(red: 0.949, green: 0.949, blue: 0.969, alpha: 1.0)
        cam.renderer.setLetterboxColor(color)
    }

    private func fireImpactHaptic() {
        if settings.hapticsEnabled {
            shutterHaptic.impactOccurred()
        }
    }

    // MARK: - 底層固定觀景窗（畫面上移構圖區，避開下方單手拇指操作甲板）
    private var fixedViewfinderLayer: some View {
        GeometryReader { geo in
            let activeRatio: CGFloat = (cam.captureMode == .video)
                ? (9.0 / 16.0)
                : cam.aspectRatio.portraitWidthToHeight
            let vfOffsetY: CGFloat = (settings.displayMode == .cropFit && cam.captureMode == .photo) ? -44.0 : 0.0
            let boxFinal = fixedViewfinderBox(container: geo.size, vfOffsetY: vfOffsetY)
            // MTKView 本身只佔取景框（裁切顯示模式）；全螢幕模式仍佔整個畫面
            let metalRect: CGRect = (settings.displayMode == .cropFit)
                ? boxFinal
                : CGRect(origin: .zero, size: geo.size)
            let cropFrame = calculateActiveCropRect(in: boxFinal.size, portraitRatio: activeRatio)
                .offsetBy(dx: boxFinal.minX, dy: boxFinal.minY)

            ZStack {
                MetalCameraView(
                    renderer: cam.renderer,
                    onPinchBegan: {
                        pinchBaseFocalMM = cam.currentEquivalentMM
                        isAdjustingFocalZoom = true
                        evDragStart = nil
                        isDraggingViewfinderEV = false
                    },
                    onPinchScaleChanged: { scale in
                        let base = pinchBaseFocalMM ?? cam.currentEquivalentMM
                        cam.setEquivalentFocalLength(
                            base * scale,
                            isInteractivePinch: true,
                            persist: false
                        )
                        let roundedMM = Int(cam.currentEquivalentMM.rounded())
                        if cam.quickFocalPresetsMM.contains(roundedMM), lastHapticFocalPreset != roundedMM {
                            lastHapticFocalPreset = roundedMM
                            fireTickHaptic()
                        }
                    },
                    onPinchEnded: {
                        pinchBaseFocalMM = nil
                        lastHapticFocalPreset = nil
                        cam.settleOptimalLensAfterPinch()
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 450_000_000)
                            if pinchBaseFocalMM == nil {
                                isAdjustingFocalZoom = false
                            }
                        }
                    },
                    onHardwareCaptureTriggered: {
                        fireImpactHaptic()
                        syncSettingsToEngine()
                        cam.triggerPrimaryAction(lang: settings.language)
                    }
                )
                    .frame(width: metalRect.width, height: metalRect.height)
                    .overlay(alignment: .topLeading) {
                        let dimRect = (settings.displayMode == .fullScreenFill && cam.captureMode == .photo)
                            ? CGRect(origin: .zero, size: metalRect.size)
                            : cropFrame.offsetBy(dx: -metalRect.minX, dy: -metalRect.minY)
                        Rectangle()
                            .fill(Color.black.opacity(cam.isTransitioningLens ? 0.14 : 0))
                            .frame(width: dimRect.width, height: dimRect.height)
                            .offset(x: dimRect.minX, y: dimRect.minY)
                            .allowsHitTesting(false)
                    }
                    .position(x: metalRect.midX, y: metalRect.midY)
                    .contentShape(Rectangle())
                    .onTapGesture { location in
                        guard pinchBaseFocalMM == nil else { return }
                        if showFilterMenu {
                            withAnimation(.easeOut(duration: 0.16)) {
                                showFilterMenu = false
                            }
                            return
                        }
                        handleTapToFocus(at: location, in: cropFrame)
                    }
                    .onLongPressGesture(minimumDuration: 0.5) {
                        guard pinchBaseFocalMM == nil else { return }
                        let pt = focusPoint ?? CGPoint(x: cropFrame.midX, y: cropFrame.midY)
                        fireImpactHaptic()
                        handleTapToFocus(at: pt, in: cropFrame, lock: true)
                    }
                    .gesture(
                        DragGesture(minimumDistance: 16)
                            .onChanged { value in
                                guard pinchBaseFocalMM == nil else { return }
                                if evDragStart == nil {
                                    evDragStart = cam.evBias
                                    isDraggingViewfinderEV = true
                                    showFocusBox = true
                                    if focusPoint == nil {
                                        focusPoint = CGPoint(x: cropFrame.midX, y: cropFrame.midY)
                                    }
                                }
                                let delta = -Float(value.translation.height) / 140.0
                                cam.setExposureBias((evDragStart ?? 0) + delta)
                            }
                            .onEnded { _ in
                                evDragStart = nil
                                Task { @MainActor in
                                    try? await Task.sleep(nanoseconds: 550_000_000)
                                    isDraggingViewfinderEV = false
                                }
                            }
                    )

                // 外框、九宮格、電子水平儀與「同畫面旁軸焦段裁切框線 (Frameline)」
                ZStack {
                    Rectangle()
                        .strokeBorder(
                            Color.white.opacity(settings.displayMode == .fullScreenFill ? 0.35 : 0.5),
                            lineWidth: settings.displayMode == .fullScreenFill ? 1.0 : 0.7
                        )

                    if settings.showGridLines {
                        GridOverlayShape()
                            .stroke(Color.white.opacity(0.18), lineWidth: 0.6)
                    }

                    if settings.showFocalFramelineInPlace && cam.captureMode == .photo && cam.currentCropZoomFactor > 1.015 {
                        RangefinderFramelineOverlay(
                            zoomFactor: cam.currentCropZoomFactor,
                            focalLabel: cam.formattedFocalMM
                        )
                    }

                    if settings.showHorizonLevel {
                        ElectronicHorizonLevelView(
                            tiltDegrees: cam.horizonTiltDegrees,
                            isLevel: cam.isHorizonLevel
                        )
                        // 橫拿時水平線基準跟著 UI 轉 90°，才會對齊使用者眼中的地平線
                        .rotationEffect(.degrees(cam.uiRotationDegrees))
                    }
                }
                .frame(width: cropFrame.width, height: cropFrame.height)
                .position(x: cropFrame.midX, y: cropFrame.midY)
                .allowsHitTesting(false)

                if showFocusBox, let pt = focusPoint {
                    FocusSunReticle(evBias: cam.evBias, isLocked: cam.isAEAFLocked)
                        .rotationEffect(.degrees(cam.uiRotationDegrees))
                        .position(
                            x: min(max(55, pt.x), geo.size.width - 65),
                            y: min(max(85, pt.y), geo.size.height - 190)
                        )
                        .allowsHitTesting(false)
                }

                // 橫拿時：資訊欄固定於使用者視角的「觀景窗最左邊、螢幕最上方留白處」
                if isUISideways {
                    ZStack(alignment: .topLeading) {
                        Color.clear.allowsHitTesting(false)
                        telemetryCapsule
                            .padding(.top, 4)
                            .allowsHitTesting(false)
                    }
                    .frame(width: boxFinal.height, height: geo.size.width)
                    .rotationEffect(.degrees(cam.uiRotationDegrees))
                    .position(x: geo.size.width / 2.0, y: boxFinal.midY)
                }

                if isUISideways, activeFloatingHUDContent == nil, let toast = cam.toastMessage {
                    let th = Double(cam.uiRotationDegrees) * Double.pi / 180.0
                    let reach = max(0, cropFrame.width / 2.0 - 66.0)
                    Text(toast)
                        .font(.system(size: 11, weight: .semibold))
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5)
                        .background(.ultraThinMaterial)
                        .foregroundColor(Color.yellow)
                        .clipShape(Capsule())
                        .environment(\.colorScheme, .dark)
                        .rotationEffect(.degrees(cam.uiRotationDegrees))
                        .position(
                            x: cropFrame.midX + CGFloat(sin(th)) * reach,
                            y: cropFrame.midY - CGFloat(cos(th)) * reach
                        )
                        .allowsHitTesting(false)
                        .transition(AnyTransition.opacity)
                }

                if isUISideways, let hud = activeFloatingHUDContent {
                    let th = Double(cam.uiRotationDegrees) * Double.pi / 180.0
                    let reach = max(0, cropFrame.width / 2.0 - 66.0)
                    hudPill(hud)
                        .rotationEffect(.degrees(cam.uiRotationDegrees))
                        .position(
                            x: cropFrame.midX + CGFloat(sin(th)) * reach,
                            y: cropFrame.midY - CGFloat(cos(th)) * reach
                        )
                        .transition(AnyTransition.opacity)
                }

                if cam.countdownRemaining > 0 {
                    Text("\(cam.countdownRemaining)")
                        .font(.system(size: 86, weight: .heavy, design: .rounded))
                        .foregroundColor(.yellow)
                        .shadow(color: .black.opacity(0.65), radius: 12)
                        .rotationEffect(.degrees(cam.uiRotationDegrees))
                        .position(x: cropFrame.midX, y: cropFrame.midY)
                        .allowsHitTesting(false)
                }
            }
        }
    }

    private func hudPill(_ hud: (title: String, value: String)) -> some View {
        HStack(spacing: 7) {
            Text(hud.title)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(.primary.opacity(0.7))
                .lineLimit(1)
            Text(hud.value)
                .font(.system(size: 14, weight: .bold, design: .monospaced))
                .foregroundColor(Color.yellow)
                .lineLimit(1)
        }
        .fixedSize()
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(.ultraThinMaterial)
        .clipShape(Capsule())
        .overlay(Capsule().stroke(Color.primary.opacity(0.18), lineWidth: 0.6))
        .environment(\.colorScheme, .dark)
        .allowsHitTesting(false)
    }

    private var activeFloatingHUDContent: (title: String, value: String)? {
        if isAdjustingFocalZoom || isLongPressScrubbingFocal {
            return (
                settings.tr("等效焦距", "Focal Length"),
                cam.formattedFocalMM
            )
        }
        // EV 與 LUT 的即時數值已顯示在拍攝資訊欄，這裡不再重複顯示
        if let param = scrubbingManualParam {
            return (
                param.title(lang: settings.language),
                formattedManualValue(for: param)
            )
        }
        return nil
    }

    // MARK: - 頂層懸浮毛玻璃介面（頂部僅留極簡規格列與即時直方圖；所有功能列下移至單手拇指操作區）
    private var floatingGlassOverlay: some View {
        VStack(spacing: 7) {
            // 1. 頂部極簡規格列 + 右上淨空／設定 + 左上迷你直方圖與地圖資訊
            topMinimalTelemetryRow
                .padding(.top, 4)

            // 調整參數時的即時數值：縮成一顆小膠囊，顯示在頂部（與提示訊息同一個位置），不再蓋住畫面中央
            if let hud = activeFloatingHUDContent {
                if !isUISideways {
                    hudPill(hud)
                        .transition(AnyTransition.opacity)
                }
            } else if !isUISideways, let toast = cam.toastMessage {
                Text(toast)
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(.ultraThinMaterial)
                    .foregroundColor(Color.yellow)
                    .clipShape(Capsule())
                    .environment(\.colorScheme, .dark)
                    .transition(AnyTransition.opacity)
            }

            Spacer(minLength: 0)

            // 2. 長按焦段鈕時彈出的全焦段快速滑選膠囊
            if isLongPressScrubbingFocal && !isControlsHidden {
                focalLongPressScrubRibbon
                    .padding(.horizontal, 14)
                    .transition(AnyTransition.opacity.combined(with: .scale(scale: 0.96, anchor: .bottomLeading)))
            }

            // 3. 最左邊新增自訂風格按鈕 + 無限循環漸層切換 LUT 捲軸
            if showFilterMenu && !isControlsHidden && !cam.isPureDNGNoFilterLocked {
                infiniteGradientLUTDialCard
                    .padding(.horizontal, 14)
                    .transition(AnyTransition.opacity.combined(with: .scale(scale: 0.96, anchor: .bottomTrailing)))
            }

            // 4. 下移至拇指區的快捷功能列（焦段長按滑選 · EV 點擊+滑動 · 比例 · 格式 · 閃光燈 · 倒數）
            if !isControlsHidden && !cam.isSystemCameraControlFullscreen && !showFilterMenu && !barsHidden && controlBarPage == 0 {
                integratedGlassControlCapsule
                    .padding(.horizontal, 14)
                    .transition(AnyTransition.opacity.combined(with: .move(edge: .bottom)))
            }

            // 5. 五大光學參數毛玻璃列（開啟濾鏡選單時暫時收起，讓出空間給濾鏡轉盤，取景區不會被往上擠壓）
            if !isControlsHidden && !cam.isSystemCameraControlFullscreen && !showFilterMenu && !barsHidden && controlBarPage == 1 {
                proOpticalGlassStrip
                    .padding(.horizontal, 14)
                    .transition(AnyTransition.opacity.combined(with: .move(edge: .bottom)))
            }

            // 6. 拍照 / 錄影切換器 + 前後鏡頭切換鈕
            if !isControlsHidden && !cam.isRecordingVideo && !cam.isSystemCameraControlFullscreen && !showFilterMenu {
                modeAndFlipCameraRow
            }

            // 7. 主快門列 (左下：相片集入口 · 中央：快門 · 右下：LUT 圓鈕)
            shutterRow
                .padding(.horizontal, 24)
                .padding(.bottom, 10)
        }
    }

    // MARK: - 1. 精簡寬版頂部規格列 (3 字母 LUT 代號讓寬度極度穩定)
    /// 頂部拍攝資訊膠囊（規格 · EV · 濾鏡）。直拿時在頂部列，橫拿時移到使用者視角的觀景窗左上留白處
    private var telemetryCapsule: some View {
        HStack(spacing: 6) {
            if cam.isRecordingVideo {
                Circle()
                    .fill(Color.red)
                    .frame(width: 7, height: 7)
                Text("REC \(CameraEngine.formatDuration(cam.recordingSeconds))")
                    .font(.system(size: 11, weight: .heavy, design: .monospaced))
                    .foregroundColor(.red)
                    .lineLimit(1)
            } else {
                Circle()
                    .fill(cam.supportsPureBayerRaw || cam.captureMode == .video ? Color.green : Color.orange)
                    .frame(width: 6, height: 6)

                Text(topPrimarySpecText)
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundColor(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }

            Text("|")
                .font(.system(size: 10))
                .foregroundColor(.primary.opacity(0.3))

            Button {
                fireTickHaptic()
                cam.setExposureBias(0.0)
            } label: {
                Text(String(format: "EV %+.1f", cam.evBias))
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundColor(abs(cam.evBias) > 0.05 ? Color.yellow : .primary.opacity(0.85))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }

            Text("|")
                .font(.system(size: 10))
                .foregroundColor(.primary.opacity(0.3))

            if cam.isPureDNGNoFilterLocked {
                Text("RAW")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundColor(Color.yellow.opacity(0.85))
                    .lineLimit(1)
            } else if let lut = cam.selectedLUT {
                Text("\(cam.localizedLUTName(lut, lang: settings.language)) \(Int((cam.lutIntensity * 100).rounded()))%")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundColor(Color.yellow)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            } else {
                Text(settings.tr("原圖", "OFF"))
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundColor(.primary.opacity(0.7))
                    .lineLimit(1)
            }

            if cam.isAEAFLocked {
                Image(systemName: "lock")
                    .symbolRenderingMode(.monochrome)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(Color.yellow)
            }
        }
        .lineLimit(1)
        .padding(.horizontal, 11)
        .padding(.vertical, 7)
        .background(.ultraThinMaterial)
        .clipShape(Capsule())
        .overlay(
            Capsule().stroke(Color.primary.opacity(0.18), lineWidth: 0.6)
        )
        .environment(\.colorScheme, .dark)
    }

    private var topMinimalTelemetryRow: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                if !isUISideways {
                    telemetryCapsule
                }

                Spacer(minLength: 4)

                Button {
                    fireTickHaptic()
                    withAnimation(.easeInOut(duration: 0.2)) {
                        isControlsHidden.toggle()
                        if isControlsHidden { showFilterMenu = false }
                    }
                } label: {
                    Image(systemName: isControlsHidden ? "eye.slash" : "eye")
                        .symbolRenderingMode(.monochrome)
                        .font(.system(size: 13, weight: .medium))
                        .rotationEffect(.degrees(cam.uiRotationDegrees))
                        .frame(width: 34, height: 34)
                        .background(.ultraThinMaterial)
                        .foregroundColor(isControlsHidden ? Color.yellow : .primary)
                        .clipShape(Circle())
                        .overlay(
                            Circle().stroke(Color.primary.opacity(0.18), lineWidth: 0.6)
                        )
                }

                if !isControlsHidden {
                    Button {
                        fireTickHaptic()
                        showSettingsSheet = true
                    } label: {
                        Image(systemName: "gearshape")
                            .symbolRenderingMode(.monochrome)
                            .font(.system(size: 14, weight: .medium))
                            .rotationEffect(.degrees(cam.uiRotationDegrees))
                            .frame(width: 34, height: 34)
                            .background(.ultraThinMaterial)
                            .foregroundColor(.primary)
                            .clipShape(Circle())
                            .overlay(
                                Circle().stroke(Color.primary.opacity(0.18), lineWidth: 0.6)
                            )
                    }
                }
            }
            .padding(.horizontal, 14)

            if !isControlsHidden && (settings.showLiveHistogram || (settings.showLiveLocation && !settings.liveLocationText.isEmpty)) {
                RotatedBoxLayout(isSideways: isUISideways) {
                    HStack(alignment: .center, spacing: 8) {
                        if settings.showLiveHistogram {
                            LiveHistogramBadge(
                                bins: cam.histogramBins,
                                hasClipping: cam.hasHighlightClipping
                            )
                        }

                        if settings.showLiveLocation && !settings.liveLocationText.isEmpty {
                            HStack(spacing: 4) {
                                Image(systemName: "location")
                                    .symbolRenderingMode(.monochrome)
                                    .font(.system(size: 9, weight: .medium))
                                    .foregroundColor(Color.yellow)
                                Text(settings.liveLocationText)
                                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                                    .foregroundColor(.primary.opacity(0.85))
                                    .lineLimit(1)
                            }
                            .fixedSize()
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(.ultraThinMaterial)
                            .clipShape(Capsule())
                        }
                    }
                    .rotationEffect(.degrees(cam.uiRotationDegrees))
                }
                .padding(.leading, isUISideways ? 4 : 14)
            }
        }
        .environment(\.colorScheme, .dark)
    }

    /// 手機橫拿時（UI 旋轉約 ±90°）
    private var isUISideways: Bool { abs(cam.uiRotationDegrees) > 45 }

    /// 把螢幕座標的手勢位移轉成「使用者眼中的方向」：橫拿時 UI 順時針轉了 θ，位移要反向轉回 -θ，
    /// 這樣使用者往自己的「上」滑，就是調高數值，與直拿時的操作一致
    private func userDelta(_ t: CGSize) -> CGSize {
        let th = -Double(cam.uiRotationDegrees) * Double.pi / 180.0
        let c = CGFloat(cos(th))
        let s = CGFloat(sin(th))
        return CGSize(width: t.width * c - t.height * s, height: t.width * s + t.height * c)
    }

    private var topPrimarySpecText: String {
        if cam.captureMode == .video {
            return "\(settings.videoResolution.rawValue) \(settings.videoFPS.rawValue) · \(cam.formattedFocalMM)"
        }
        return "\(cam.shortSensorSpec) · \(cam.formattedFocalMM)"
    }

    // MARK: - 2. 下移至拇指區的快捷功能膠囊（焦段單點切換+長按展開全焦段滑選 · EV 單點歸零+長按滑動）
    private var focalLongPressScrubRibbon: some View {
        let presets = cam.quickFocalPresetsMM
        let currentRounded = Int(cam.currentEquivalentMM.rounded())
        return HStack(spacing: 5) {
            ForEach(presets, id: \.self) { mm in
                let sel = abs(currentRounded - mm) <= 1
                Text("\(mm)mm")
                    .font(.system(size: 11, weight: sel ? .heavy : .semibold, design: .monospaced))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(sel ? Color.yellow : Color.primary.opacity(0.08))
                    .foregroundColor(sel ? .black : .primary.opacity(0.85))
                    .clipShape(Capsule())
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(.ultraThinMaterial)
        .clipShape(Capsule())
        .overlay(Capsule().stroke(Color.yellow.opacity(0.45), lineWidth: 0.8))
    }

    private var integratedGlassControlCapsule: some View {
        HStack(spacing: 4) {
            // 1. 等效焦距鈕：單點循環切換；長按叫出所有焦段並左右滑動快速切換！
            focalInteractiveCapsuleButton

            // 2. 曝光補償 EV 鈕：單點歸零 0.0；長按上下或左右滑動微調 -2.0 ~ +2.0 EV！
            evInteractiveCapsuleButton

            if cam.captureMode == .photo {
                GlassCapsuleItem(
                    icon: nil,
                    label: cam.aspectRatio.rawValue,
                    isHighlighted: cam.aspectRatio != .fourThree
                ) {
                    fireTickHaptic()
                    let all = PhotoAspectRatio.allCases
                    if let idx = all.firstIndex(of: cam.aspectRatio) {
                        cam.aspectRatio = all[(idx + 1) % all.count]
                    }
                }

                GlassCapsuleItem(
                    icon: nil,
                    label: cam.saveFormat.shortTag,
                    isHighlighted: cam.saveFormat != .jpeg
                ) {
                    fireTickHaptic()
                    cam.cycleSaveFormat(lang: settings.language)
                    if cam.isPureDNGNoFilterLocked {
                        withAnimation(.easeOut(duration: 0.16)) {
                            showFilterMenu = false
                        }
                    }
                }

                GlassCapsuleItem(
                    icon: cam.flashOption.symbolName,
                    label: cam.flashOption.shortLabel(lang: settings.language),
                    isHighlighted: cam.flashOption != .off
                ) {
                    fireTickHaptic()
                    let all = FlashOption.allCases
                    if let idx = all.firstIndex(of: cam.flashOption) {
                        cam.flashOption = all[(idx + 1) % all.count]
                    }
                }

                GlassCapsuleItem(
                    icon: "timer",
                    label: cam.selfTimer.shortLabel,
                    isHighlighted: cam.selfTimer != .off
                ) {
                    fireTickHaptic()
                    let all = SelfTimerOption.allCases
                    if let idx = all.firstIndex(of: cam.selfTimer) {
                        cam.selfTimer = all[(idx + 1) % all.count]
                    }
                }
            } else {
                GlassCapsuleItem(
                    icon: nil,
                    label: settings.videoResolution.rawValue,
                    isHighlighted: settings.videoResolution == .uhd4K
                ) {
                    guard !cam.isRecordingVideo else { return }
                    fireTickHaptic()
                    let next: VideoResolutionOption = (settings.videoResolution == .uhd4K) ? .fhd1080p : .uhd4K
                    settings.videoResolution = next
                    cam.activeVideoResolution = next
                    cam.reconfigureSessionForActiveMode()
                }

                GlassCapsuleItem(
                    icon: nil,
                    label: "\(settings.videoFPS.rawValue)fps",
                    isHighlighted: settings.videoFPS != .fps30
                ) {
                    guard !cam.isRecordingVideo else { return }
                    fireTickHaptic()
                    let all = VideoFPSOption.allCases
                    if let idx = all.firstIndex(of: settings.videoFPS) {
                        let next = all[(idx + 1) % all.count]
                        settings.videoFPS = next
                        cam.activeVideoFPS = next
                        cam.reconfigureSessionForActiveMode()
                    }
                }

                GlassCapsuleItem(
                    icon: settings.recordAudio ? "mic" : "mic.slash",
                    label: nil,
                    isHighlighted: settings.recordAudio
                ) {
                    guard !cam.isRecordingVideo else { return }
                    fireTickHaptic()
                    settings.recordAudio.toggle()
                    cam.activeRecordAudio = settings.recordAudio
                    cam.reconfigureSessionForActiveMode()
                }
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .background(.ultraThinMaterial)
        .clipShape(Capsule())
        .overlay(
            Capsule().stroke(Color.primary.opacity(0.22), lineWidth: 0.6)
        )
        .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
    }

    private var focalInteractiveCapsuleButton: some View {
        let isHighlighted = isLongPressScrubbingFocal
            || abs(cam.currentEquivalentMM - cam.currentLens.baseEquivalentMM) > 0.6
            || cam.isUsingFrontCamera
        return Text(cam.formattedFocalMM)
            .font(.system(size: 11, weight: .bold, design: .monospaced))
            .fixedSize()
            .rotationEffect(.degrees(cam.uiRotationDegrees))
            .padding(.horizontal, 10)
            .padding(.vertical, isUISideways ? 12 : 7)
            .background(
                isLongPressScrubbingFocal
                    ? Color.yellow
                    : (isHighlighted ? Color.yellow.opacity(0.24) : Color.clear)
            )
            .foregroundColor(isLongPressScrubbingFocal ? .black : (isHighlighted ? accent : .primary))
            .clipShape(Capsule())
            .contentShape(Capsule())
            .onTapGesture {
                fireTickHaptic()
                cam.cycleNextFocalPreset()
            }
            .gesture(
                LongPressGesture(minimumDuration: 0.18)
                    .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .global))
                    .onChanged { state in
                        let presets = cam.quickFocalPresetsMM
                        guard !presets.isEmpty else { return }
                        switch state {
                        case .second(true, nil):
                            if !isLongPressScrubbingFocal {
                                let curr = Int(cam.currentEquivalentMM.rounded())
                                focalScrubAnchorIndex = presets.enumerated().min(by: {
                                    abs($0.element - curr) < abs($1.element - curr)
                                })?.offset ?? 0
                                withAnimation(.easeOut(duration: 0.15)) {
                                    isLongPressScrubbingFocal = true
                                }
                                fireImpactHaptic()
                            }
                        case .second(true, let drag?):
                            if !isLongPressScrubbingFocal {
                                let curr = Int(cam.currentEquivalentMM.rounded())
                                focalScrubAnchorIndex = presets.enumerated().min(by: {
                                    abs($0.element - curr) < abs($1.element - curr)
                                })?.offset ?? 0
                                isLongPressScrubbingFocal = true
                            }
                            let stepDelta = Int((userDelta(drag.translation).width / 34.0).rounded())
                            let nextIdx = max(0, min(presets.count - 1, focalScrubAnchorIndex + stepDelta))
                            let targetMM = presets[nextIdx]
                            if Int(cam.currentEquivalentMM.rounded()) != targetMM {
                                cam.setEquivalentFocalLength(CGFloat(targetMM))
                                fireTickHaptic()
                            }
                        default:
                            break
                        }
                    }
                    .onEnded { _ in
                        withAnimation(.easeOut(duration: 0.16)) {
                            isLongPressScrubbingFocal = false
                        }
                    }
            )
    }

    private var evInteractiveCapsuleButton: some View {
        let hasBias = abs(cam.evBias) > 0.04
        return HStack(spacing: 2) {
            Image(systemName: "plusminus")
                .symbolRenderingMode(.monochrome)
                .font(.system(size: 9, weight: .bold))
            Text(String(format: "%+.1f", cam.evBias))
                .font(.system(size: 11, weight: .bold, design: .monospaced))
        }
        .fixedSize()
        .rotationEffect(.degrees(cam.uiRotationDegrees))
        .padding(.horizontal, 9)
        .padding(.vertical, isUISideways ? 12 : 7)
        .background(
            isScrubbingEVButton
                ? Color.yellow
                : (hasBias ? Color.yellow.opacity(0.24) : Color.clear)
        )
        .foregroundColor(isScrubbingEVButton ? .black : (hasBias ? accent : .primary))
        .clipShape(Capsule())
        .contentShape(Capsule())
        .onTapGesture {
            fireTickHaptic()
            cam.setExposureBias(0.0)
        }
        .gesture(
            LongPressGesture(minimumDuration: 0.18)
                .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .global))
                .onChanged { state in
                    switch state {
                    case .second(true, nil):
                        if !isScrubbingEVButton {
                            isScrubbingEVButton = true
                            evButtonDragAnchor = cam.evBias
                            fireImpactHaptic()
                        }
                    case .second(true, let drag?):
                        if !isScrubbingEVButton {
                            isScrubbingEVButton = true
                            evButtonDragAnchor = cam.evBias
                        }
                        // 支援上下或左右滑動直覺調整 EV 曝光補償
                        let u = userDelta(drag.translation)
                        let dominantDelta = abs(u.width) > abs(u.height)
                            ? Float(u.width / 95.0)
                            : Float(-u.height / 110.0)
                        cam.setExposureBias((evButtonDragAnchor ?? 0.0) + dominantDelta)
                    default:
                        break
                    }
                }
                .onEnded { _ in
                    isScrubbingEVButton = false
                    evButtonDragAnchor = nil
                }
        )
    }

    // MARK: - 3. 最左邊新增自訂風格按鈕 + 無限循環漸層切換 LUT 捲軸
    private var infiniteGradientLUTDialCard: some View {
        let ring = circularLUTRing
        let count = max(1, ring.count)
        let centerIdx = currentRingIndex
        let itemStep: CGFloat = 58.0
        let dragStepPoints: CGFloat = 42.0

        return VStack(spacing: 8) {
            // 標題與自訂風格管理小列
            HStack(spacing: 6) {
                if let sel = cam.selectedLUT {
                    Text(sel.subtitle ?? sel.name)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(accent)
                    Text("·")
                        .foregroundColor(.primary.opacity(0.3))
                    Text(settings.tr("左右滑選 · 長按上下調強度", "Swipe L/R · Hold U/D strength"))
                        .font(.system(size: 10))
                        .foregroundColor(.primary.opacity(0.65))
                        .lineLimit(1)
                } else {
                    Text(settings.tr(
                        "左右滑選 LUT（自訂風格位於原圖左方，上限 \(LUTManager.maxCustomStyleCount) 組）",
                        "Infinite dial · Custom styles left of OFF (max \(LUTManager.maxCustomStyleCount))"
                    ))
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(.primary.opacity(0.7))
                    .lineLimit(1)
                }

                Spacer(minLength: 2)

                // 若目前選中自訂風格或外部 .cube，提供醒目的改名與「刪除」膠囊按鈕
                if let sel = cam.selectedLUT, sel.isRemovable {
                    if sel.sourceKind == .customStyle {
                        Button {
                            renamingStyleTarget = sel
                            styleNameDraft = sel.name
                            showStyleNamingAlert = true
                        } label: {
                            Image(systemName: "pencil")
                                .symbolRenderingMode(.monochrome)
                                .font(.system(size: 10, weight: .semibold))
                                .rotationEffect(.degrees(cam.uiRotationDegrees))
                                .padding(5)
                                .background(Color.primary.opacity(0.12))
                                .foregroundColor(accent)
                                .clipShape(Circle())
                        }
                    }

                    Button {
                        fireTickHaptic()
                        deletingStyleTarget = sel
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: "trash")
                                .symbolRenderingMode(.monochrome)
                            Text(settings.tr("刪除", "Del"))
                        }
                        .font(.system(size: 10, weight: .bold))
                        .fixedSize()
                        .rotationEffect(.degrees(cam.uiRotationDegrees))
                        .padding(.horizontal, 7)
                        .padding(.vertical, isUISideways ? 10 : 4)
                        .background(Color.red.opacity(0.2))
                        .foregroundColor(.red.opacity(0.95))
                        .clipShape(Capsule())
                    }
                }

                Button {
                    showLUTManagerSheet = true
                } label: {
                    Image(systemName: "eye.slash")
                        .symbolRenderingMode(.monochrome)
                        .font(.system(size: 10, weight: .semibold))
                        .rotationEffect(.degrees(cam.uiRotationDegrees))
                        .padding(5)
                        .background(Color.primary.opacity(0.12))
                        .foregroundColor(.primary.opacity(0.85))
                        .clipShape(Circle())
                }

                Button {
                    showCubeFileImporter = true
                } label: {
                    Text(".cube")
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .fixedSize()
                        .rotationEffect(.degrees(cam.uiRotationDegrees))
                        .padding(.horizontal, 7)
                        .padding(.vertical, isUISideways ? 10 : 4)
                        .background(Color.primary.opacity(0.12))
                        .foregroundColor(.primary.opacity(0.85))
                        .clipShape(Capsule())
                }
            }

            // 下排：[最左邊 + 新增自訂風格按鈕 (x/5)] + [無限循環漸層切換捲軸]
            HStack(spacing: 8) {
                leftAddCustomStyleButton

                // 無限循環漸層捲軸主體
                GeometryReader { dialGeo in
                    let midX = dialGeo.size.width / 2.0
                    let midY = dialGeo.size.height / 2.0

                    ZStack {
                        // 中心選定錨點漸層光暈底框
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [
                                        Color.yellow.opacity(0.32),
                                        Color.orange.opacity(0.18)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .frame(width: 54, height: 38)
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(Color.yellow.opacity(0.65), lineWidth: 1.0)
                            )
                            .position(x: midX, y: midY)

                        // 繪製中心左右各 -3...+3 個環狀循環槽位（首尾無縫相接）
                        ForEach(-3...3, id: \.self) { rel in
                            let wrappedIdx = ((centerIdx + rel) % count + count) % count
                            let entry = ring[wrappedIdx]
                            let xPos = midX + CGFloat(rel) * itemStep + wheelDragOffsetX
                            let normDist = min(3.2, abs(CGFloat(rel) + wheelDragOffsetX / itemStep))
                            let itemScale = max(0.76, 1.06 - normDist * 0.11)
                            let itemOpacity = max(0.16, 1.0 - normDist * 0.27)
                            let isCenter = (normDist < 0.45)

                            dialEntryLabel(entry: entry, isCenter: isCenter)
                                .scaleEffect(itemScale)
                                .opacity(itemOpacity)
                                .position(x: xPos, y: midY)
                                .onTapGesture {
                                    guard rel != 0 else { return }
                                    fireTickHaptic()
                                    withAnimation(.spring(response: 0.24, dampingFraction: 0.82)) {
                                        cam.selectedLUT = entry
                                        wheelDragOffsetX = 0
                                    }
                                }
                        }
                    }
                    .frame(width: dialGeo.size.width, height: dialGeo.size.height)
                    .contentShape(Rectangle())
                    // 左右邊緣漸層遮罩，營造絲滑漸層淡入淡出轉盤視覺感
                    .mask(
                        LinearGradient(
                            stops: [
                                .init(color: .clear, location: 0.0),
                                .init(color: .black, location: 0.16),
                                .init(color: .black, location: 0.84),
                                .init(color: .clear, location: 1.0)
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    // 水平滑動：採用四捨五入中點切換 (.rounded())，只要滑過半格 (21pt) 進入中央黃框即「當下同步套用預覽」，手指滑動全程零延遲顯示濾鏡！
                    .gesture(
                        DragGesture(minimumDistance: 8)
                            .onChanged { val in
                                guard !isScrubbingLUTIntensity else { return }
                                if wheelDragStartIdx == nil {
                                    wheelDragStartIdx = centerIdx
                                    wheelConsumedSteps = 0
                                }
                                let anchorIdx = wheelDragStartIdx ?? centerIdx
                                let stepOffset = Int(((-val.translation.width) / dragStepPoints).rounded())

                                if stepOffset != wheelConsumedSteps {
                                    wheelConsumedSteps = stepOffset
                                    let targetIdx = ((anchorIdx + stepOffset) % count + count) % count
                                    cam.selectedLUT = ring[targetIdx]
                                    fireTickHaptic()
                                }

                                let remainder = val.translation.width + CGFloat(stepOffset) * dragStepPoints
                                wheelDragOffsetX = remainder * 0.72
                            }
                            .onEnded { _ in
                                wheelDragStartIdx = nil
                                wheelConsumedSteps = 0
                                withAnimation(.spring(response: 0.22, dampingFraction: 0.85)) {
                                    wheelDragOffsetX = 0
                                }
                            }
                    )
                    // 長按中心選定項目後上下滑動：直接微調 0~100% 濾鏡強度
                    .simultaneousGesture(
                        LongPressGesture(minimumDuration: 0.24)
                            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .global))
                            .onChanged { state in
                                guard cam.selectedLUT != nil else { return }
                                switch state {
                                case .second(true, nil):
                                    if !isScrubbingLUTIntensity {
                                        isScrubbingLUTIntensity = true
                                        cam.isScrubbingLUTIntensityActive = true
                                        lutDragAnchor = cam.lutIntensity
                                        wheelDragOffsetX = 0
                                        wheelDragStartIdx = nil
                                        wheelConsumedSteps = 0
                                        fireImpactHaptic()
                                    }
                                case .second(true, let drag?):
                                    if !isScrubbingLUTIntensity {
                                        isScrubbingLUTIntensity = true
                                        cam.isScrubbingLUTIntensityActive = true
                                        lutDragAnchor = cam.lutIntensity
                                    }
                                    let delta = Float(-userDelta(drag.translation).height / 145.0)
                                    cam.lutIntensity = max(0.0, min(1.0, (lutDragAnchor ?? 1.0) + delta))
                                default:
                                    break
                                }
                            }
                            .onEnded { _ in
                                isScrubbingLUTIntensity = false
                                cam.isScrubbingLUTIntensityActive = false
                                lutDragAnchor = nil
                                cam.persistCurrentCameraStateIfEnabled()
                            }
                    )
                }
                .frame(height: 44)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.primary.opacity(0.22), lineWidth: 0.6)
        )
        .shadow(color: .black.opacity(0.4), radius: 12, y: 4)
    }

    @ViewBuilder
    private var leftAddCustomStyleButton: some View {
        let count = cam.customStyleCount
        let maxSlots = LUTManager.maxCustomStyleCount
        if count < maxSlots {
            PhotosPicker(selection: $newStylePhotoItem, matching: .images) {
                VStack(spacing: 1) {
                    Image(systemName: "plus")
                        .symbolRenderingMode(.monochrome)
                        .font(.system(size: 12, weight: .bold))
                    Text("\(count)/\(maxSlots)")
                        .font(.system(size: 8, weight: .bold, design: .monospaced))
                }
                .rotationEffect(.degrees(cam.uiRotationDegrees))
                .frame(width: 40, height: 38)
                .background(Color.primary.opacity(0.12))
                .foregroundColor(accent)
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .stroke(Color.yellow.opacity(0.35), lineWidth: 0.7)
                )
            }
        } else {
            Button {
                fireTickHaptic()
                showOverwriteConfirmAlert = true
            } label: {
                VStack(spacing: 1) {
                    Image(systemName: "arrow.triangle.2.circlepath")
                        .symbolRenderingMode(.monochrome)
                        .font(.system(size: 11, weight: .bold))
                    Text("\(maxSlots)/\(maxSlots)")
                        .font(.system(size: 8, weight: .bold, design: .monospaced))
                }
                .rotationEffect(.degrees(cam.uiRotationDegrees))
                .frame(width: 40, height: 38)
                .background(Color.yellow.opacity(0.14))
                .foregroundColor(accent)
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .stroke(Color.yellow.opacity(0.4), lineWidth: 0.7)
                )
            }
        }
    }

    private func dialEntryLabel(entry: LUTItem?, isCenter: Bool) -> some View {
        let code = entry.map { cam.localizedLUTName($0, lang: settings.language) } ?? settings.tr("原圖", "OFF")
        let isCustom = (entry?.sourceKind == .customStyle)

        return VStack(spacing: 1) {
            Text(code)
                .font(.system(size: 12, weight: .heavy, design: .monospaced))
                .foregroundColor(isCenter ? accent : (isCustom ? accent.opacity(0.85) : .primary))
                .lineLimit(1)

            if isCenter, entry != nil {
                Text("\(Int((cam.lutIntensity * 100).rounded()))%")
                    .font(.system(size: 8, weight: .bold, design: .monospaced))
                    .foregroundColor(.primary.opacity(0.85))
            } else if isCustom {
                Circle()
                    .fill(Color.yellow)
                    .frame(width: 3.5, height: 3.5)
            }
        }
        .rotationEffect(.degrees(cam.uiRotationDegrees))
        .frame(width: 52, height: 36)
    }

    // MARK: - 4. 五大光學參數毛玻璃列
    private var proOpticalGlassStrip: some View {
        HStack(spacing: 4) {
            opticalScrubCell(
                param: .aperture,
                value: String(format: "f/%.2g", cam.currentAperture),
                isManual: false,
                isEnabled: cam.isVariableApertureSupported
            )
            opticalScrubCell(
                param: .shutter,
                value: CameraEngine.formatShutter(cam.shutterSeconds),
                isManual: cam.isManualExposure,
                isEnabled: true
            )
            opticalScrubCell(
                param: .iso,
                value: "\(Int(cam.isoValue.rounded()))",
                isManual: cam.isManualExposure,
                isEnabled: true
            )
            opticalScrubCell(
                param: .whiteBalance,
                value: "\(Int(cam.wbKelvin.rounded()))K",
                isManual: cam.isManualWB,
                isEnabled: true
            )
            opticalScrubCell(
                param: .focus,
                value: cam.isManualFocus ? String(format: "%.2f", cam.focusLensPosition) : "AF",
                isManual: cam.isManualFocus,
                isEnabled: true
            )
        }
        .padding(5)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.primary.opacity(0.2), lineWidth: 0.6)
        )
    }

    private func opticalScrubCell(
        param: ManualParameter,
        value: String,
        isManual: Bool,
        isEnabled: Bool
    ) -> some View {
        let isScrubbing = (scrubbingManualParam == param)
        return VStack(spacing: 2) {
            HStack(spacing: 2) {
                Text(param.title(lang: settings.language))
                    .font(.system(size: 9, weight: .medium))
                if isManual {
                    Text("M")
                        .font(.system(size: 7, weight: .heavy))
                        .padding(.horizontal, 2.5)
                        .background(isScrubbing ? Color.black.opacity(0.2) : Color.yellow.opacity(0.28))
                        .foregroundColor(isScrubbing ? .black : accent)
                        .clipShape(RoundedRectangle(cornerRadius: 2.5))
                }
            }
            .foregroundColor(isScrubbing ? .black.opacity(0.8) : .primary.opacity(isEnabled ? 0.65 : 0.32))

            Text(value)
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundColor(
                    isScrubbing
                        ? .black
                        : (isEnabled ? (isManual ? accent : .primary) : .primary.opacity(0.32))
                )
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .rotationEffect(.degrees(cam.uiRotationDegrees))
        .frame(maxWidth: .infinity)
        .padding(.vertical, isUISideways ? 8 : 6)
        .background(
            isScrubbing
                ? Color.yellow
                : (isManual ? Color.yellow.opacity(0.12) : Color.clear)
        )
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .contentShape(Rectangle())
        .allowsHitTesting(isEnabled)
        .onTapGesture {
            guard isEnabled else { return }
            fireTickHaptic()
            resetParameterToAuto(param)
        }
        .gesture(
            LongPressGesture(minimumDuration: 0.18)
                .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .global))
                .onChanged { state in
                    guard isEnabled else { return }
                    switch state {
                    case .second(true, nil):
                        if scrubbingManualParam != param {
                            beginManualScrub(for: param)
                        }
                    case .second(true, let drag?):
                        if scrubbingManualParam != param {
                            beginManualScrub(for: param)
                        }
                        applyManualScrubDelta(param: param, translationY: userDelta(drag.translation).height)
                    default:
                        break
                    }
                }
                .onEnded { _ in
                    scrubbingManualParam = nil
                    manualDragAnchor = nil
                }
        )
    }

    private func beginManualScrub(for param: ManualParameter) {
        scrubbingManualParam = param
        fireImpactHaptic()
        switch param {
        case .aperture: manualDragAnchor = Double(cam.currentAperture)
        case .shutter: manualDragAnchor = log2(max(1e-5, cam.shutterSeconds))
        case .iso: manualDragAnchor = log2(max(1.0, Double(cam.isoValue)))
        case .whiteBalance: manualDragAnchor = Double(cam.wbKelvin)
        case .focus: manualDragAnchor = Double(cam.focusLensPosition)
        }
    }

    private func applyManualScrubDelta(param: ManualParameter, translationY: CGFloat) {
        let delta = -Double(translationY)
        let anchor = manualDragAnchor ?? 0
        switch param {
        case .aperture:
            guard cam.isVariableApertureSupported else { return }
            let next = Float(anchor + delta / 95.0)
            cam.currentAperture = (max(1.4, min(4.0, next)) * 100).rounded() / 100
        case .shutter:
            cam.setManualShutter(pow(2.0, anchor + delta / 40.0))
        case .iso:
            cam.setManualISO(Float(pow(2.0, anchor + delta / 50.0)))
        case .whiteBalance:
            cam.setManualWhiteBalance(kelvin: Float(anchor + delta * 20.0))
        case .focus:
            cam.setManualFocusPosition(Float(anchor + delta / 190.0))
        }
    }

    private func resetParameterToAuto(_ param: ManualParameter) {
        switch param {
        case .aperture: break
        case .shutter, .iso:
            cam.resetAutoExposure()
            cam.showToast(settings.tr("快門 / ISO AUTO", "Exposure AUTO"))
        case .whiteBalance:
            cam.resetAutoWhiteBalance()
            cam.showToast(settings.tr("白平衡 AUTO", "WB AUTO"))
        case .focus:
            cam.resetAutoFocus()
            cam.showToast(settings.tr("自動對焦 AF", "Auto Focus"))
        }
    }

    // MARK: - 5. 拍照 / 錄影切換器 + 前後鏡頭切換鈕
    private var modeAndFlipCameraRow: some View {
        HStack(spacing: 10) {
            // 短按：在「快捷功能列」與「光學參數列」之間切換；長按：隱藏所有控制列
            Image(systemName: controlBarPage == 0 ? "camera.aperture" : "slider.horizontal.3")
                .symbolRenderingMode(.monochrome)
                .font(.system(size: 13, weight: .semibold))
                .rotationEffect(.degrees(cam.uiRotationDegrees))
                .frame(width: 32, height: 32)
                .background(.ultraThinMaterial)
                .foregroundColor(.primary)
                .clipShape(Circle())
                .overlay(
                    Circle().stroke(Color.primary.opacity(0.18), lineWidth: 0.6)
                )
                .contentShape(Circle())
                .onTapGesture {
                    fireTickHaptic()
                    withAnimation(.easeInOut(duration: 0.18)) {
                        controlBarPage = (controlBarPage == 0) ? 1 : 0
                        barsHidden = false
                        if isControlsHidden { isControlsHidden = false }
                    }
                    cam.showToast(controlBarPage == 0
                        ? settings.tr("快捷功能列", "Quick Bar")
                        : settings.tr("光圈 / 快門 / ISO 列", "Exposure Bar"))
                }
                .onLongPressGesture(minimumDuration: 0.4) {
                    fireImpactHaptic()
                    withAnimation(.easeInOut(duration: 0.2)) {
                        barsHidden.toggle()
                    }
                    cam.showToast(barsHidden
                        ? settings.tr("已隱藏快捷／參數列（長按或點切換鈕恢復）", "Bars hidden (long-press or tap to restore)")
                        : settings.tr("已顯示控制列", "Bars shown"))
                }
                .accessibilityAddTraits(.isButton)
                .accessibilityLabel(settings.tr("切換控制列（長按隱藏／顯示）", "Switch Control Bar (long-press to hide/show)"))

            quickFocalButton

            HStack(spacing: 4) {
                ForEach(CameraCaptureMode.allCases) { mode in
                    let selected = (cam.captureMode == mode)
                    Button {
                        fireTickHaptic()
                        syncSettingsToEngine()
                        cam.setCaptureMode(mode, lang: settings.language)
                    } label: {
                        Text(mode.title(lang: settings.language))
                            .font(.system(size: 11, weight: .bold))
                            .fixedSize()
                            .rotationEffect(.degrees(cam.uiRotationDegrees))
                            .padding(.horizontal, 14)
                            .padding(.vertical, isUISideways ? 10 : 6)
                            .background(selected ? (mode == .video ? Color.red : Color.yellow) : Color.clear)
                            .foregroundColor(selected ? (mode == .video ? .white : .black) : .primary.opacity(0.75))
                            .clipShape(Capsule())
                    }
                }
            }
            .padding(3)
            .background(.ultraThinMaterial)
            .clipShape(Capsule())
            .overlay(
                Capsule().stroke(Color.primary.opacity(0.18), lineWidth: 0.6)
            )

            quickFPSButton

            Button {
                fireTickHaptic()
                cam.toggleFrontBackCamera()
            } label: {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .symbolRenderingMode(.monochrome)
                    .font(.system(size: 13, weight: .semibold))
                    .rotationEffect(.degrees(cam.uiRotationDegrees))
                    .frame(width: 32, height: 32)
                    .background(.ultraThinMaterial)
                    .foregroundColor(cam.isUsingFrontCamera ? accent : .primary)
                    .clipShape(Circle())
                    .overlay(
                        Circle().stroke(Color.primary.opacity(0.18), lineWidth: 0.6)
                    )
            }
            .disabled(!cam.hasFrontCamera)
            .opacity(cam.hasFrontCamera ? 1.0 : 0.35)
        }
    }

    /// 快速切換焦段（點一下依序循環預設焦段），位置與右側的影片幀率鈕左右對稱
    private var quickFocalButton: some View {
        Button {
            fireTickHaptic()
            cam.cycleNextFocalPreset()
        } label: {
            VStack(spacing: 0) {
                Text("\(Int(cam.currentEquivalentMM.rounded()))")
                    .font(.system(size: 12, weight: .heavy, design: .monospaced))
                Text("mm")
                    .font(.system(size: 7, weight: .bold))
                    .opacity(0.7)
            }
            .fixedSize()
            .rotationEffect(.degrees(cam.uiRotationDegrees))
            .frame(width: 32, height: 32)
            .background(.ultraThinMaterial)
            .foregroundColor(.primary)
            .clipShape(Circle())
            .overlay(Circle().stroke(Color.primary.opacity(0.18), lineWidth: 0.6))
        }
        .accessibilityLabel(settings.tr("切換焦段", "Switch Focal Length"))
    }

    /// 影片模式專用：快速切換幀率（點一下依序循環），不受目前顯示哪一排控制列影響
    @ViewBuilder
    private var quickFPSButton: some View {
        if cam.captureMode == .video {
            Button {
                guard !cam.isRecordingVideo else { return }
                fireTickHaptic()
                let all = VideoFPSOption.allCases
                if let idx = all.firstIndex(of: settings.videoFPS) {
                    let next = all[(idx + 1) % all.count]
                    settings.videoFPS = next
                    cam.activeVideoFPS = next
                    cam.reconfigureSessionForActiveMode()
                    cam.showToast("\(next.rawValue) fps")
                }
            } label: {
                VStack(spacing: 0) {
                    Text("\(settings.videoFPS.rawValue)")
                        .font(.system(size: 12, weight: .heavy, design: .monospaced))
                    Text("fps")
                        .font(.system(size: 7, weight: .bold))
                        .opacity(0.7)
                }
                .fixedSize()
                .rotationEffect(.degrees(cam.uiRotationDegrees))
                .frame(width: 32, height: 32)
                .background(.ultraThinMaterial)
                .foregroundColor(settings.videoFPS != .fps30 ? accent : .primary)
                .clipShape(Circle())
                .overlay(Circle().stroke(Color.primary.opacity(0.18), lineWidth: 0.6))
            }
            .accessibilityLabel(settings.tr("切換幀率", "Switch Frame Rate"))
        } else {
            Color.clear.frame(width: 32, height: 32)
        }
    }

    // MARK: - 6. 主快門列 (左下單一相片集按鈕 · 中央快門 · 右下 LUT 圓鈕)
    private var shutterRow: some View {
        HStack {
            // 左下角：單一「相片集」入口
            Button {
                fireTickHaptic()
                showGallerySheet = true
            } label: {
                if let latest = cam.lastCapturedPhoto {
                    ZStack(alignment: .bottom) {
                        Image(uiImage: latest.previewImage)
                            .resizable()
                            .scaledToFill()
                            .frame(width: 46, height: 46)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(Color.white.opacity(0.45), lineWidth: 1)
                            )

                        Text(latest.formatLabel)
                            .font(.system(size: 8, weight: .heavy, design: .monospaced))
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color.black.opacity(0.78))
                            .foregroundColor(.yellow)
                            .clipShape(Capsule())
                            .padding(.bottom, 2)
                    }
                } else {
                    Image(systemName: "photo.on.rectangle")
                        .symbolRenderingMode(.monochrome)
                        .font(.system(size: 16, weight: .medium))
                        .frame(width: 46, height: 46)
                        .background(.ultraThinMaterial)
                        .foregroundColor(.primary)
                        .clipShape(Circle())
                        .overlay(
                            Circle().stroke(Color.primary.opacity(0.18), lineWidth: 0.6)
                        )
                }
            }
            .disabled(cam.isRecordingVideo)
            .opacity(cam.isRecordingVideo ? 0.35 : 1.0)
            .rotationEffect(.degrees(cam.uiRotationDegrees))
            .frame(width: 72, alignment: .leading)

            Spacer()

            // 中央快門 / 錄影按鈕
            Button {
                fireImpactHaptic()
                syncSettingsToEngine()
                cam.triggerPrimaryAction(lang: settings.language)
            } label: {
                ZStack {
                    Circle()
                        .strokeBorder(shutterRingColor, lineWidth: 4)
                        .frame(width: 74, height: 74)

                    if cam.captureMode == .video {
                        if cam.isRecordingVideo {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.red)
                                .frame(width: 28, height: 28)
                        } else {
                            Circle()
                                .fill(Color.red)
                                .frame(width: 58, height: 58)
                        }
                    } else if cam.countdownRemaining > 0 {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.red)
                            .frame(width: 28, height: 28)
                    } else {
                        Circle()
                            .fill(cam.isCapturing ? Color.gray : Color.primary.opacity(0.92))
                            .frame(width: 60, height: 60)
                    }
                }
            }
            .disabled(cam.isCapturing)

            Spacer()

            // 右下角：LUT 按鈕
            bottomRightLUTButton
                .rotationEffect(.degrees(cam.uiRotationDegrees))
                .frame(width: 72, alignment: .trailing)
        }
    }

    private var bottomRightLUTButton: some View {
        let isDngLocked = cam.isPureDNGNoFilterLocked
        let hasLUT = !isDngLocked && (cam.selectedLUT != nil)
        let isActive = !isDngLocked && (hasLUT || showFilterMenu)

        return VStack(spacing: 1) {
            Image(systemName: isDngLocked ? "lock" : "camera.filters")
                .symbolRenderingMode(.monochrome)
                .font(.system(size: 13, weight: .medium))
            Text(isDngLocked ? "RAW" : (hasLUT ? cam.localizedLUTName(cam.selectedLUT, lang: settings.language) : "LUT"))
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .lineLimit(1)
        }
        .frame(width: 46, height: 46)
        .background {
            if isScrubbingLUTIntensity {
                Circle().fill(Color.yellow)
            } else if isActive {
                Circle().fill(.ultraThinMaterial).overlay(Circle().fill(Color.yellow.opacity(0.22)))
            } else {
                Circle().fill(.ultraThinMaterial)
            }
        }
        .foregroundColor(
            isScrubbingLUTIntensity
                ? .black
                : (isDngLocked ? .primary.opacity(0.45) : (isActive ? accent : .primary))
        )
        .clipShape(Circle())
        .overlay(
            Circle().stroke(isActive ? Color.yellow.opacity(0.5) : Color.primary.opacity(0.18), lineWidth: 0.7)
        )
        .contentShape(Circle())
        .onTapGesture {
            fireTickHaptic()
            if isDngLocked {
                showFilterMenu = false
                cam.showToast(settings.tr(
                    "純 DNG 模式固定無濾鏡原圖（切回 JPG 或 R+J 即可套用濾鏡）",
                    "Pure DNG records ungraded RAW (switch to JPG or R+J for LUTs)"
                ))
                return
            }
            withAnimation(.easeInOut(duration: 0.18)) {
                if isControlsHidden { isControlsHidden = false }
                showFilterMenu.toggle()
            }
        }
        .gesture(
            LongPressGesture(minimumDuration: 0.18)
                .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .global))
                .onChanged { value in
                    guard !isDngLocked else { return }
                    switch value {
                    case .second(true, nil):
                        if !isScrubbingLUTIntensity {
                            isScrubbingLUTIntensity = true
                            cam.isScrubbingLUTIntensityActive = true
                            lutDragAnchor = cam.lutIntensity
                            lutSwipeAxisHorizontal = nil
                            fireImpactHaptic()
                        }
                    case .second(true, let drag?):
                        if !isScrubbingLUTIntensity {
                            isScrubbingLUTIntensity = true
                            cam.isScrubbingLUTIntensityActive = true
                            lutDragAnchor = cam.lutIntensity
                            lutSwipeAxisHorizontal = nil
                        }
                        // 橫拿時手勢方向跟著 UI 轉：左右＝切換濾鏡、上下＝強度，皆以使用者眼中的方向為準
                        let u = userDelta(drag.translation)
                        let dx = u.width
                        let dy = u.height

                        // 先鎖定方向（約 12pt 後決定）：左右＝快速切換濾鏡、上下＝調整強度
                        if lutSwipeAxisHorizontal == nil, max(abs(dx), abs(dy)) > 12 {
                            let horizontal = abs(dx) > abs(dy)
                            lutSwipeAxisHorizontal = horizontal
                            if horizontal {
                                lutSwipeStartIdx = currentRingIndex
                                lutSwipeConsumed = 0
                            } else {
                                lutSwipeLockY = dy
                                lutDragAnchor = cam.lutIntensity
                            }
                        }

                        if lutSwipeAxisHorizontal == true {
                            // 與濾鏡轉盤相同：手指往左滑＝下一個；每 40pt 一格，環狀循環（含原圖）
                            let ring = circularLUTRing
                            let count = max(1, ring.count)
                            let start = lutSwipeStartIdx ?? currentRingIndex
                            let steps = Int(((-dx) / 40.0).rounded())
                            if steps != lutSwipeConsumed {
                                lutSwipeConsumed = steps
                                let target = ((start + steps) % count + count) % count
                                cam.selectedLUT = ring[target]
                                fireTickHaptic()
                            }
                        } else if lutSwipeAxisHorizontal == false, cam.selectedLUT != nil {
                            let delta = Float(-(dy - lutSwipeLockY) / 145.0)
                            cam.lutIntensity = max(0.0, min(1.0, (lutDragAnchor ?? 1.0) + delta))
                        }
                    default:
                        break
                    }
                }
                .onEnded { _ in
                    isScrubbingLUTIntensity = false
                    cam.isScrubbingLUTIntensityActive = false
                    lutDragAnchor = nil
                    lutSwipeAxisHorizontal = nil
                    lutSwipeStartIdx = nil
                    lutSwipeConsumed = 0
                    cam.persistCurrentCameraStateIfEnabled()
                }
        )
    }

    private var shutterRingColor: Color {
        let base: Color = (effScheme == .dark) ? .white : .primary
        if cam.captureMode == .video { return base }
        return cam.saveFormat == .jpeg ? base : accent
    }

    /// 固定取景框（座標為取景層本身的座標）。
    /// 影片：9:16 框置中並略往上移；拍照：獨立寬度（左右各留 photoHorizontalInset），高度為寬度 × 4/3。
    private func fixedViewfinderBox(container: CGSize, vfOffsetY: CGFloat) -> CGRect {
        let vfVideoShrink: CGFloat = 110
        let vfVideoOffsetY: CGFloat = -24
        let videoBase = calculateActiveCropRect(in: container, portraitRatio: 9.0 / 16.0)
        let videoH = max(200, videoBase.height - vfVideoShrink)
        let videoW = videoH * 9.0 / 16.0

        if cam.captureMode != .photo {
            return CGRect(
                x: (container.width - videoW) / 2.0,
                y: (container.height - videoH) / 2.0 + vfVideoOffsetY,
                width: videoW,
                height: videoH
            )
        }

        // 拍照模式獨立寬度：預設左右各留 12pt（設為 0 即滿版；若希望橫向資訊欄完全不壓到 4:3 畫面可改為 28）
        let photoHorizontalInset: CGFloat = 12
        let photoW = max(200, container.width - photoHorizontalInset * 2.0)
        let photoH = photoW * 4.0 / 3.0
        return CGRect(
            x: (container.width - photoW) / 2.0,
            y: (container.height - photoH) / 2.0 + vfOffsetY,
            width: photoW,
            height: photoH
        )
    }

    // MARK: - 座標輔助
    private func calculateActiveCropRect(in container: CGSize, portraitRatio: CGFloat) -> CGRect {
        guard container.width > 0, container.height > 0 else { return .zero }
        let containerRatio = container.width / container.height
        let width: CGFloat
        let height: CGFloat
        if containerRatio > portraitRatio {
            height = container.height
            width = height * portraitRatio
        } else {
            width = container.width
            height = width / portraitRatio
        }
        return CGRect(
            x: (container.width - width) / 2.0,
            y: (container.height - height) / 2.0,
            width: width,
            height: height
        )
    }

    private func handleTapToFocus(at location: CGPoint, in cropFrame: CGRect, lock: Bool = false) {
        guard cropFrame.width > 0, cropFrame.height > 0 else { return }
        let rawNormX = (location.x - cropFrame.minX) / cropFrame.width
        let rawNormY = (location.y - cropFrame.minY) / cropFrame.height
        // 若開啟「同畫面焦段框線 (旁軸模式)」，螢幕本身就是 1.0x 原生廣角視野，因此將點擊位置換算至焦段裁切框座標後再交由引擎處理
        let normX: CGFloat
        let normY: CGFloat
        if settings.showFocalFramelineInPlace {
            let z = cam.currentCropZoomFactor
            normX = 0.5 + (rawNormX - 0.5) * z
            normY = 0.5 + (rawNormY - 0.5) * z
        } else {
            normX = rawNormX
            normY = rawNormY
        }
        cam.focus(at: CGPoint(x: normX, y: normY), lockAEAF: lock)

        focusPoint = location
        withAnimation(.easeOut(duration: 0.15)) {
            showFocusBox = true
        }
        let waitNs: UInt64 = lock ? 2_200_000_000 : 1_200_000_000
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: waitNs)
            if !isDraggingViewfinderEV {
                withAnimation(.easeOut(duration: 0.25)) {
                    showFocusBox = false
                }
            }
        }
    }

    private func formattedManualValue(for param: ManualParameter) -> String {
        switch param {
        case .aperture: return String(format: "f/%.2f", cam.currentAperture)
        case .shutter: return CameraEngine.formatShutter(cam.shutterSeconds)
        case .iso: return "ISO \(Int(cam.isoValue.rounded()))"
        case .whiteBalance: return "\(Int(cam.wbKelvin.rounded()))K"
        case .focus: return String(format: "MF %.2f", cam.focusLensPosition)
        }
    }
}

// MARK: - 子元件
private struct UIRotationKey: EnvironmentKey {
    static let defaultValue: Double = 0
}

private extension EnvironmentValues {
    var uiRotation: Double {
        get { self[UIRotationKey.self] }
        set { self[UIRotationKey.self] = newValue }
    }
}

/// 將子視圖旋轉 ±90° 時同步交換版面佔用的寬與高，避免動態寬度元件被裁切或錯位
private struct RotatedBoxLayout: Layout {
    let isSideways: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let first = subviews.first else { return .zero }
        let childProposal = isSideways
            ? ProposedViewSize(width: proposal.height, height: proposal.width)
            : proposal
        let measured = first.sizeThatFits(childProposal)
        return isSideways ? CGSize(width: measured.height, height: measured.width) : measured
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let first = subviews.first else { return }
        let childProposal = isSideways
            ? ProposedViewSize(width: bounds.height, height: bounds.width)
            : ProposedViewSize(width: bounds.width, height: bounds.height)
        first.place(
            at: CGPoint(x: bounds.midX, y: bounds.midY),
            anchor: .center,
            proposal: childProposal
        )
    }
}

private struct GlassCapsuleItem: View {
    let icon: String?
    let label: String?
    let isHighlighted: Bool
    let action: () -> Void
    @Environment(\.uiRotation) private var uiRotation
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Button(action: action) {
            HStack(spacing: 3) {
                if let icon {
                    Image(systemName: icon)
                        .symbolRenderingMode(.monochrome)
                        .font(.system(size: 12, weight: .medium))
                }
                if let label {
                    Text(label)
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                }
            }
            .fixedSize()
            .rotationEffect(.degrees(uiRotation))
            .padding(.horizontal, 11)
            .padding(.vertical, abs(uiRotation) > 45 ? 12 : 7)
            .background(isHighlighted ? Color.yellow.opacity(0.24) : Color.clear)
            .foregroundColor(isHighlighted ? Color.zscAccent(colorScheme) : .primary)
            .clipShape(Capsule())
        }
    }
}

private struct FocusSunReticle: View {
    let evBias: Float
    let isLocked: Bool

    var body: some View {
        HStack(spacing: 10) {
            Rectangle()
                .stroke(Color.yellow, lineWidth: isLocked ? 2.2 : 1.5)
                .frame(width: 72, height: 72)
                .overlay(
                    Group {
                        if isLocked {
                            Image(systemName: "lock")
                                .symbolRenderingMode(.monochrome)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(.yellow)
                                .padding(4)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        }
                    }
                )

            ZStack {
                Capsule()
                    .fill(Color.yellow.opacity(0.35))
                    .frame(width: 2, height: 72)

                Image(systemName: "sun.max")
                    .symbolRenderingMode(.monochrome)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.yellow)
                    .padding(3)
                    .background(Color.black.opacity(0.45))
                    .clipShape(Circle())
                    .offset(y: CGFloat(-evBias / 2.0) * 30.0)
            }
        }
    }
}

private struct GridOverlayShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let w = rect.width
        let h = rect.height
        for i in 1...2 {
            let x = w * CGFloat(i) / 3.0
            p.move(to: CGPoint(x: x, y: 0))
            p.addLine(to: CGPoint(x: x, y: h))

            let y = h * CGFloat(i) / 3.0
            p.move(to: CGPoint(x: 0, y: y))
            p.addLine(to: CGPoint(x: w, y: y))
        }
        return p
    }
}

// MARK: - 即時亮度直方圖迷你膠囊
private struct LiveHistogramBadge: View {
    let bins: [Float]
    let hasClipping: Bool

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Canvas { ctx, size in
                guard bins.count > 1 else { return }
                let stepX = size.width / CGFloat(bins.count - 1)
                var fillPath = Path()
                fillPath.move(to: CGPoint(x: 0, y: size.height))
                for (i, val) in bins.enumerated() {
                    let x = CGFloat(i) * stepX
                    let y = size.height * (1.0 - CGFloat(max(0.02, min(1.0, val))))
                    fillPath.addLine(to: CGPoint(x: x, y: y))
                }
                fillPath.addLine(to: CGPoint(x: size.width, y: size.height))
                fillPath.closeSubpath()

                ctx.fill(
                    fillPath,
                    with: .linearGradient(
                        Gradient(colors: [Color.primary.opacity(0.62), Color.primary.opacity(0.14)]),
                        startPoint: CGPoint(x: 0, y: 0),
                        endPoint: CGPoint(x: 0, y: size.height)
                    )
                )

                var strokePath = Path()
                for (i, val) in bins.enumerated() {
                    let x = CGFloat(i) * stepX
                    let y = size.height * (1.0 - CGFloat(max(0.02, min(1.0, val))))
                    if i == 0 { strokePath.move(to: CGPoint(x: x, y: y)) }
                    else { strokePath.addLine(to: CGPoint(x: x, y: y)) }
                }
                ctx.stroke(strokePath, with: .color(Color.primary.opacity(0.88)), lineWidth: 1.0)
            }
            .frame(width: 72, height: 24)
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(.ultraThinMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(hasClipping ? Color.red.opacity(0.7) : Color.primary.opacity(0.18), lineWidth: 0.6)
            )

            if hasClipping {
                Circle()
                    .fill(Color.red)
                    .frame(width: 5, height: 5)
                    .padding(4)
            }
        }
    }
}

// MARK: - 電子水平儀 (對準 ±0.85° 自動轉為琥珀綠高亮)
private struct ElectronicHorizonLevelView: View {
    let tiltDegrees: Double
    let isLevel: Bool

    var body: some View {
        let lineColor: Color = isLevel ? .green : .white.opacity(0.55)
        return ZStack {
            HStack(spacing: 84) {
                Rectangle()
                    .fill(lineColor)
                    .frame(width: 14, height: isLevel ? 1.6 : 1.0)
                Rectangle()
                    .fill(lineColor)
                    .frame(width: 14, height: isLevel ? 1.6 : 1.0)
            }

            Rectangle()
                .fill(isLevel ? Color.green : Color.yellow.opacity(0.85))
                .frame(width: 56, height: isLevel ? 1.8 : 1.1)
                .rotationEffect(.degrees(-tiltDegrees))
        }
        .opacity(isLevel ? 0.88 : 0.75)
    }
}

// MARK: - 旁軸相機式「同畫面焦段裁切框線」覆蓋層 (Leica / Ricoh Framelines)
private struct RangefinderFramelineOverlay: View {
    let zoomFactor: CGFloat
    let focalLabel: String

    var body: some View {
        GeometryReader { geo in
            let safeZ = max(1.01, zoomFactor)
            let innerW = geo.size.width / safeZ
            let innerH = geo.size.height / safeZ
            let innerRect = CGRect(
                x: (geo.size.width - innerW) * 0.5,
                y: (geo.size.height - innerH) * 0.5,
                width: innerW,
                height: innerH
            )

            ZStack(alignment: .topLeading) {
                // 框外半透明遮罩，保留框外環境視野以利街拍預判構圖
                Path { path in
                    path.addRect(CGRect(origin: .zero, size: geo.size))
                    path.addRect(innerRect)
                }
                .fill(Color.black.opacity(0.38), style: FillStyle(eoFill: true))

                // 精準金色旁軸裁切框
                Rectangle()
                    .stroke(Color.yellow.opacity(0.88), lineWidth: 1.2)
                    .frame(width: innerW, height: innerH)
                    .position(x: innerRect.midX, y: innerRect.midY)

                Text(focalLabel)
                    .font(.system(size: 9, weight: .heavy, design: .monospaced))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(Color.yellow)
                    .foregroundColor(.black)
                    .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
                    .position(x: innerRect.minX + 22, y: max(12, innerRect.minY - 9))
            }
        }
    }
}