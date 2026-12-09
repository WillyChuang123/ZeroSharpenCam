import SwiftUI
import CoreImage
import Metal
import Photos
import PhotosUI
import UIKit

private struct SendableCIImageBox: @unchecked Sendable {
    let ciImage: CIImage
}

struct PhotoEditParameters: Equatable, Sendable {
    var exposureEV: Float = 0.0
    var contrast: Float = 1.0
    var highlights: Float = 1.0
    var shadows: Float = 0.0
    var saturation: Float = 1.0
    var warmthKelvin: Float = 5200
    var vignette: Float = 0.0
    var filmGrain: Float = 0.0
    var selectedLUT: LUTItem? = nil
    var lutIntensity: Float = 1.0
    var cropRatio: PhotoAspectRatio? = nil
    var quarterTurns: Int = 0

    var isModified: Bool {
        abs(exposureEV) > 0.01 ||
        abs(contrast - 1.0) > 0.01 ||
        abs(highlights - 1.0) > 0.01 ||
        abs(shadows) > 0.01 ||
        abs(saturation - 1.0) > 0.01 ||
        abs(warmthKelvin - 5200) > 25 ||
        vignette > 0.01 ||
        filmGrain > 0.01 ||
        selectedLUT != nil ||
        cropRatio != nil ||
        quarterTurns != 0
    }
}

/// 獨立於 SwiftUI View (@MainActor) 之外的純影像處理管線，可安全於背景執行緒與主執行緒呼叫
private enum PhotoEditPipeline {
    nonisolated(unsafe) static let sharedCIContext: CIContext = {
        if let dev = MTLCreateSystemDefaultDevice() {
            return CIContext(mtlDevice: dev, options: [
                .workingColorSpace: CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB(),
                .cacheIntermediates: false
            ])
        }
        return CIContext(options: [.useSoftwareRenderer: false])
    }()

    static func applyEdits(to input: CIImage, params: PhotoEditParameters) -> CIImage {
        var img = input

        for _ in 0..<(params.quarterTurns % 4) {
            img = img.oriented(.right)
        }
        if img.extent.origin != .zero {
            img = img.transformed(by: CGAffineTransform(translationX: -img.extent.origin.x, y: -img.extent.origin.y))
        }

        if let ratio = params.cropRatio {
            img = MetalCameraRenderer.centerCrop(image: img, portraitWidthToHeight: ratio.portraitWidthToHeight)
            if img.extent.origin != .zero {
                img = img.transformed(by: CGAffineTransform(translationX: -img.extent.origin.x, y: -img.extent.origin.y))
            }
        }

        if abs(params.exposureEV) > 0.01, let f = CIFilter(name: "CIExposureAdjust") {
            f.setValue(img, forKey: kCIInputImageKey)
            f.setValue(params.exposureEV, forKey: "inputEV")
            if let out = f.outputImage { img = out }
        }

        if (abs(params.highlights - 1.0) > 0.01 || abs(params.shadows) > 0.01),
           let f = CIFilter(name: "CIHighlightShadowAdjust") {
            f.setValue(img, forKey: kCIInputImageKey)
            f.setValue(params.highlights, forKey: "inputHighlightAmount")
            f.setValue(params.shadows, forKey: "inputShadowAmount")
            if let out = f.outputImage { img = out }
        }

        if abs(params.warmthKelvin - 5200) > 25, let f = CIFilter(name: "CITemperatureAndTint") {
            f.setValue(img, forKey: kCIInputImageKey)
            f.setValue(CIVector(x: 5200, y: 0), forKey: "inputNeutral")
            f.setValue(CIVector(x: CGFloat(params.warmthKelvin), y: 0), forKey: "inputTargetNeutral")
            if let out = f.outputImage { img = out }
        }

        if (abs(params.contrast - 1.0) > 0.01 || abs(params.saturation - 1.0) > 0.01),
           let f = CIFilter(name: "CIColorControls") {
            f.setValue(img, forKey: kCIInputImageKey)
            f.setValue(params.contrast, forKey: kCIInputContrastKey)
            f.setValue(params.saturation, forKey: kCIInputSaturationKey)
            if let out = f.outputImage { img = out }
        }

        if let lutFilter = params.selectedLUT?.makeFilter(intensity: params.lutIntensity) {
            lutFilter.setValue(img, forKey: kCIInputImageKey)
            if let out = lutFilter.outputImage { img = out }
        }

        if params.vignette > 0.01, let f = CIFilter(name: "CIVignette") {
            f.setValue(img, forKey: kCIInputImageKey)
            f.setValue(params.vignette, forKey: kCIInputIntensityKey)
            f.setValue(1.35, forKey: kCIInputRadiusKey)
            if let out = f.outputImage { img = out }
        }

        if params.filmGrain > 0.01,
           let noise = CIFilter(name: "CIRandomGenerator")?.outputImage {
            let ext = img.extent
            let croppedNoise = noise.cropped(to: ext)
            if let mono = CIFilter(name: "CIColorMatrix") {
                mono.setValue(croppedNoise, forKey: kCIInputImageKey)
                let g = CGFloat(params.filmGrain * 0.35)
                let bias = 0.5 - g * 0.5
                mono.setValue(CIVector(x: g, y: 0, z: 0, w: 0), forKey: "inputRVector")
                mono.setValue(CIVector(x: g, y: 0, z: 0, w: 0), forKey: "inputGVector")
                mono.setValue(CIVector(x: g, y: 0, z: 0, w: 0), forKey: "inputBVector")
                mono.setValue(CIVector(x: 0, y: 0, z: 0, w: 1), forKey: "inputAVector")
                mono.setValue(CIVector(x: bias, y: bias, z: bias, w: 0), forKey: "inputBiasVector")
                if let grainLayer = mono.outputImage,
                   let blend = CIFilter(name: "CISoftLightBlendMode") {
                    blend.setValue(grainLayer, forKey: kCIInputImageKey)
                    blend.setValue(img, forKey: kCIInputBackgroundImageKey)
                    if let out = blend.outputImage {
                        img = out.cropped(to: ext)
                    }
                }
            }
        }

        return img
    }

    static func encodeJPEG(ciImage: CIImage, params: PhotoEditParameters, quality: CGFloat) -> Data? {
        let finalCI = applyEdits(to: ciImage, params: params)
        let colorSpace = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
        return sharedCIContext.jpegRepresentation(
            of: finalCI,
            colorSpace: colorSpace,
            options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: quality]
        )
    }
}

private enum EditorTab: String, CaseIterable, Identifiable {
    case lut
    case adjust
    case crop

    var id: String { rawValue }

    func title(lang: AppLanguage) -> String {
        switch self {
        case .lut: return lang == .zhHant ? "濾鏡與風格" : "Filters & LUT"
        case .adjust: return lang == .zhHant ? "光影調色" : "Adjust"
        case .crop: return lang == .zhHant ? "裁切旋轉" : "Crop"
        }
    }
}

private enum AdjustParameterKey: String, CaseIterable, Identifiable {
    case exposure
    case contrast
    case highlights
    case shadows
    case warmth
    case saturation
    case vignette
    case grain

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .exposure: return "plusminus.circle"
        case .contrast: return "circle.lefthalf.filled"
        case .highlights: return "sun.max"
        case .shadows: return "moon"
        case .warmth: return "thermometer.medium"
        case .saturation: return "drop"
        case .vignette: return "camera.aperture"
        case .grain: return "circle.dotted"
        }
    }

    func title(lang: AppLanguage) -> String {
        switch self {
        case .exposure: return lang == .zhHant ? "曝光" : "Exposure"
        case .contrast: return lang == .zhHant ? "對比" : "Contrast"
        case .highlights: return lang == .zhHant ? "高光" : "Highlights"
        case .shadows: return lang == .zhHant ? "陰影" : "Shadows"
        case .warmth: return lang == .zhHant ? "色溫" : "Warmth"
        case .saturation: return lang == .zhHant ? "飽和" : "Saturation"
        case .vignette: return lang == .zhHant ? "暗角" : "Vignette"
        case .grain: return lang == .zhHant ? "顆粒" : "Grain"
        }
    }
}

struct PhotoEditorView: View {
    @ObservedObject var cam: CameraEngine
    @ObservedObject var settings: AppSettingsStore
    let initialImage: UIImage?
    let initialRawData: Data?
    var onSavedEditedSummary: ((CapturedPhotoSummary) -> Void)? = nil

    @Environment(\.dismiss) private var dismiss

    @State private var fullSourceCI: CIImage? = nil
    @State private var previewSourceCI: CIImage? = nil
    @State private var renderedPreview: UIImage? = nil
    @State private var originalPreview: UIImage? = nil
    @State private var isRawSource = false

    @State private var params = PhotoEditParameters()
    @State private var activeTab: EditorTab = .lut
    @State private var activeAdjustKey: AdjustParameterKey = .exposure
    @State private var isComparingOriginal = false
    @State private var isSaving = false
    @State private var saveBanner: String? = nil

    @State private var libraryPickerItem: PhotosPickerItem? = nil

    @State private var showSlotNamingAlert = false
    @State private var slotNameDraft: String = ""

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()

                VStack(spacing: 12) {
                    // 1. 預覽畫布區
                    ZStack {
                        if let displayImg = (isComparingOriginal ? originalPreview : renderedPreview) {
                            Image(uiImage: displayImg)
                                .resizable()
                                .scaledToFit()
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .padding(.horizontal, 10)
                        } else {
                            VStack(spacing: 12) {
                                Image(systemName: "photo.on.rectangle")
                                    .symbolRenderingMode(.monochrome)
                                    .font(.system(size: 38, weight: .light))
                                    .foregroundColor(.yellow.opacity(0.85))
                                Text(settings.tr("傳入相片即可套用系統濾鏡、底片 LUT、調色或提取風格", "Import any photo to apply system filters, LUTs, adjust or extract style"))
                                    .font(.system(size: 13))
                                    .foregroundColor(.gray)
                                    .multilineTextAlignment(.center)
                                    .padding(.horizontal, 28)

                                PhotosPicker(selection: $libraryPickerItem, matching: .images) {
                                    Text(settings.tr("選擇相片開始編輯", "Import Photo to Edit"))
                                        .font(.system(size: 13, weight: .bold))
                                        .padding(.horizontal, 18)
                                        .padding(.vertical, 10)
                                        .background(Color.yellow)
                                        .foregroundColor(.black)
                                        .clipShape(Capsule())
                                }
                            }
                        }

                        if renderedPreview != nil {
                            VStack {
                                HStack {
                                    if isRawSource {
                                        Text("PURE RAW 0-SHARPEN")
                                            .font(.system(size: 9, weight: .heavy, design: .monospaced))
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 4)
                                            .background(.ultraThinMaterial)
                                            .foregroundColor(.yellow)
                                            .clipShape(Capsule())
                                    }

                                    Button {
                                        slotNameDraft = cam.suggestedCustomStyleCode
                                        showSlotNamingAlert = true
                                    } label: {
                                        HStack(spacing: 4) {
                                            Image(systemName: "bookmark")
                                                .symbolRenderingMode(.monochrome)
                                            Text(settings.tr(
                                                "存為風格 (\(cam.customStyleCount)/\(LUTManager.maxCustomStyleCount))",
                                                "Save Style (\(cam.customStyleCount)/\(LUTManager.maxCustomStyleCount))"
                                            ))
                                        }
                                        .font(.system(size: 10, weight: .bold))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(.ultraThinMaterial)
                                        .foregroundColor(.yellow)
                                        .clipShape(Capsule())
                                    }

                                    Spacer()

                                    Text(settings.tr("按住對比原圖", "Hold: Original"))
                                        .font(.system(size: 10, weight: .bold))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(.ultraThinMaterial)
                                        .foregroundColor(isComparingOriginal ? .yellow : .white)
                                        .clipShape(Capsule())
                                        .gesture(
                                            DragGesture(minimumDistance: 0)
                                                .onChanged { _ in isComparingOriginal = true }
                                                .onEnded { _ in isComparingOriginal = false }
                                        )
                                }
                                .padding(.horizontal, 14)
                                .padding(.top, 6)

                                Spacer()

                                if let banner = saveBanner {
                                    Text(banner)
                                        .font(.system(size: 12, weight: .bold))
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 7)
                                        .background(.ultraThinMaterial)
                                        .foregroundColor(.green)
                                        .clipShape(Capsule())
                                        .padding(.bottom, 8)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    // 2. 下方編輯控制甲板
                    if previewSourceCI != nil {
                        editorControlDeck
                            .padding(.horizontal, 14)
                            .padding(.bottom, 12)
                    }
                }
            }
            .navigationTitle(settings.tr("相片編輯與濾鏡", "Photo Editor"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(settings.tr("關閉", "Close")) {
                        dismiss()
                    }
                    .foregroundColor(.white)
                }

                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    PhotosPicker(selection: $libraryPickerItem, matching: .images) {
                        Image(systemName: "photo.on.rectangle")
                            .symbolRenderingMode(.monochrome)
                            .foregroundColor(.white)
                    }

                    if params.isModified {
                        Button(settings.tr("重設", "Reset")) {
                            params = PhotoEditParameters()
                            updatePreviewImage()
                        }
                        .font(.system(size: 13))
                        .foregroundColor(.orange)
                    }

                    Button {
                        exportAndSaveEditedPhoto()
                    } label: {
                        if isSaving {
                            ProgressView().tint(.yellow)
                        } else {
                            Text(settings.tr("另存新檔", "Save"))
                                .fontWeight(.bold)
                                .foregroundColor(.yellow)
                        }
                    }
                    .disabled(fullSourceCI == nil || isSaving)
                }
            }
            .alert(
                cam.customStyleCount >= LUTManager.maxCustomStyleCount
                    ? settings.tr("自訂風格已滿 (\(LUTManager.maxCustomStyleCount)/\(LUTManager.maxCustomStyleCount)) · 自動覆蓋最舊", "Styles Full (\(LUTManager.maxCustomStyleCount)/\(LUTManager.maxCustomStyleCount)) · Overwrite Oldest")
                    : settings.tr("新增自訂風格 (\(cam.customStyleCount + 1)/\(LUTManager.maxCustomStyleCount))", "New Custom Style (\(cam.customStyleCount + 1)/\(LUTManager.maxCustomStyleCount))"),
                isPresented: $showSlotNamingAlert
            ) {
                TextField(settings.tr("輸入 3~6 字名稱（可留預設）", "Short code/name (optional)"), text: $slotNameDraft)
                Button(settings.tr("取消", "Cancel"), role: .cancel) {}
                Button(
                    cam.customStyleCount >= LUTManager.maxCustomStyleCount
                        ? settings.tr("覆蓋最舊並儲存", "Overwrite & Save")
                        : settings.tr("儲存", "Save")
                ) {
                    if let srcUI = renderedPreview ?? originalPreview {
                        cam.addCustomStyle(
                            srcUI,
                            customName: slotNameDraft,
                            allowOverwriteOldest: true,
                            lang: settings.language
                        )
                        showTemporaryBanner(settings.tr("✓ 已儲存至原圖左方", "✓ Saved left of OFF"))
                    }
                }
            } message: {
                if cam.customStyleCount >= LUTManager.maxCustomStyleCount {
                    let oldest = cam.oldestCustomStyleName ?? "C01"
                    Text(settings.tr(
                        "目前已達 \(LUTManager.maxCustomStyleCount) 組上限，繼續儲存將依上傳先後順序自動覆蓋最早建立的「\(oldest)」。",
                        "Maximum \(LUTManager.maxCustomStyleCount) styles reached. Saving will automatically overwrite the earliest style \"\(oldest)\"."
                    ))
                } else {
                    Text(settings.tr(
                        "最多可儲存 \(LUTManager.maxCustomStyleCount) 組自訂風格（滿額後將依先後順序覆蓋最舊風格），新增後自動排在「原圖」左方。",
                        "Up to \(LUTManager.maxCustomStyleCount) custom styles can be saved (FIFO overwrite when full), placed directly left of Original."
                    ))
                }
            }
            .onAppear {
                loadInitialSourceIfNeeded()
            }
            .task(id: libraryPickerItem) {
                guard let item = libraryPickerItem else { return }
                if let data = try? await item.loadTransferable(type: Data.self) {
                    loadFromImageData(data)
                }
                libraryPickerItem = nil
            }
        }
        .preferredColorScheme(.dark)
    }

    private func showTemporaryBanner(_ text: String) {
        saveBanner = text
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            if saveBanner == text {
                saveBanner = nil
            }
        }
    }

    // MARK: - 編輯控制面板
    private var editorControlDeck: some View {
        VStack(spacing: 12) {
            switch activeTab {
            case .lut:
                lutAndSystemFilterControls
            case .adjust:
                adjustControls
            case .crop:
                cropRotateControls
            }

            HStack(spacing: 8) {
                ForEach(EditorTab.allCases) { tab in
                    let sel = (activeTab == tab)
                    Button {
                        activeTab = tab
                    } label: {
                        Text(tab.title(lang: settings.language))
                            .font(.system(size: 12, weight: .bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            .background(sel ? Color.yellow : Color.white.opacity(0.1))
                            .foregroundColor(sel ? .black : .white)
                            .clipShape(Capsule())
                    }
                }
            }
        }
        .padding(12)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(Color.white.opacity(0.18), lineWidth: 0.6)
        )
    }

    private var lutAndSystemFilterControls: some View {
        VStack(spacing: 10) {
            if let activeLUT = params.selectedLUT {
                HStack(spacing: 10) {
                    Text(settings.tr("濾鏡強度", "Strength"))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.gray)
                    Slider(value: Binding(
                        get: { params.lutIntensity },
                        set: { params.lutIntensity = $0; updatePreviewImage() }
                    ), in: 0.0...1.0)
                    .tint(.yellow)
                    Text("\(Int((params.lutIntensity * 100).rounded()))%")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundColor(.yellow)
                        .frame(width: 40, alignment: .trailing)

                    if activeLUT.isRemovable {
                        Button(role: .destructive) {
                            params.selectedLUT = nil
                            cam.removeLUT(activeLUT, lang: settings.language)
                            updatePreviewImage()
                        } label: {
                            Image(systemName: "trash")
                                .symbolRenderingMode(.monochrome)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(.red)
                                .padding(6)
                                .background(Color.white.opacity(0.12))
                                .clipShape(Circle())
                        }
                    }
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Button {
                        params.selectedLUT = nil
                        updatePreviewImage()
                    } label: {
                        Text(settings.tr("原圖", "OFF"))
                            .font(.system(size: 12, weight: .bold, design: .monospaced))
                            .padding(.horizontal, 13)
                            .padding(.vertical, 8)
                            .background(params.selectedLUT == nil ? Color.white : Color.white.opacity(0.12))
                            .foregroundColor(params.selectedLUT == nil ? .black : .white)
                            .clipShape(Capsule())
                    }

                    ForEach(cam.availableLUTs) { lut in
                        let sel = (params.selectedLUT?.id == lut.id)
                        Button {
                            params.selectedLUT = lut
                            updatePreviewImage()
                        } label: {
                            HStack(spacing: 4) {
                                Text(cam.localizedLUTName(lut, lang: settings.language))
                                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                                if lut.sourceKind == .customStyle {
                                    Text("USR")
                                        .font(.system(size: 8, weight: .heavy))
                                        .padding(.horizontal, 4)
                                        .padding(.vertical, 1)
                                        .background(sel ? Color.black.opacity(0.18) : Color.yellow.opacity(0.25))
                                        .foregroundColor(sel ? .black : .yellow)
                                        .clipShape(Capsule())
                                } else if lut.sourceKind == .systemFilter {
                                    Text("SYS")
                                        .font(.system(size: 8, weight: .heavy))
                                        .padding(.horizontal, 4)
                                        .padding(.vertical, 1)
                                        .background(sel ? Color.black.opacity(0.18) : Color.white.opacity(0.18))
                                        .foregroundColor(sel ? .black : .white.opacity(0.8))
                                        .clipShape(Capsule())
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(sel ? Color.white : Color.white.opacity(0.12))
                            .foregroundColor(sel ? .black : .white)
                            .clipShape(Capsule())
                        }
                    }
                }
            }
        }
    }

    private var adjustControls: some View {
        VStack(spacing: 10) {
            HStack {
                Text(activeAdjustKey.title(lang: settings.language))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.yellow)
                Spacer()
                Text(formattedAdjustReadout(for: activeAdjustKey))
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                    .foregroundColor(.white)
            }

            activeAdjustSlider

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(AdjustParameterKey.allCases) { key in
                        let sel = (activeAdjustKey == key)
                        Button {
                            activeAdjustKey = key
                        } label: {
                            VStack(spacing: 4) {
                                Image(systemName: key.symbol)
                                    .symbolRenderingMode(.monochrome)
                                    .font(.system(size: 15, weight: .medium))
                                Text(key.title(lang: settings.language))
                                    .font(.system(size: 10, weight: .medium))
                            }
                            .frame(width: 54, height: 48)
                            .background(sel ? Color.yellow.opacity(0.24) : Color.white.opacity(0.07))
                            .foregroundColor(sel ? .yellow : .white.opacity(0.8))
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var activeAdjustSlider: some View {
        switch activeAdjustKey {
        case .exposure:
            Slider(value: Binding(
                get: { params.exposureEV },
                set: { params.exposureEV = $0; updatePreviewImage() }
            ), in: -2.0...2.0).tint(.yellow)
        case .contrast:
            Slider(value: Binding(
                get: { params.contrast },
                set: { params.contrast = $0; updatePreviewImage() }
            ), in: 0.70...1.35).tint(.yellow)
        case .highlights:
            Slider(value: Binding(
                get: { params.highlights },
                set: { params.highlights = $0; updatePreviewImage() }
            ), in: 0.25...1.0).tint(.yellow)
        case .shadows:
            Slider(value: Binding(
                get: { params.shadows },
                set: { params.shadows = $0; updatePreviewImage() }
            ), in: -0.5...0.8).tint(.yellow)
        case .warmth:
            Slider(value: Binding(
                get: { params.warmthKelvin },
                set: { params.warmthKelvin = $0; updatePreviewImage() }
            ), in: 3200...7800).tint(.yellow)
        case .saturation:
            Slider(value: Binding(
                get: { params.saturation },
                set: { params.saturation = $0; updatePreviewImage() }
            ), in: 0.0...1.6).tint(.yellow)
        case .vignette:
            Slider(value: Binding(
                get: { params.vignette },
                set: { params.vignette = $0; updatePreviewImage() }
            ), in: 0.0...1.5).tint(.yellow)
        case .grain:
            Slider(value: Binding(
                get: { params.filmGrain },
                set: { params.filmGrain = $0; updatePreviewImage() }
            ), in: 0.0...0.45).tint(.yellow)
        }
    }

    private var cropRotateControls: some View {
        HStack(spacing: 8) {
            Button {
                params.quarterTurns = (params.quarterTurns + 1) % 4
                updatePreviewImage()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "rotate.right")
                        .symbolRenderingMode(.monochrome)
                    Text("90°")
                }
                .font(.system(size: 12, weight: .bold))
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color.white.opacity(0.14))
                .foregroundColor(.yellow)
                .clipShape(Capsule())
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    Button {
                        params.cropRatio = nil
                        updatePreviewImage()
                    } label: {
                        Text(settings.tr("原始", "Original"))
                            .font(.system(size: 11, weight: .bold))
                            .padding(.horizontal, 11)
                            .padding(.vertical, 7)
                            .background(params.cropRatio == nil ? Color.white : Color.white.opacity(0.12))
                            .foregroundColor(params.cropRatio == nil ? .black : .white)
                            .clipShape(Capsule())
                    }

                    ForEach(PhotoAspectRatio.allCases) { ratio in
                        let sel = (params.cropRatio == ratio)
                        Button {
                            params.cropRatio = ratio
                            updatePreviewImage()
                        } label: {
                            Text(ratio.rawValue)
                                .font(.system(size: 11, weight: .bold))
                                .padding(.horizontal, 11)
                                .padding(.vertical, 7)
                                .background(sel ? Color.white : Color.white.opacity(0.12))
                                .foregroundColor(sel ? .black : .white)
                                .clipShape(Capsule())
                        }
                    }
                }
            }
        }
    }

    // MARK: - 影像載入與零銳化預覽更新 (@MainActor)
    private func loadInitialSourceIfNeeded() {
        guard fullSourceCI == nil else { return }
        if let rawData = initialRawData {
            loadFromImageData(rawData)
        } else if let uiImg = initialImage, let ci = CIImage(image: uiImg) {
            isRawSource = false
            setWorkingCIBuffers(ci)
        }
    }

    private func loadFromImageData(_ data: Data) {
        params = PhotoEditParameters()
        let detected = CameraEngine.detectImportedImageFormat(data: data, lang: settings.language)
        if detected.isTrueRaw,
           let rawFilter = CIRAWFilter(imageData: data, identifierHint: nil),
           let rawOut = ({
               rawFilter.sharpnessAmount = 0.0
               rawFilter.luminanceNoiseReductionAmount = 0.0
               rawFilter.colorNoiseReductionAmount = 0.15
               if rawFilter.isLocalToneMapSupported {
                   rawFilter.localToneMapAmount = 0.0
               }
               return rawFilter.outputImage
           }()) {
            isRawSource = true
            setWorkingCIBuffers(rawOut)
        } else if let ci = CIImage(data: data, options: [.applyOrientationProperty: true]) {
            isRawSource = false
            setWorkingCIBuffers(ci)
        }
    }

    private func setWorkingCIBuffers(_ fullCI: CIImage) {
        fullSourceCI = fullCI
        let ext = fullCI.extent
        let maxDim = max(ext.width, ext.height)
        let previewCI: CIImage
        if maxDim > 1280 {
            let scale = 1280.0 / maxDim
            previewCI = fullCI.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        } else {
            previewCI = fullCI
        }
        previewSourceCI = previewCI
        originalPreview = renderUIImage(from: previewCI)
        updatePreviewImage()
    }

    private func updatePreviewImage() {
        guard let base = previewSourceCI else { return }
        let processed = PhotoEditPipeline.applyEdits(to: base, params: params)
        renderedPreview = renderUIImage(from: processed)
    }

    private func renderUIImage(from ciImage: CIImage) -> UIImage? {
        guard let cg = PhotoEditPipeline.sharedCIContext.createCGImage(ciImage, from: ciImage.extent) else {
            return nil
        }
        return UIImage(cgImage: cg)
    }

    private func exportAndSaveEditedPhoto() {
        guard let full = fullSourceCI else { return }
        isSaving = true
        let currentParams = params
        let quality = settings.jpegQuality.compressionValue
        let lang = settings.language
        let ciBox = SendableCIImageBox(ciImage: full)

        let wasRaw = isRawSource

        Task { @MainActor in
            let jpegData = await Task.detached(priority: .userInitiated) {
                PhotoEditPipeline.encodeJPEG(ciImage: ciBox.ciImage, params: currentParams, quality: quality)
            }.value

            guard let jpegData, let editedUI = UIImage(data: jpegData) else {
                isSaving = false
                return
            }

            let pixelW = Int(editedUI.size.width * editedUI.scale)
            let pixelH = Int(editedUI.size.height * editedUI.scale)
            let lutLabel = currentParams.selectedLUT?.name ?? (lang == .zhHant ? "暗房調色" : "EDITED")
            let editedSummary = CapturedPhotoSummary(
                previewImage: editedUI,
                rawImageData: jpegData,
                isVideo: false,
                formatLabel: "JPG",
                bayerBadge: wasRaw
                    ? (lang == .zhHant ? "RAW 暗房零銳化顯影" : "RAW Darkroom 0-Sharpen")
                    : (lang == .zhHant ? "暗房零二次銳化調色" : "Darkroom Graded"),
                lutName: lutLabel,
                resolutionText: "\(pixelW)×\(pixelH)",
                focalLengthText: nil,
                locationText: nil,
                timestamp: Date(),
                isImportedFromAlbum: false,
                isTrueRaw: false
            )

            // 1. 立即同步寫入 App 內相片集，讓編輯成品直接出現在 App 內！
            cam.appendGalleryItem(editedSummary)
            onSavedEditedSummary?(editedSummary)

            // 2. 同步寫入手機系統相簿
            let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard status == .authorized || status == .limited else {
                isSaving = false
                showTemporaryBanner(lang == .zhHant ? "✓ 已存入 App 相片集（開啟相簿權限可同步至系統相簿）" : "✓ Saved in App Gallery")
                return
            }

            do {
                try await PHPhotoLibrary.shared().performChanges {
                    let req = PHAssetCreationRequest.forAsset()
                    let opts = PHAssetResourceCreationOptions()
                    opts.uniformTypeIdentifier = "public.jpeg"
                    opts.originalFilename = "ZSC_EDIT_\(Int(Date().timeIntervalSince1970)).JPG"
                    req.addResource(with: .photo, data: jpegData, options: opts)
                }
                isSaving = false
                showTemporaryBanner(lang == .zhHant ? "✓ 已同步存入 App 相片集與手機相簿" : "✓ Saved to App & iOS Photos")
            } catch {
                isSaving = false
                showTemporaryBanner(lang == .zhHant ? "已存入 App 相片集（系統相簿寫入失敗）" : "Saved in App Gallery")
            }
        }
    }

    private func formattedAdjustReadout(for key: AdjustParameterKey) -> String {
        switch key {
        case .exposure: return String(format: "%+.2f EV", params.exposureEV)
        case .contrast: return String(format: "%+.0f%%", (params.contrast - 1.0) * 100)
        case .highlights: return String(format: "%.0f%%", params.highlights * 100)
        case .shadows: return String(format: "%+.0f%%", params.shadows * 100)
        case .warmth: return "\(Int(params.warmthKelvin.rounded()))K"
        case .saturation: return String(format: "%+.0f%%", (params.saturation - 1.0) * 100)
        case .vignette: return String(format: "%.0f%%", (params.vignette / 1.5) * 100)
        case .grain: return String(format: "%.0f%%", (params.filmGrain / 0.45) * 100)
        }
    }
}
