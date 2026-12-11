import SwiftUI
import Photos
import PhotosUI
import UIKit

enum GalleryFilterOption: String, CaseIterable, Identifiable {
    case all
    case raw
    case jpg
    case imported

    var id: String { rawValue }

    func title(lang: AppLanguage) -> String {
        switch self {
        case .all: return lang == .zhHant ? "全部" : "All"
        case .raw: return "RAW"
        case .jpg: return "JPG"
        case .imported: return lang == .zhHant ? "匯入照片" : "Imported"
        }
    }

    func matches(_ item: CapturedPhotoSummary) -> Bool {
        switch self {
        case .all:
            return true
        case .raw:
            return !item.isVideo && (item.isTrueRaw || item.formatLabel == "DNG" || item.formatLabel == "RAW")
        case .jpg:
            return !item.isVideo && !item.isImportedFromAlbum && !item.isTrueRaw && item.formatLabel != "DNG"
        case .imported:
            return item.isImportedFromAlbum
        }
    }
}

struct PhotoGalleryView: View {
    @Environment(\.colorScheme) private var colorScheme
    /// 全 App 共用外觀（dark 預設 / light / system）
    @AppStorage(ZSCAppearance.storageKey) private var appearanceRaw: String = "dark"
    private var effScheme: ColorScheme { ZSCAppearance.scheme(for: appearanceRaw) ?? colorScheme }
    private var accent: Color { Color.zscAccent(effScheme) }

    @ObservedObject var cam: CameraEngine
    @ObservedObject var settings: AppSettingsStore
    var onUserClose: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss

    @State private var selectedFilter: GalleryFilterOption = .all
    @State private var isSelectionMode = false
    @State private var selectedIDs: Set<UUID> = []
    @State private var activePagerTargetID: UUID? = nil

    @State private var albumPickerItems: [PhotosPickerItem] = []
    @State private var showAlbumPicker = false
    @State private var showDeniedAlert = false
    @State private var showBatchDeleteDialog = false
    @State private var batchSharePayload: ShareSheetPayload? = nil
    @State private var isPreparingBatchShare = false

    private let columns = [
        GridItem(.flexible(), spacing: 4),
        GridItem(.flexible(), spacing: 4),
        GridItem(.flexible(), spacing: 4)
    ]

    private var filteredItems: [CapturedPhotoSummary] {
        cam.galleryItems.filter { selectedFilter.matches($0) }
    }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                ZSCPalette.background(effScheme).ignoresSafeArea()

                VStack(spacing: 8) {
                    // 1. 快速篩選膠囊列 (全部 / RAW / JPG / 匯入照片)
                    filterCapsuleStrip
                        .padding(.horizontal, 12)
                        .padding(.top, 6)

                    // 2. 零重複空間持久化授權提示橫幅（當尚未授予相簿讀取權限時提醒使用者）
                    if settings.photoPermission != .authorized && settings.photoPermission != .limited {
                        zeroCopyPersistenceBanner
                            .padding(.horizontal, 12)
                    }

                    // 3. 網格內容
                    if filteredItems.isEmpty {
                        Spacer()
                        emptyGalleryPlaceholder
                        Spacer()
                    } else {
                        ScrollView {
                            LazyVGrid(columns: columns, spacing: 4) {
                                ForEach(filteredItems) { item in
                                    Button {
                                        if isSelectionMode {
                                            toggleSelection(item.id)
                                        } else {
                                            activePagerTargetID = item.id
                                        }
                                    } label: {
                                        galleryGridCell(item)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                            .padding(6)
                            .padding(.bottom, isSelectionMode ? 76 : 12)
                        }
                    }
                }

                // 4. 多選模式底部批次工具列 (批次分享 / 批次移除)
                if isSelectionMode {
                    batchSelectionBottomBar
                        .padding(.horizontal, 16)
                        .padding(.bottom, 12)
                        .transition(AnyTransition.opacity.combined(with: .move(edge: .bottom)))
                }
            }
            .navigationTitle(
                isSelectionMode
                    ? settings.tr("已選取 \(selectedIDs.count) 項", "\(selectedIDs.count) Selected")
                    : settings.tr("相片集", "Gallery")
            )
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    if isSelectionMode {
                        Button(
                            selectedIDs.count == filteredItems.count && !filteredItems.isEmpty
                                ? settings.tr("取消全選", "Deselect All")
                                : settings.tr("全選", "Select All")
                        ) {
                            if selectedIDs.count == filteredItems.count {
                                selectedIDs.removeAll()
                            } else {
                                selectedIDs = Set(filteredItems.map(\.id))
                            }
                        }
                        .foregroundColor(accent)
                    } else {
                        Button(settings.tr("返回相機", "Camera")) {
                            onUserClose?()
                            dismiss()
                        }
                        .foregroundColor(.primary)
                    }
                }

                ToolbarItem(placement: .navigationBarTrailing) {
                    // 單一工具列項目 + 固定結構：「多選」永遠存在，空相簿時寬度收成 0，
                    // 既不會預留空位，也不會在第一次加入相片時改變工具列結構
                    let isEmptyGallery = cam.galleryItems.isEmpty
                    HStack(spacing: isEmptyGallery ? 0 : 14) {
                        Button(isSelectionMode ? settings.tr("完成", "Done") : settings.tr("多選", "Select")) {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                isSelectionMode.toggle()
                                if !isSelectionMode {
                                    selectedIDs.removeAll()
                                }
                            }
                        }
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(isSelectionMode ? accent : .primary)
                        .fixedSize()
                        .frame(width: isEmptyGallery ? 0 : nil)
                        .clipped()
                        .opacity(isEmptyGallery ? 0 : 1)
                        .allowsHitTesting(!isEmptyGallery)
                        .accessibilityHidden(isEmptyGallery)

                        if !isSelectionMode {
                            addAlbumPhotoToolbarControl
                        }
                    }
                }
            }
            .navigationDestination(isPresented: Binding(
                get: { activePagerTargetID != nil },
                set: { if !$0 { activePagerTargetID = nil } }
            )) {
                if let startID = activePagerTargetID {
                    GalleryPagerZoomView(
                        itemsSnapshot: filteredItems,
                        initialID: startID,
                        cam: cam,
                        settings: settings
                    )
                    .preferredColorScheme(.dark)
                }
            }
            .photosPicker(
                isPresented: $showAlbumPicker,
                selection: $albumPickerItems,
                maxSelectionCount: 8,
                matching: .images
            )
            .onAppear {
                settings.refreshAllPermissions()
                cam.hydratePersistedGalleryFromPhotoKit()
            }
            .task(id: albumPickerItems) {
                guard !albumPickerItems.isEmpty else { return }
                for pickerItem in albumPickerItems {
                    if let data = try? await pickerItem.loadTransferable(type: Data.self) {
                        cam.importLibraryPhotoToGallery(
                            data: data,
                            assetIdentifier: pickerItem.itemIdentifier,
                            lang: settings.language
                        )
                    }
                }
                albumPickerItems = []
            }
            .confirmationDialog(
                settings.tr("移除已選取的 \(selectedIDs.count) 張相片", "Remove \(selectedIDs.count) Selected Items"),
                isPresented: $showBatchDeleteDialog,
                titleVisibility: .visible
            ) {
                Button(settings.tr("僅從 App 清單移除（保留系統相簿原檔）", "Remove from App List Only")) {
                    let targets = cam.galleryItems.filter { selectedIDs.contains($0.id) }
                    cam.removeGalleryItems(targets, deleteFromSystemPhotos: false)
                    selectedIDs.removeAll()
                    isSelectionMode = false
                }
                Button(settings.tr("同時從 iPhone 系統相簿刪除", "Also Delete from iOS Photos"), role: .destructive) {
                    let targets = cam.galleryItems.filter { selectedIDs.contains($0.id) }
                    cam.removeGalleryItems(targets, deleteFromSystemPhotos: true)
                    selectedIDs.removeAll()
                    isSelectionMode = false
                }
                Button(settings.tr("取消", "Cancel"), role: .cancel) {}
            }
            .sheet(item: $batchSharePayload, onDismiss: {
                cleanupTempShareFiles()
            }) { payload in
                ActivityShareSheet(items: payload.items)
                    .ignoresSafeArea()
            }
            .alert(settings.tr("需要相簿讀取權限", "Photo Access Required"), isPresented: $showDeniedAlert) {
                Button(settings.tr("取消", "Cancel"), role: .cancel) {}
                Button(settings.tr("前往系統設定", "Open Settings")) {
                    settings.openSystemAppSettings()
                }
            } message: {
                Text(settings.tr(
                    "開啟「相簿讀寫權限」後，重開 App 也能看到你拍的照片，並可加入相簿照片來編輯。照片不會多佔手機空間。",
                    "Allow Photo Library access to keep your shots after restarting the app and to add photos for editing. No extra storage is used."
                ))
            }
        }
    }

    // MARK: - 快速篩選列
    private var filterCapsuleStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(GalleryFilterOption.allCases) { opt in
                    let isSel = (selectedFilter == opt)
                    let count = cam.galleryItems.filter { opt.matches($0) }.count
                    Button {
                        withAnimation(.easeOut(duration: 0.16)) {
                            selectedFilter = opt
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Text(opt.title(lang: settings.language))
                                .font(.system(size: 12, weight: .bold))
                            Text("\(count)")
                                .font(.system(size: 10, weight: .heavy, design: .monospaced))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(isSel ? Color.black.opacity(0.18) : Color.primary.opacity(0.14))
                                .clipShape(Capsule())
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(isSel ? Color.yellow : Color.primary.opacity(0.1))
                        .foregroundColor(isSel ? .black : .primary)
                        .clipShape(Capsule())
                    }
                }
            }
        }
    }

    private var zeroCopyPersistenceBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "externaldrive.badge.checkmark")
                .symbolRenderingMode(.monochrome)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(accent)

            Text(settings.tr(
                "允許相簿存取，重開 App 後仍能看到拍過的照片（不會多佔空間）",
                "Allow Photo access to keep your shots after restarting (no extra storage)."
            ))
            .font(.system(size: 10.5))
            .foregroundColor(.primary.opacity(0.86))
            .lineLimit(2)

            Spacer(minLength: 4)

            Button {
                if settings.photoPermission == .notDetermined {
                    Task { @MainActor in
                        _ = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
                        settings.refreshAllPermissions()
                        cam.hydratePersistedGalleryFromPhotoKit()
                    }
                } else {
                    showDeniedAlert = true
                }
            } label: {
                Text(settings.tr("授權", "Allow"))
                    .font(.system(size: 11, weight: .bold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.yellow)
                    .foregroundColor(.black)
                    .clipShape(Capsule())
            }
        }
        .padding(10)
        .background(Color.primary.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var batchSelectionBottomBar: some View {
        HStack(spacing: 14) {
            Button {
                shareSelectedBatch()
            } label: {
                HStack(spacing: 6) {
                    if isPreparingBatchShare {
                        ProgressView().tint(.black)
                    } else {
                        Image(systemName: "square.and.arrow.up")
                            .symbolRenderingMode(.monochrome)
                    }
                    Text(settings.tr("分享 (\(selectedIDs.count))", "Share (\(selectedIDs.count))"))
                        .fontWeight(.bold)
                }
                .font(.system(size: 13))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
                .background(selectedIDs.isEmpty ? Color.primary.opacity(0.12) : Color.yellow)
                .foregroundColor(selectedIDs.isEmpty ? .secondary : .black)
                .clipShape(Capsule())
            }
            .disabled(selectedIDs.isEmpty || isPreparingBatchShare)

            Button(role: .destructive) {
                showBatchDeleteDialog = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "trash")
                        .symbolRenderingMode(.monochrome)
                    Text(settings.tr("移除 (\(selectedIDs.count))", "Remove (\(selectedIDs.count))"))
                        .fontWeight(.bold)
                }
                .font(.system(size: 13))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 11)
                .background(selectedIDs.isEmpty ? Color.primary.opacity(0.12) : Color.red.opacity(0.24))
                .foregroundColor(selectedIDs.isEmpty ? .secondary : .red)
                .clipShape(Capsule())
            }
            .disabled(selectedIDs.isEmpty)
        }
        .padding(8)
        .background(.ultraThinMaterial)
        .clipShape(Capsule())
        .overlay(Capsule().stroke(Color.primary.opacity(0.2), lineWidth: 0.6))
    }

    private func toggleSelection(_ id: UUID) {
        if selectedIDs.contains(id) {
            selectedIDs.remove(id)
        } else {
            selectedIDs.insert(id)
        }
    }

    private func shareSelectedBatch() {
        let targets = cam.galleryItems.filter { selectedIDs.contains($0.id) }
        guard !targets.isEmpty else { return }
        isPreparingBatchShare = true

        Task { @MainActor in
            var shareItems: [Any] = []
            let tmpDir = FileManager.default.temporaryDirectory
            for (idx, item) in targets.enumerated() {
                if let data = await cam.loadFullImageData(for: item) {
                    let ext = (item.formatLabel == "DNG" || item.isTrueRaw) ? "DNG" : "JPG"
                    let url = tmpDir.appendingPathComponent("ZSC_SHARE_\(Int(item.timestamp.timeIntervalSince1970))_\(idx).\(ext)")
                    try? FileManager.default.removeItem(at: url)
                    if (try? data.write(to: url, options: .atomic)) != nil {
                        shareItems.append(url)
                        continue
                    }
                }
                shareItems.append(item.previewImage)
            }
            isPreparingBatchShare = false
            if !shareItems.isEmpty {
                batchSharePayload = ShareSheetPayload(items: shareItems)
            }
        }
    }

    @ViewBuilder
    private var addAlbumPhotoToolbarControl: some View {
        switch settings.photoPermission {
        case .authorized, .limited:
            Button {
                showAlbumPicker = true
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "plus")
                        .symbolRenderingMode(.monochrome)
                    Text(settings.tr("加入", "Add"))
                }
                .font(.system(size: 13, weight: .bold))
                .foregroundColor(accent)
            }

        case .notDetermined:
            Button {
                Task { @MainActor in
                    _ = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
                    settings.refreshAllPermissions()
                    cam.hydratePersistedGalleryFromPhotoKit()
                }
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "lock")
                        .symbolRenderingMode(.monochrome)
                    Text(settings.tr("授權", "Allow"))
                }
                .font(.system(size: 12, weight: .bold))
                .foregroundColor(accent)
            }

        case .denied:
            Button {
                showDeniedAlert = true
            } label: {
                Image(systemName: "plus")
                    .symbolRenderingMode(.monochrome)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(.secondary)
            }
        }
    }

    private var emptyGalleryPlaceholder: some View {
        VStack(spacing: 12) {
            Image(systemName: "photo.on.rectangle")
                .symbolRenderingMode(.monochrome)
                .font(.system(size: 38, weight: .light))
                .foregroundColor(.primary.opacity(0.42))

            Text(
                selectedFilter == .all
                    ? settings.tr("尚無相片", "No Photos Yet")
                    : settings.tr("此分類尚無相片", "No Photos in This Filter")
            )
            .font(.system(size: 15, weight: .semibold))
            .foregroundColor(.primary.opacity(0.85))

            Text(settings.tr(
                "照片只存在系統相簿，App 直接讀取，不會多佔一份空間。",
                "Photos are stored only in iOS Photos and read from there, so no extra space is used."
            ))
            .font(.system(size: 11.5))
            .foregroundColor(.secondary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 36)
        }
    }

    private func galleryGridCell(_ item: CapturedPhotoSummary) -> some View {
        let showLUTTag = !item.isVideo && item.lutName != "OFF" && item.lutName != "RAW" && item.lutName != "原圖"
        let isSelected = selectedIDs.contains(item.id)

        return GeometryReader { geo in
            ZStack(alignment: .bottomLeading) {
                Image(uiImage: item.previewImage)
                    .resizable()
                    .scaledToFill()
                    .frame(width: geo.size.width, height: geo.size.width)
                    .clipped()
                    .opacity(isSelectionMode && !isSelected ? 0.68 : 1.0)

                HStack(spacing: 3) {
                    if item.isVideo {
                        Image(systemName: "video")
                            .symbolRenderingMode(.monochrome)
                            .font(.system(size: 8, weight: .bold))
                    }
                    Text(showLUTTag ? "\(item.formatLabel)·\(item.lutName)" : item.formatLabel)
                        .font(.system(size: 8.5, weight: .heavy, design: .monospaced))
                        .lineLimit(1)
                }
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(Color.black.opacity(0.76))
                .foregroundColor(item.formatLabel == "DNG" ? .orange : .yellow)
                .clipShape(Capsule())
                .padding(5)

                if isSelectionMode {
                    VStack {
                        HStack {
                            Spacer()
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .font(.system(size: 20, weight: .bold))
                                .foregroundColor(isSelected ? .yellow : .white.opacity(0.85))
                                .shadow(color: .black.opacity(0.5), radius: 3)
                                .padding(6)
                        }
                        Spacer()
                    }
                }
            }
        }
        .aspectRatio(1.0, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .stroke(isSelected ? Color.yellow : Color.clear, lineWidth: 2.2)
        )
    }

    fileprivate func cleanupTempShareFiles() {
        let tmp = FileManager.default.temporaryDirectory
        guard let urls = try? FileManager.default.contentsOfDirectory(at: tmp, includingPropertiesForKeys: nil) else { return }
        for url in urls where url.lastPathComponent.hasPrefix("ZSC_SHARE_") {
            try? FileManager.default.removeItem(at: url)
        }
    }
}

// MARK: - 全螢幕放大檢視 + 左右滑動上下張翻頁比對器（移除重複右上資訊鈕，統一整合於下方工具列）
private struct GalleryPagerZoomView: View {
    @State private var pages: [CapturedPhotoSummary]
    @State private var activeID: UUID
    let cam: CameraEngine
    @ObservedObject var settings: AppSettingsStore
    @Environment(\.dismiss) private var dismiss

    @State private var highResCache: [UUID: UIImage] = [:]
    @State private var showOverlayChrome = true
    @State private var showInfoSheet = false
    @State private var frameExportItem: CapturedPhotoSummary? = nil
    @State private var showDeleteDialog = false
    @State private var editorPayload: EditorLaunchPayload? = nil
    @State private var sharePayload: ShareSheetPayload? = nil
    @State private var isLoadingFullAsset = false

    init(
        itemsSnapshot: [CapturedPhotoSummary],
        initialID: UUID,
        cam: CameraEngine,
        settings: AppSettingsStore
    ) {
        _pages = State(initialValue: itemsSnapshot)
        _activeID = State(initialValue: initialID)
        self.cam = cam
        self.settings = settings
    }

    private var currentItem: CapturedPhotoSummary? {
        pages.first(where: { $0.id == activeID }) ?? pages.first
    }

    private var currentPositionText: String {
        guard let idx = pages.firstIndex(where: { $0.id == activeID }) else { return "" }
        return "\(idx + 1) / \(pages.count)"
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            if !pages.isEmpty {
                // 原生分頁 TabView：1x 狀態下左右滑動直接切換上下張快速比對 DNG / JPG；雙指放大後於單張內自由平移！
                TabView(selection: $activeID) {
                    ForEach(pages) { page in
                        ZoomablePhotoScrollView(
                            image: highResCache[page.id] ?? page.previewImage
                        ) {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                showOverlayChrome.toggle()
                            }
                        }
                        .ignoresSafeArea()
                        .tag(page.id)
                        .task {
                            if highResCache[page.id] == nil,
                               let hi = await cam.loadHighResDisplayImage(for: page) {
                                highResCache[page.id] = hi
                            }
                        }
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .ignoresSafeArea()
            }

            if isLoadingFullAsset {
                ProgressView()
                    .tint(.yellow)
                    .padding(16)
                    .background(.ultraThinMaterial)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
            }

            if showOverlayChrome, let active = currentItem {
                VStack {
                    Spacer()

                    bottomFloatingActionToolbar(for: active)
                        .padding(.horizontal, 20)
                        .padding(.bottom, 18)
                }
                .transition(AnyTransition.opacity)
            }
        }
        .navigationTitle(headerBadgeTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(showOverlayChrome ? .visible : .hidden, for: .navigationBar)
        // 右上角僅顯示簡潔張數索引 (如 2 / 8)，不再重複放置資訊按鈕！
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Text(currentPositionText)
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundColor(.white.opacity(0.75))
            }
        }
        .sheet(item: $frameExportItem) { exportItem in
            FrameExportView(item: exportItem, cam: cam, settings: settings)
        }
        .sheet(isPresented: $showInfoSheet) {
            if let active = currentItem {
                GalleryMetadataInfoSheet(summary: active, settings: settings)
                    .presentationDetents([.medium, .large])
                    .preferredColorScheme(.dark)
            }
        }
        .sheet(item: $sharePayload, onDismiss: {
            let tmp = FileManager.default.temporaryDirectory
            if let urls = try? FileManager.default.contentsOfDirectory(at: tmp, includingPropertiesForKeys: nil) {
                for u in urls where u.lastPathComponent.hasPrefix("ZSC_SHARE_") {
                    try? FileManager.default.removeItem(at: u)
                }
            }
        }) { payload in
            ActivityShareSheet(items: payload.items)
                .ignoresSafeArea()
        }
        .confirmationDialog(
            settings.tr("移除此相片", "Remove Photo"),
            isPresented: $showDeleteDialog,
            titleVisibility: .visible
        ) {
            Button(settings.tr("僅從 App 清單移除（保留系統相簿原檔）", "Remove from App List Only")) {
                deleteCurrentPage(alsoFromSystemPhotos: false)
            }
            Button(settings.tr("同時從 iPhone 系統相簿刪除", "Also Delete from iOS Photos"), role: .destructive) {
                deleteCurrentPage(alsoFromSystemPhotos: true)
            }
            Button(settings.tr("取消", "Cancel"), role: .cancel) {}
        }
        .fullScreenCover(item: $editorPayload) { payload in
            PhotoEditorView(
                cam: cam,
                settings: settings,
                initialImage: payload.previewImage,
                initialRawData: payload.rawData,
                onSavedEditedSummary: { newlyEdited in
                    pages.insert(newlyEdited, at: 0)
                    activeID = newlyEdited.id
                }
            )
        }
    }

    private var headerBadgeTitle: String {
        guard let cur = currentItem else { return "" }
        var parts: [String] = [cur.formatLabel]
        if let focal = cur.focalLengthText {
            parts.append(focal)
        }
        if cur.lutName != "OFF" && cur.lutName != "RAW" && cur.lutName != "原圖" {
            parts.append(cur.lutName)
        }
        return parts.joined(separator: " · ")
    }

    private func bottomFloatingActionToolbar(for item: CapturedPhotoSummary) -> some View {
        HStack(spacing: 14) {
            // 1. 原生分享
            Button {
                prepareAndPresentShareSheet(for: item)
            } label: {
                VStack(spacing: 3) {
                    Image(systemName: "square.and.arrow.up")
                        .symbolRenderingMode(.monochrome)
                        .font(.system(size: 16, weight: .semibold))
                    Text(settings.tr("分享", "Share"))
                        .font(.system(size: 10, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .foregroundColor(.white)
            }

            // 2. 暗房編輯（按需串流載入原始 DNG / JPG 資料）
            if !item.isVideo {
                Button {
                    launchEditor(for: item)
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: "slider.horizontal.3")
                            .symbolRenderingMode(.monochrome)
                            .font(.system(size: 16, weight: .semibold))
                        Text(settings.tr("編輯", "Edit"))
                            .font(.system(size: 10, weight: .bold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .background(Color.yellow)
                    .foregroundColor(.black)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }

            // 邊框匯出：加上黑／白邊框與相機資訊、曝光參數、濾鏡、時間、位置，另存到相簿
            if !item.isVideo {
                Button {
                    frameExportItem = item
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: "photo.artframe")
                            .symbolRenderingMode(.monochrome)
                            .font(.system(size: 16, weight: .semibold))
                        Text(settings.tr("邊框", "Frame"))
                            .font(.system(size: 10, weight: .semibold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
                    .foregroundColor(.white)
                }
            }

            // 3. 單一光學與 RAW 驗證資訊入口（不與頂部重複）
            Button {
                showInfoSheet = true
            } label: {
                VStack(spacing: 3) {
                    Image(systemName: "info.circle")
                        .symbolRenderingMode(.monochrome)
                        .font(.system(size: 16, weight: .semibold))
                    Text(settings.tr("資訊", "Info"))
                        .font(.system(size: 10, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .foregroundColor(.white)
            }

            // 4. 移除選項
            Button(role: .destructive) {
                showDeleteDialog = true
            } label: {
                VStack(spacing: 3) {
                    Image(systemName: "trash")
                        .symbolRenderingMode(.monochrome)
                        .font(.system(size: 16, weight: .semibold))
                    Text(settings.tr("移除", "Remove"))
                        .font(.system(size: 10, weight: .semibold))
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 9)
                .foregroundColor(.red.opacity(0.92))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(Color.white.opacity(0.2), lineWidth: 0.6)
        )
    }

    private func launchEditor(for item: CapturedPhotoSummary) {
        if let inMem = item.rawImageData {
            editorPayload = EditorLaunchPayload(
                previewImage: highResCache[item.id] ?? item.previewImage,
                rawData: inMem
            )
            return
        }
        isLoadingFullAsset = true
        Task { @MainActor in
            let loaded = await cam.loadFullImageData(for: item)
            isLoadingFullAsset = false
            editorPayload = EditorLaunchPayload(
                previewImage: highResCache[item.id] ?? item.previewImage,
                rawData: loaded
            )
        }
    }

    private func prepareAndPresentShareSheet(for item: CapturedPhotoSummary) {
        isLoadingFullAsset = true
        Task { @MainActor in
            let fullData = await cam.loadFullImageData(for: item)
            isLoadingFullAsset = false
            let tmpDir = FileManager.default.temporaryDirectory
            let stamp = Int(item.timestamp.timeIntervalSince1970)
            if let rawData = fullData {
                let ext = (item.formatLabel == "DNG" || item.isTrueRaw) ? "DNG" : "JPG"
                let fileURL = tmpDir.appendingPathComponent("ZSC_SHARE_\(stamp).\(ext)")
                try? FileManager.default.removeItem(at: fileURL)
                if (try? rawData.write(to: fileURL, options: .atomic)) != nil {
                    sharePayload = ShareSheetPayload(items: [fileURL])
                    return
                }
            }
            sharePayload = ShareSheetPayload(items: [highResCache[item.id] ?? item.previewImage])
        }
    }

    private func deleteCurrentPage(alsoFromSystemPhotos: Bool) {
        guard let target = currentItem else { return }
        let currentIdx = pages.firstIndex(where: { $0.id == target.id }) ?? 0
        cam.removeGalleryItem(target, deleteFromSystemPhotos: alsoFromSystemPhotos)
        pages.removeAll { $0.id == target.id }
        if pages.isEmpty {
            dismiss()
        } else {
            let nextIdx = min(currentIdx, pages.count - 1)
            activeID = pages[nextIdx].id
        }
    }
}

private struct EditorLaunchPayload: Identifiable {
    let id = UUID()
    let previewImage: UIImage
    let rawData: Data?
}

// MARK: - 原生 UIScrollView 雙指無段放大 (1x ~ 6x) 與雙擊 2.8x 檢視器
private struct ZoomablePhotoScrollView: UIViewRepresentable {
    let image: UIImage
    let onSingleTap: () -> Void

    func makeUIView(context: Context) -> NativePhotoZoomScrollView {
        let view = NativePhotoZoomScrollView()
        view.onSingleTap = onSingleTap
        view.configureImage(image)
        return view
    }

    func updateUIView(_ uiView: NativePhotoZoomScrollView, context: Context) {
        uiView.onSingleTap = onSingleTap
        if uiView.displayedImage !== image {
            uiView.configureImage(image)
        }
    }
}

@MainActor
private final class NativePhotoZoomScrollView: UIScrollView, UIScrollViewDelegate {
    private let imageView = UIImageView()
    private var lastLaidOutBoundsSize: CGSize = .zero
    private(set) var displayedImage: UIImage?
    var onSingleTap: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        delegate = self
        minimumZoomScale = 1.0
        maximumZoomScale = 6.0
        bouncesZoom = true
        showsHorizontalScrollIndicator = false
        showsVerticalScrollIndicator = false
        backgroundColor = .black
        contentInsetAdjustmentBehavior = .never

        imageView.contentMode = .scaleAspectFit
        imageView.clipsToBounds = true
        imageView.isUserInteractionEnabled = true
        addSubview(imageView)

        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        addGestureRecognizer(doubleTap)

        let singleTap = UITapGestureRecognizer(target: self, action: #selector(handleSingleTap))
        singleTap.numberOfTapsRequired = 1
        singleTap.require(toFail: doubleTap)
        addGestureRecognizer(singleTap)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func configureImage(_ image: UIImage) {
        displayedImage = image
        imageView.image = image
        lastLaidOutBoundsSize = .zero
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 1, bounds.height > 1 else { return }
        if bounds.size != lastLaidOutBoundsSize {
            lastLaidOutBoundsSize = bounds.size
            resetBaseImageLayout()
        }
    }

    private func resetBaseImageLayout() {
        setZoomScale(1.0, animated: false)
        imageView.transform = .identity

        guard let img = displayedImage, img.size.width > 0, img.size.height > 0 else {
            imageView.frame = CGRect(origin: .zero, size: bounds.size)
            contentSize = bounds.size
            contentInset = .zero
            return
        }

        let scale = min(bounds.width / img.size.width, bounds.height / img.size.height)
        let fittedSize = CGSize(
            width: floor(img.size.width * scale),
            height: floor(img.size.height * scale)
        )
        imageView.frame = CGRect(origin: .zero, size: fittedSize)
        contentSize = fittedSize
        updateCenteringInsets()
    }

    private func updateCenteringInsets() {
        let insetX = max(0, (bounds.width - contentSize.width) * 0.5)
        let insetY = max(0, (bounds.height - contentSize.height) * 0.5)
        contentInset = UIEdgeInsets(top: insetY, left: insetX, bottom: insetY, right: insetX)
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? {
        imageView
    }

    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        updateCenteringInsets()
    }

    @objc private func handleSingleTap() {
        onSingleTap?()
    }

    @objc private func handleDoubleTap(_ recognizer: UITapGestureRecognizer) {
        if zoomScale > 1.05 {
            setZoomScale(1.0, animated: true)
        } else {
            let point = recognizer.location(in: imageView)
            let targetScale: CGFloat = 2.8
            let w = imageView.bounds.width / targetScale
            let h = imageView.bounds.height / targetScale
            let zoomRect = CGRect(
                x: point.x - w * 0.5,
                y: point.y - h * 0.5,
                width: w,
                height: h
            )
            zoom(to: zoomRect, animated: true)
        }
    }
}

// MARK: - iOS 原生分享面板
private struct ShareSheetPayload: Identifiable {
    let id = UUID()
    let items: [Any]
}

private struct ActivityShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

// MARK: - 光學與純 Bayer RAW 驗證資訊面板
private struct GalleryMetadataInfoSheet: View {
    let summary: CapturedPhotoSummary
    @ObservedObject var settings: AppSettingsStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Image(systemName: "checkmark.circle")
                            .symbolRenderingMode(.monochrome)
                            .foregroundColor(.green)
                        Text(summary.bayerBadge)
                            .font(.system(size: 13, weight: .bold, design: .monospaced))
                            .foregroundColor(.yellow)
                    }

                    Divider().background(Color.white.opacity(0.15))

                    GalleryInfoRow(label: settings.tr("檔案類型", "Format"), value: summary.formatLabel)
                    if let focal = summary.focalLengthText {
                        GalleryInfoRow(label: settings.tr("等效焦距", "Focal Length"), value: focal)
                    }
                    GalleryInfoRow(label: settings.tr("解析度規格", "Dimensions"), value: summary.resolutionText)
                    GalleryInfoRow(label: settings.tr("套用濾鏡", "Applied LUT"), value: summary.lutName)
                    if let loc = summary.locationText {
                        GalleryInfoRow(label: settings.tr("拍攝位置", "Location"), value: loc)
                    }
                    if !summary.isVideo {
                        if summary.isImportedFromAlbum && !summary.isTrueRaw {
                            GalleryInfoRow(
                                label: settings.tr("編輯管線額外銳化", "Editor Extra Sharpening"),
                                value: "0.0"
                            )
                        } else {
                            GalleryInfoRow(
                                label: settings.tr("系統銳化 / 亮度塗抹 / 局部色調映射", "Sharpening / Lum NR / Local Tone Map"),
                                value: "0.0"
                            )
                        }
                    }
                    GalleryInfoRow(
                        label: settings.tr("儲存模式", "Storage Mode"),
                        value: settings.tr("存於系統相簿", "Stored in iOS Photos")
                    )
                    GalleryInfoRow(label: settings.tr("廣色域空間", "Color Space"), value: "Display P3")
                }
                .padding(16)
                .background(Color.white.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .padding()
            }
            .background(Color.black.ignoresSafeArea())
            .navigationTitle(settings.tr("相片光學資訊", "Optical & RAW Info"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(settings.tr("完成", "Done")) {
                        dismiss()
                    }
                    .foregroundColor(.yellow)
                }
            }
        }
    }
}

private struct GalleryInfoRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack {
            Text(label)
                .font(.system(size: 13))
                .foregroundColor(.gray)
            Spacer()
            Text(value)
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .foregroundColor(.white)
        }
    }
}