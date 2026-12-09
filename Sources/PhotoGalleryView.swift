import SwiftUI
import Photos
import PhotosUI
import UIKit

struct PhotoGalleryView: View {
    @ObservedObject var cam: CameraEngine
    @ObservedObject var settings: AppSettingsStore
    @Environment(\.dismiss) private var dismiss

    @State private var albumPickerItems: [PhotosPickerItem] = []
    @State private var editingTarget: CapturedPhotoSummary? = nil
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
                                    GalleryPhotoDetailView(
                                        summary: item,
                                        cam: cam,
                                        settings: settings,
                                        onStartEditing: { editingTarget = item }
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
            .fullScreenCover(item: $editingTarget) { target in
                PhotoEditorView(
                    cam: cam,
                    settings: settings,
                    initialImage: target.previewImage,
                    initialRawData: target.rawImageData
                )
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
                "拍攝後的純 RAW 照片與影片會顯示於此；您也可以在授權相簿後點擊右上角「加入相片」匯入既有照片編輯。",
                "Photos & videos shot in this session appear here. Grant Photo access at top-right to import album photos for editing."
            ))
            .font(.system(size: 12))
            .foregroundColor(.gray)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 36)
        }
    }

    private func galleryGridCell(_ item: CapturedPhotoSummary) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .bottomLeading) {
                Image(uiImage: item.previewImage)
                    .resizable()
                    .scaledToFill()
                    .frame(width: geo.size.width, height: geo.size.width)
                    .clipped()

                HStack(spacing: 4) {
                    if item.isVideo {
                        Image(systemName: "video")
                            .symbolRenderingMode(.monochrome)
                            .font(.system(size: 8, weight: .bold))
                    }
                    Text(item.formatLabel)
                        .font(.system(size: 9, weight: .heavy, design: .monospaced))
                }
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(Color.black.opacity(0.72))
                .foregroundColor(.yellow)
                .clipShape(Capsule())
                .padding(5)
            }
        }
        .aspectRatio(1.0, contentMode: .fit)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

// MARK: - 單張相片詳細資訊檢視頁（瀏覽驗證規格並進入暗房編輯）
private struct GalleryPhotoDetailView: View {
    let summary: CapturedPhotoSummary
    @ObservedObject var cam: CameraEngine
    @ObservedObject var settings: AppSettingsStore
    let onStartEditing: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Image(uiImage: summary.previewImage)
                    .resizable()
                    .scaledToFit()
                    .frame(maxHeight: 420)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .padding(.horizontal)

                if !summary.isVideo {
                    Button(action: onStartEditing) {
                        HStack(spacing: 6) {
                            Image(systemName: "slider.horizontal.3")
                                .symbolRenderingMode(.monochrome)
                            Text(settings.tr("進入暗房編輯與套用濾鏡", "Edit Photo & Apply Filters"))
                                .fontWeight(.bold)
                        }
                        .font(.system(size: 14))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(Color.yellow)
                        .foregroundColor(.black)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .padding(.horizontal)
                }

                VStack(alignment: .leading, spacing: 10) {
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
                                label: settings.tr("系統銳化 / 亮度塗抹", "Sharpening / Lum NR"),
                                value: "0.0"
                            )
                        }
                    }
                    GalleryInfoRow(label: settings.tr("廣色域空間", "Color Space"), value: "Display P3")
                }
                .padding(16)
                .background(Color.white.opacity(0.08))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .padding(.horizontal)
            }
            .padding(.vertical)
        }
        .background(Color.black.ignoresSafeArea())
        .navigationTitle(settings.tr("相片資訊", "Photo Info"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .navigationBarTrailing) {
                Button(role: .destructive) {
                    cam.removeGalleryItem(summary)
                    dismiss()
                } label: {
                    Image(systemName: "trash")
                        .symbolRenderingMode(.monochrome)
                        .foregroundColor(.red)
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
