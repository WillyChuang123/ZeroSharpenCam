import SwiftUI
import Photos
import PhotosUI
import UIKit

struct PhotoGalleryView: View {
    @ObservedObject var cam: CameraEngine
    @ObservedObject var settings: AppSettingsStore
    @Environment(\.dismiss) private var dismiss

    @State private var albumPickerItems: [PhotosPickerItem] = []
    @State private var showDeniedAlert = false

    private let columns = [
        GridItem(.flexible(), spacing: 4),
        GridItem(.flexible(), spacing: 4),
        GridItem(.flexible(), spacing: 4)
    ]

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()

                if cam.galleryItems.isEmpty {
                    emptyGalleryPlaceholder
                } else {
                    ScrollView {
                        LazyVGrid(columns: columns, spacing: 4) {
                            ForEach(cam.galleryItems) { item in
                                NavigationLink {
                                    GalleryZoomPhotoView(
                                        initialSummary: item,
                                        cam: cam,
                                        settings: settings
                                    )
                                } label: {
                                    galleryGridCell(item)
                                }
                            }
                        }
                        .padding(6)
                    }
                }
            }
            .navigationTitle(settings.tr("相片集", "Gallery"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(settings.tr("返回相機", "Camera")) {
                        dismiss()
                    }
                    .foregroundColor(.white)
                }

                ToolbarItem(placement: .navigationBarTrailing) {
                    addAlbumPhotoToolbarControl
                }
            }
            .onAppear {
                settings.refreshAllPermissions()
            }
            .task(id: albumPickerItems) {
                guard !albumPickerItems.isEmpty else { return }
                for pickerItem in albumPickerItems {
                    if let data = try? await pickerItem.loadTransferable(type: Data.self) {
                        cam.importLibraryPhotoToGallery(data: data, lang: settings.language)
                    }
                }
                albumPickerItems = []
            }
            .alert(settings.tr("需要相簿讀取權限", "Photo Access Required"), isPresented: $showDeniedAlert) {
                Button(settings.tr("取消", "Cancel"), role: .cancel) {}
                Button(settings.tr("前往系統設定", "Open Settings")) {
                    settings.openSystemAppSettings()
                }
            } message: {
                Text(settings.tr(
                    "請先於 iOS 系統設定開啟「相簿讀寫權限」，即可將手機相簿中的照片加入此處編輯與提取風格。",
                    "Please grant Photo Library access in iOS Settings to add photos from your album."
                ))
            }
        }
        .preferredColorScheme(.dark)
    }

    // MARK: - 需先獲得相簿授權方可從系統相簿新增照片
    @ViewBuilder
    private var addAlbumPhotoToolbarControl: some View {
        switch settings.photoPermission {
        case .authorized, .limited:
            PhotosPicker(
                selection: $albumPickerItems,
                maxSelectionCount: 6,
                matching: .images
            ) {
                HStack(spacing: 4) {
                    Image(systemName: "plus")
                        .symbolRenderingMode(.monochrome)
                    Text(settings.tr("加入相片", "Add Photos"))
                }
                .font(.system(size: 13, weight: .bold))
                .foregroundColor(.yellow)
            }

        case .notDetermined:
            Button {
                Task { @MainActor in
                    _ = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
                    settings.refreshAllPermissions()
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "lock")
                        .symbolRenderingMode(.monochrome)
                    Text(settings.tr("授權加入相片", "Allow Photos"))
                }
                .font(.system(size: 12, weight: .bold))
                .foregroundColor(.yellow)
            }

        case .denied:
            Button {
                showDeniedAlert = true
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "plus")
                        .symbolRenderingMode(.monochrome)
                    Text(settings.tr("加入相片", "Add Photos"))
                }
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(.gray)
            }
        }
    }

    private var emptyGalleryPlaceholder: some View {
        VStack(spacing: 14) {
            Image(systemName: "photo.on.rectangle")
                .symbolRenderingMode(.monochrome)
                .font(.system(size: 40, weight: .light))
                .foregroundColor(.white.opacity(0.45))

            Text(settings.tr("尚無已拍攝的相片", "No Captured Photos Yet"))
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(.white.opacity(0.85))

            Text(settings.tr(
                "拍攝後的 DNG 底片、套用濾鏡相片與暗房編輯成品皆會顯示於此；點擊照片即可直接雙指放大檢視細節、分享或編輯。",
                "Captured DNG RAWs, LUT JPEGs, and edited photos appear here. Tap any photo to pinch-to-zoom, share, or edit."
            ))
            .font(.system(size: 12))
            .foregroundColor(.gray)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 36)
        }
    }

    private func galleryGridCell(_ item: CapturedPhotoSummary) -> some View {
        let showLUTTag = !item.isVideo && item.lutName != "OFF" && item.lutName != "RAW" && item.lutName != "原圖"

        return GeometryReader { geo in
            ZStack(alignment: .bottomLeading) {
                Image(uiImage: item.previewImage)
                    .resizable()
                    .scaledToFill()
                    .frame(width: geo.size.width, height: geo.size.width)
                    .clipped()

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
                .background(Color.black.opacity(0.75))
                .foregroundColor(item.formatLabel == "DNG" ? .orange : .yellow)
                .clipShape(Capsule())
                .padding(5)
            }
        }
        .aspectRatio(1.0, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

// MARK: - 點擊相片直接進入全螢幕放大檢視器 (雙指縮放 + 雙擊放大 + 底部原生分享 / 編輯 / 資訊 / 刪除)
private struct GalleryZoomPhotoView: View {
    let initialSummary: CapturedPhotoSummary
    @ObservedObject var cam: CameraEngine
    @ObservedObject var settings: AppSettingsStore
    @Environment(\.dismiss) private var dismiss

    @State private var currentSummary: CapturedPhotoSummary
    @State private var showOverlayChrome = true
    @State private var showInfoSheet = false
    @State private var showEditorCover = false
    @State private var sharePayload: ShareSheetPayload? = nil

    init(initialSummary: CapturedPhotoSummary, cam: CameraEngine, settings: AppSettingsStore) {
        self.initialSummary = initialSummary
        self.cam = cam
        self.settings = settings
        _currentSummary = State(initialValue: initialSummary)
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            // 核心：原生 UIScrollView 高幀率雙指無段放大 (1x ~ 6x) 與雙擊放大檢視器
            ZoomablePhotoScrollView(image: currentSummary.previewImage) {
                withAnimation(.easeInOut(duration: 0.18)) {
                    showOverlayChrome.toggle()
                }
            }
            .ignoresSafeArea()

            // 上下懸浮毛玻璃工具列（單擊照片可隨時隱藏以全螢幕檢視顆粒與細節）
            if showOverlayChrome {
                VStack {
                    Spacer()

                    bottomFloatingActionToolbar
                        .padding(.horizontal, 20)
                        .padding(.bottom, 18)
                }
                .transition(AnyTransition.opacity)
            }
        }
        .navigationTitle(headerBadgeTitle)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(showOverlayChrome ? .visible : .hidden, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button {
                    showInfoSheet = true
                } label: {
                    Image(systemName: "info.circle")
                        .symbolRenderingMode(.monochrome)
                        .foregroundColor(.white)
                }
            }
        }
        .sheet(isPresented: $showInfoSheet) {
            GalleryMetadataInfoSheet(summary: currentSummary, settings: settings)
                .presentationDetents([.medium, .large])
                .preferredColorScheme(.dark)
        }
        .sheet(item: $sharePayload, onDismiss: {
            cleanupTempShareFiles()
        }) { payload in
            ActivityShareSheet(items: payload.items)
                .ignoresSafeArea()
        }
        .fullScreenCover(isPresented: $showEditorCover) {
            PhotoEditorView(
                cam: cam,
                settings: settings,
                initialImage: currentSummary.previewImage,
                initialRawData: currentSummary.rawImageData,
                onSavedEditedSummary: { newlyEdited in
                    // 編輯儲存後立即切換顯示最新成品，同時原本的 DNG 也完整保留在相片集清單中！
                    currentSummary = newlyEdited
                }
            )
        }
    }

    private var headerBadgeTitle: String {
        var parts: [String] = [currentSummary.formatLabel]
        if let focal = currentSummary.focalLengthText {
            parts.append(focal)
        }
        if currentSummary.lutName != "OFF" && currentSummary.lutName != "RAW" && currentSummary.lutName != "原圖" {
            parts.append(currentSummary.lutName)
        }
        return parts.joined(separator: " · ")
    }

    private var bottomFloatingActionToolbar: some View {
        HStack(spacing: 14) {
            // 1. 原生系統分享 (AirDrop / LINE / 訊息 / 儲存到檔案，免額外權限)
            Button {
                prepareAndPresentShareSheet()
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

            // 2. 進入暗房編輯
            if !currentSummary.isVideo {
                Button {
                    showEditorCover = true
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

            // 3. 檢視光學與 RAW 驗證資訊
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

            // 4. 從本次相片集移除
            Button(role: .destructive) {
                cam.removeGalleryItem(currentSummary)
                dismiss()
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

    private func prepareAndPresentShareSheet() {
        let tmpDir = FileManager.default.temporaryDirectory
        let stamp = Int(currentSummary.timestamp.timeIntervalSince1970)
        if let rawData = currentSummary.rawImageData {
            let ext = (currentSummary.formatLabel == "DNG" || currentSummary.isTrueRaw) ? "DNG" : "JPG"
            let fileURL = tmpDir.appendingPathComponent("ZSC_SHARE_\(stamp).\(ext)")
            try? FileManager.default.removeItem(at: fileURL)
            if (try? rawData.write(to: fileURL, options: .atomic)) != nil {
                sharePayload = ShareSheetPayload(items: [fileURL])
                return
            }
        }
        sharePayload = ShareSheetPayload(items: [currentSummary.previewImage])
    }

    private func cleanupTempShareFiles() {
        let tmp = FileManager.default.temporaryDirectory
        guard let urls = try? FileManager.default.contentsOfDirectory(at: tmp, includingPropertiesForKeys: nil) else { return }
        for url in urls where url.lastPathComponent.hasPrefix("ZSC_SHARE_") {
            try? FileManager.default.removeItem(at: url)
        }
    }
}

// MARK: - 原生 UIScrollView 雙指放大 (1x ~ 6x) 與雙擊 2.5x 檢視器
private struct ZoomablePhotoScrollView: UIViewRepresentable {
    let image: UIImage
    let onSingleTap: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onSingleTap: onSingleTap)
    }

    func makeUIView(context: Context) -> UIScrollView {
        let scrollView = UIScrollView()
        scrollView.delegate = context.coordinator
        scrollView.minimumZoomScale = 1.0
        scrollView.maximumZoomScale = 6.0
        scrollView.bouncesZoom = true
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.showsVerticalScrollIndicator = false
        scrollView.backgroundColor = .black
        scrollView.contentInsetAdjustmentBehavior = .never

        let imageView = UIImageView(image: image)
        imageView.contentMode = .scaleAspectFit
        imageView.clipsToBounds = true
        imageView.isUserInteractionEnabled = true
        imageView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        scrollView.addSubview(imageView)
        context.coordinator.imageView = imageView
        context.coordinator.scrollView = scrollView

        let doubleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleDoubleTap(_:)))
        doubleTap.numberOfTapsRequired = 2
        scrollView.addGestureRecognizer(doubleTap)

        let singleTap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleSingleTap))
        singleTap.numberOfTapsRequired = 1
        singleTap.require(toFail: doubleTap)
        scrollView.addGestureRecognizer(singleTap)

        return scrollView
    }

    func updateUIView(_ scrollView: UIScrollView, context: Context) {
        if context.coordinator.imageView?.image !== image {
            scrollView.setZoomScale(1.0, animated: false)
            context.coordinator.imageView?.image = image
        }
        context.coordinator.imageView?.frame = scrollView.bounds
    }

    @MainActor
    final class Coordinator: NSObject, UIScrollViewDelegate {
        weak var imageView: UIImageView?
        weak var scrollView: UIScrollView?
        let onSingleTap: () -> Void

        init(onSingleTap: @escaping () -> Void) {
            self.onSingleTap = onSingleTap
        }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? {
            imageView
        }

        @objc func handleSingleTap() {
            onSingleTap()
        }

        @objc func handleDoubleTap(_ recognizer: UITapGestureRecognizer) {
            guard let scrollView else { return }
            if scrollView.zoomScale > 1.05 {
                scrollView.setZoomScale(1.0, animated: true)
            } else {
                let point = recognizer.location(in: imageView)
                let targetScale: CGFloat = 2.6
                let w = scrollView.bounds.width / targetScale
                let h = scrollView.bounds.height / targetScale
                let zoomRect = CGRect(x: point.x - w / 2, y: point.y - h / 2, width: w, height: h)
                scrollView.zoom(to: zoomRect, animated: true)
            }
        }
    }
}

// MARK: - iOS 原生分享面板 (免額外權限，支援 AirDrop / LINE / 儲存到檔案)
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

// MARK: - 光學與純 Bayer RAW 驗證資訊面板 (點選「資訊」彈出)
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
