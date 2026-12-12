import SwiftUI
import Photos
import ImageIO
import CoreLocation

// MARK: - 資料模型

/// 邊框上要顯示的資料
struct FrameExportInfo {
    var cameraModel: String? = nil
    var focalText: String? = nil
    var apertureText: String? = nil
    var shutterText: String? = nil
    var isoText: String? = nil
    var filterName: String? = nil
    var date: Date? = nil
    var locationText: String? = nil
    var coordinate: CLLocationCoordinate2D? = nil
}

enum FrameBackground: String, CaseIterable, Identifiable {
    case white
    case black
    var id: String { rawValue }
}

enum FrameLayoutStyle: String, CaseIterable, Identifiable {
    case classic     // 底部資訊欄：左側機型＋曝光參數，右側濾鏡＋時間＋位置
    case centered    // 置中排列
    case minimal     // 極簡：細邊框＋底部單行
    var id: String { rawValue }
}

enum FrameThickness: String, CaseIterable, Identifiable {
    case thin
    case standard
    case wide
    var id: String { rawValue }

    /// 邊框寬度 = 短邊 × 比例
    var factor: CGFloat {
        switch self {
        case .thin: return 0.025
        case .standard: return 0.045
        case .wide: return 0.075
        }
    }
}

struct FrameExportOptions {
    var background: FrameBackground = .white
    var layout: FrameLayoutStyle = .classic
    var thickness: FrameThickness = .standard
    var showCamera = true
    var showFocal = true
    var showExposure = true
    var showFilter = true
    var showDate = true
    var showLocation = true
}

// MARK: - 繪製與儲存

enum FrameExporter {

    // MARK: 讀取原圖與 EXIF

    /// 讀取完整照片資料與拍攝資訊（優先使用 App 內已有的資料，其次從系統相簿串流載入）
    @MainActor
    static func prepare(item: CapturedPhotoSummary, cam: CameraEngine) async -> (image: UIImage, info: FrameExportInfo) {
        let data: Data?
        if let inMemory = item.rawImageData {
            data = inMemory
        } else {
            data = await cam.loadFullImageData(for: item)
        }

        var info = FrameExportInfo()
        var image = item.previewImage

        if let data {
            if let cg = StyleFitter.loadDownsampledCGImage(from: data, maxPixel: 6000) {
                image = UIImage(cgImage: cg)
            }
            readEXIF(from: data, into: &info)
        }

        // App 內記錄的資訊優先
        if let focal = item.focalLengthText, !focal.isEmpty { info.focalText = focal }
        if let loc = item.locationText, !loc.isEmpty { info.locationText = loc }
        let lut = item.lutName
        if !lut.isEmpty, lut != "OFF", lut != "RAW", lut != "原圖" { info.filterName = lut }
        if info.date == nil { info.date = item.timestamp }
        if info.cameraModel == nil { info.cameraModel = "ZeroSharpenCam" }
        if info.locationText == nil, let c = info.coordinate {
            info.locationText = String(
                format: "%.2f°%@, %.2f°%@",
                abs(c.latitude), c.latitude >= 0 ? "N" : "S",
                abs(c.longitude), c.longitude >= 0 ? "E" : "W"
            )
        }
        return (image, info)
    }

    /// 只從照片資料讀取 EXIF（供暗房編輯器使用：編輯後的 JPEG 沒有 EXIF，改讀原始照片的資料）
    static func info(fromData data: Data?) -> FrameExportInfo {
        var info = FrameExportInfo()
        if let data { readEXIF(from: data, into: &info) }
        return info
    }

    private static func readEXIF(from data: Data, into info: inout FrameExportInfo) {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else { return }

        if let tiff = props[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            let make = (tiff[kCGImagePropertyTIFFMake] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
            let model = (tiff[kCGImagePropertyTIFFModel] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
            if !model.isEmpty {
                info.cameraModel = (make.isEmpty || model.lowercased().hasPrefix(make.lowercased())) ? model : "\(make) \(model)"
                // Apple 機型本身已含 iPhone，不重複顯示品牌
                if make.lowercased() == "apple" { info.cameraModel = model }
            }
        }

        if let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            if let f = exif[kCGImagePropertyExifFNumber] as? Double, f > 0 {
                info.apertureText = String(format: "f/%.1f", f)
            }
            if let t = exif[kCGImagePropertyExifExposureTime] as? Double, t > 0 {
                info.shutterText = t >= 1 ? String(format: "%.1fs", t) : "1/\(Int((1.0 / t).rounded()))s"
            }
            if let isoArray = exif[kCGImagePropertyExifISOSpeedRatings] as? [Int], let iso = isoArray.first {
                info.isoText = "ISO \(iso)"
            }
            if let f35 = exif[kCGImagePropertyExifFocalLenIn35mmFilm] as? Double, f35 > 0 {
                info.focalText = "\(Int(f35.rounded()))mm"
            }
            if let dateString = exif[kCGImagePropertyExifDateTimeOriginal] as? String {
                let formatter = DateFormatter()
                formatter.locale = Locale(identifier: "en_US_POSIX")
                formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
                info.date = formatter.date(from: dateString)
            }
        }

        if let gps = props[kCGImagePropertyGPSDictionary] as? [CFString: Any],
           var lat = gps[kCGImagePropertyGPSLatitude] as? Double,
           var lon = gps[kCGImagePropertyGPSLongitude] as? Double {
            if (gps[kCGImagePropertyGPSLatitudeRef] as? String) == "S" { lat = -lat }
            if (gps[kCGImagePropertyGPSLongitudeRef] as? String) == "W" { lon = -lon }
            info.coordinate = CLLocationCoordinate2D(latitude: lat, longitude: lon)
        }
    }

    // MARK: 繪製

    private static func color(_ hex: UInt32) -> UIColor {
        UIColor(
            red: CGFloat((hex >> 16) & 0xFF) / 255.0,
            green: CGFloat((hex >> 8) & 0xFF) / 255.0,
            blue: CGFloat(hex & 0xFF) / 255.0,
            alpha: 1.0
        )
    }

    private static func attributed(
        _ text: String,
        font: UIFont,
        color: UIColor,
        kern: CGFloat = 0,
        alignment: NSTextAlignment = .left
    ) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.alignment = alignment
        style.lineBreakMode = .byTruncatingTail
        return NSAttributedString(string: text, attributes: [
            .font: font,
            .foregroundColor: color,
            .kern: kern,
            .paragraphStyle: style
        ])
    }

    private struct TextLine {
        let text: NSAttributedString
        let height: CGFloat
    }

    private static func makeLine(
        _ text: String,
        font: UIFont,
        color: UIColor,
        width: CGFloat,
        kern: CGFloat = 0,
        alignment: NSTextAlignment
    ) -> TextLine {
        let a = attributed(text, font: font, color: color, kern: kern, alignment: alignment)
        let h = ceil(a.boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin],
            context: nil
        ).height)
        return TextLine(text: a, height: h)
    }

    private static func drawLines(_ lines: [TextLine], x: CGFloat, width: CGFloat, centerY: CGFloat, spacing: CGFloat) {
        guard !lines.isEmpty else { return }
        let total = lines.reduce(0) { $0 + $1.height } + spacing * CGFloat(lines.count - 1)
        var y = centerY - total / 2
        for line in lines {
            line.text.draw(
                with: CGRect(x: x, y: y, width: width, height: line.height),
                options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                context: nil
            )
            y += line.height + spacing
        }
    }

    /// 繪製帶邊框與資訊的成品。`maxSide` 不為 nil 時縮小繪製（預覽用）。
    static func render(
        image: UIImage,
        info: FrameExportInfo,
        options: FrameExportOptions,
        maxSide: CGFloat? = nil
    ) -> UIImage {
        let srcW = image.size.width
        let srcH = image.size.height
        guard srcW > 1, srcH > 1 else { return image }

        let s: CGFloat
        if let maxSide {
            s = min(1.0, maxSide / max(srcW, srcH))
        } else {
            s = 1.0
        }
        let pw = (srcW * s).rounded()
        let ph = (srcH * s).rounded()

        let margin = (min(pw, ph) * options.thickness.factor).rounded()
        let unit = min(pw, ph) * 0.03

        let isWhite = options.background == .white
        let bg = isWhite ? color(0xF4F4F1) : color(0x111010)
        let primary = isWhite ? color(0x2B2623) : color(0xF4F4F1)
        let secondary = isWhite ? color(0x6D5E54) : color(0xA0958C)

        // ---- 文字內容 ----
        var model: String? = nil
        if options.showCamera, let m = info.cameraModel, !m.isEmpty { model = m }

        var exposureParts: [String] = []
        if options.showFocal, let f = info.focalText, !f.isEmpty { exposureParts.append(f) }
        if options.showExposure {
            if let a = info.apertureText { exposureParts.append(a) }
            if let sh = info.shutterText { exposureParts.append(sh) }
            if let iso = info.isoText { exposureParts.append(iso) }
        }
        let exposureLine: String? = exposureParts.isEmpty ? nil : exposureParts.joined(separator: "   ")

        var filter: String? = nil
        if options.showFilter, let f = info.filterName, !f.isEmpty { filter = f }

        var dateText: String? = nil
        if options.showDate, let d = info.date {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy.MM.dd  HH:mm"
            dateText = formatter.string(from: d)
        }

        var locationText: String? = nil
        if options.showLocation, let l = info.locationText, !l.isEmpty { locationText = l }

        let hasText = model != nil || exposureLine != nil || filter != nil || dateText != nil || locationText != nil

        // ---- 版面尺寸 ----
        let bottomBand: CGFloat
        switch options.layout {
        case .classic: bottomBand = hasText ? unit * 5.4 : 0
        case .centered: bottomBand = hasText ? unit * 6.2 : 0
        case .minimal: bottomBand = hasText ? unit * 3.4 : 0
        }

        let canvasW = pw + margin * 2
        let canvasH = margin + ph + margin + bottomBand
        let photoRect = CGRect(x: margin, y: margin, width: pw, height: ph)
        let bandTop = margin + ph
        let bandHeight = margin + bottomBand
        let bandCenterY = bandTop + (hasText ? (margin * 0.35 + bottomBand / 2) : bandHeight / 2)

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true

        let renderer = UIGraphicsImageRenderer(size: CGSize(width: canvasW, height: canvasH), format: format)
        return renderer.image { ctx in
            bg.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: canvasW, height: canvasH))
            image.draw(in: photoRect)

            guard hasText else { return }

            switch options.layout {
            case .classic:
                let leftWidth = pw * 0.60
                let rightWidth = pw * 0.38

                var left: [TextLine] = []
                if let model {
                    left.append(makeLine(model, font: .systemFont(ofSize: unit * 1.3, weight: .semibold), color: primary, width: leftWidth, alignment: .left))
                }
                if let exposureLine {
                    left.append(makeLine(exposureLine, font: .monospacedSystemFont(ofSize: unit * 0.95, weight: .regular), color: secondary, width: leftWidth, alignment: .left))
                }
                drawLines(left, x: margin, width: leftWidth, centerY: bandCenterY, spacing: unit * 0.45)

                var right: [TextLine] = []
                if let filter {
                    right.append(makeLine(filter, font: .monospacedSystemFont(ofSize: unit * 1.15, weight: .bold), color: primary, width: rightWidth, kern: unit * 0.08, alignment: .right))
                }
                if let dateText {
                    right.append(makeLine(dateText, font: .monospacedSystemFont(ofSize: unit * 0.85, weight: .regular), color: secondary, width: rightWidth, alignment: .right))
                }
                if let locationText {
                    right.append(makeLine(locationText, font: .systemFont(ofSize: unit * 0.82, weight: .regular), color: secondary, width: rightWidth, alignment: .right))
                }
                drawLines(right, x: margin + pw - rightWidth, width: rightWidth, centerY: bandCenterY, spacing: unit * 0.4)

            case .centered:
                var lines: [TextLine] = []
                let width = canvasW - margin * 2
                if let model {
                    lines.append(makeLine(model, font: .systemFont(ofSize: unit * 1.4, weight: .semibold), color: primary, width: width, kern: unit * 0.04, alignment: .center))
                }
                if let exposureLine {
                    lines.append(makeLine(exposureLine, font: .monospacedSystemFont(ofSize: unit * 1.0, weight: .regular), color: secondary, width: width, alignment: .center))
                }
                var sub: [String] = []
                if let filter { sub.append(filter) }
                if let dateText { sub.append(dateText) }
                if let locationText { sub.append(locationText) }
                if !sub.isEmpty {
                    lines.append(makeLine(sub.joined(separator: "   ·   "), font: .systemFont(ofSize: unit * 0.82, weight: .regular), color: secondary, width: width, kern: unit * 0.05, alignment: .center))
                }
                drawLines(lines, x: margin, width: width, centerY: bandCenterY, spacing: unit * 0.5)

            case .minimal:
                var parts: [String] = []
                if let model { parts.append(model) }
                if let exposureLine { parts.append(exposureLine) }
                if let filter { parts.append(filter) }
                if let dateText { parts.append(dateText) }
                if let locationText { parts.append(locationText) }
                let width = canvasW - margin * 2
                let line = makeLine(
                    parts.joined(separator: "   ·   "),
                    font: .monospacedSystemFont(ofSize: unit * 0.82, weight: .regular),
                    color: secondary,
                    width: width,
                    alignment: .center
                )
                drawLines([line], x: margin, width: width, centerY: bandCenterY, spacing: 0)
            }
        }
    }

    // MARK: 儲存

    static func saveToPhotos(_ image: UIImage, date: Date?, coordinate: CLLocationCoordinate2D?) async throws {
        guard let data = image.jpegData(compressionQuality: 0.95) else {
            throw NSError(domain: "FrameExporter", code: -1, userInfo: [NSLocalizedDescriptionKey: "Encode failed"])
        }

        let status = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        if status == .notDetermined {
            _ = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        }

        try await PHPhotoLibrary.shared().performChanges {
            let request = PHAssetCreationRequest.forAsset()
            let options = PHAssetResourceCreationOptions()
            options.uniformTypeIdentifier = "public.jpeg"
            request.addResource(with: .photo, data: data, options: options)
            if let date { request.creationDate = date }
            if let c = coordinate {
                request.location = CLLocation(latitude: c.latitude, longitude: c.longitude)
            }
        }
    }
}

// MARK: - 邊框匯出畫面

/// 從暗房編輯器傳入的成品（尚未存檔的編輯結果）與拍攝資訊
struct FramePayload: Identifiable {
    let id = UUID()
    let image: UIImage
    let info: FrameExportInfo
}

struct FrameExportView: View {
    let item: CapturedPhotoSummary?
    let presetImage: UIImage?
    let presetInfo: FrameExportInfo?
    @ObservedObject var cam: CameraEngine
    @ObservedObject var settings: AppSettingsStore

    /// 從相片檢視頁開啟：讀取這張照片的完整資料與 EXIF
    init(item: CapturedPhotoSummary, cam: CameraEngine, settings: AppSettingsStore) {
        self.item = item
        self.presetImage = nil
        self.presetInfo = nil
        self.cam = cam
        self.settings = settings
    }

    /// 從暗房編輯器開啟：直接使用目前的編輯結果
    init(image: UIImage, info: FrameExportInfo, cam: CameraEngine, settings: AppSettingsStore) {
        self.item = nil
        self.presetImage = image
        self.presetInfo = info
        self.cam = cam
        self.settings = settings
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(ZSCAppearance.storageKey) private var appearanceRaw: String = "dark"

    @State private var sourceImage: UIImage? = nil
    @State private var info = FrameExportInfo()
    @State private var options = FrameExportOptions()
    @State private var preview: UIImage? = nil
    @State private var isLoading = true
    @State private var isSaving = false
    @State private var resultMessage: String? = nil

    private var effScheme: ColorScheme { ZSCAppearance.resolvedScheme(appearanceRaw) }
    private var accent: Color { Color.zscAccent(effScheme) }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                previewArea
                    .frame(maxWidth: .infinity)
                    .frame(height: 300)
                    .background(Color.primary.opacity(0.06))

                Form {
                    Section {
                        Picker(settings.tr("底色", "Background"), selection: $options.background) {
                            Text(settings.tr("白", "White")).tag(FrameBackground.white)
                            Text(settings.tr("黑", "Black")).tag(FrameBackground.black)
                        }
                        .pickerStyle(.segmented)

                        Picker(settings.tr("版型", "Layout"), selection: $options.layout) {
                            Text(settings.tr("經典", "Classic")).tag(FrameLayoutStyle.classic)
                            Text(settings.tr("置中", "Centered")).tag(FrameLayoutStyle.centered)
                            Text(settings.tr("極簡", "Minimal")).tag(FrameLayoutStyle.minimal)
                        }
                        .pickerStyle(.segmented)

                        Picker(settings.tr("邊框", "Border"), selection: $options.thickness) {
                            Text(settings.tr("細", "Thin")).tag(FrameThickness.thin)
                            Text(settings.tr("標準", "Standard")).tag(FrameThickness.standard)
                            Text(settings.tr("寬", "Wide")).tag(FrameThickness.wide)
                        }
                        .pickerStyle(.segmented)
                    }

                    Section {
                        Toggle(settings.tr("機型", "Camera"), isOn: $options.showCamera)
                        Toggle(settings.tr("焦段", "Focal Length"), isOn: $options.showFocal)
                        Toggle(settings.tr("曝光參數（光圈 / 快門 / ISO）", "Exposure (Aperture / Shutter / ISO)"), isOn: $options.showExposure)
                        Toggle(settings.tr("濾鏡", "Filter"), isOn: $options.showFilter)
                        Toggle(settings.tr("拍攝時間", "Date & Time"), isOn: $options.showDate)
                        Toggle(settings.tr("位置", "Location"), isOn: $options.showLocation)
                    } header: {
                        Text(settings.tr("顯示項目", "Show"))
                    } footer: {
                        Text(settings.tr(
                            "資料來自照片的 EXIF 與本相機的記錄；沒有資料的項目不會顯示。成品會另存為新照片，原圖不變。",
                            "Taken from the photo's EXIF and this camera's records; missing items are skipped. The result is saved as a new photo; the original stays untouched."
                        ))
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .background(ZSCPalette.background(effScheme).ignoresSafeArea())
            .navigationTitle(settings.tr("邊框匯出", "Frame Export"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(settings.tr("取消", "Cancel")) { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        save()
                    } label: {
                        if isSaving {
                            ProgressView()
                        } else {
                            Text(settings.tr("存到相簿", "Save"))
                                .fontWeight(.bold)
                        }
                    }
                    .foregroundColor(accent)
                    .disabled(sourceImage == nil || isSaving)
                }
            }
            .task {
                await load()
            }
            .onValueChange(of: options.background) { _ in refreshPreview() }
            .onValueChange(of: options.layout) { _ in refreshPreview() }
            .onValueChange(of: options.thickness) { _ in refreshPreview() }
            .onValueChange(of: options.showCamera) { _ in refreshPreview() }
            .onValueChange(of: options.showFocal) { _ in refreshPreview() }
            .onValueChange(of: options.showExposure) { _ in refreshPreview() }
            .onValueChange(of: options.showFilter) { _ in refreshPreview() }
            .onValueChange(of: options.showDate) { _ in refreshPreview() }
            .onValueChange(of: options.showLocation) { _ in refreshPreview() }
            .alert(
                resultMessage ?? "",
                isPresented: Binding(
                    get: { resultMessage != nil },
                    set: { if !$0 { resultMessage = nil } }
                )
            ) {
                Button(settings.tr("好", "OK"), role: .cancel) {}
            }
        }
        // 由（固定深色的）相片檢視頁開啟，所以要明確套用 App 外觀
        .preferredColorScheme(effScheme)
    }

    @ViewBuilder
    private var previewArea: some View {
        if isLoading {
            VStack(spacing: 8) {
                ProgressView()
                Text(settings.tr("載入照片中…", "Loading photo…"))
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
            }
        } else if let preview {
            Image(uiImage: preview)
                .resizable()
                .scaledToFit()
                .padding(12)
                .shadow(color: .black.opacity(0.18), radius: 8, x: 0, y: 3)
        } else {
            Text(settings.tr("無法載入這張照片", "Couldn't load this photo"))
                .font(.system(size: 13))
                .foregroundColor(.secondary)
        }
    }

    private func load() async {
        if let presetImage {
            sourceImage = presetImage
            info = presetInfo ?? FrameExportInfo()
        } else if let item {
            let result = await FrameExporter.prepare(item: item, cam: cam)
            sourceImage = result.image
            info = result.info
        }
        isLoading = false
        refreshPreview()
    }

    private func refreshPreview() {
        guard let sourceImage else { return }
        preview = FrameExporter.render(image: sourceImage, info: info, options: options, maxSide: 1100)
    }

    private func save() {
        guard let sourceImage, !isSaving else { return }
        isSaving = true
        let opts = options
        let exportInfo = info
        let lang = settings.language
        Task { @MainActor in
            let final = FrameExporter.render(image: sourceImage, info: exportInfo, options: opts, maxSide: nil)
            do {
                try await FrameExporter.saveToPhotos(final, date: exportInfo.date, coordinate: exportInfo.coordinate)
                resultMessage = lang == .zhHant ? "已儲存到相簿" : "Saved to Photos"
            } catch {
                resultMessage = (lang == .zhHant ? "儲存失敗：" : "Save failed: ") + error.localizedDescription
            }
            isSaving = false
        }
    }
}