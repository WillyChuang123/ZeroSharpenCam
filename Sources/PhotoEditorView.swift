import SwiftUI
import CoreImage
import Metal
import Photos
import PhotosUI
import UIKit
import Vision

private struct SendableCIImageBox: @unchecked Sendable {
    let ciImage: CIImage
}

private final class SendableAssetIDBox: @unchecked Sendable {
    var localID: String? = nil
}

// MARK: - 1. 色彩曲線模型 (RGB / R / G / B 單調三次樣條曲線)
enum ToneCurveChannel: String, CaseIterable, Identifiable, Equatable, Sendable {
    case rgb
    case red
    case green
    case blue

    var id: String { rawValue }

    func shortLabel(lang: AppLanguage) -> String {
        switch self {
        case .rgb: return "RGB"
        case .red: return lang == .zhHant ? "R 紅" : "Red"
        case .green: return lang == .zhHant ? "G 綠" : "Green"
        case .blue: return lang == .zhHant ? "B 藍" : "Blue"
        }
    }

    var strokeColor: Color {
        switch self {
        case .rgb: return .white
        case .red: return Color(red: 1.0, green: 0.34, blue: 0.34)
        case .green: return Color(red: 0.30, green: 0.92, blue: 0.48)
        case .blue: return Color(red: 0.35, green: 0.66, blue: 1.0)
        }
    }
}

struct ToneCurvePoints: Equatable, Sendable {
    var y0: Float = 0.00
    var y1: Float = 0.25
    var y2: Float = 0.50
    var y3: Float = 0.75
    var y4: Float = 1.00

    static let linear = ToneCurvePoints()
    static let filmS = ToneCurvePoints(y0: 0.00, y1: 0.18, y2: 0.50, y3: 0.82, y4: 1.00)
    static let matteFade = ToneCurvePoints(y0: 0.08, y1: 0.25, y2: 0.50, y3: 0.77, y4: 0.95)
    static let softHighlight = ToneCurvePoints(y0: 0.02, y1: 0.29, y2: 0.55, y3: 0.79, y4: 0.96)

    nonisolated var values: [Float] {
        [y0, y1, y2, y3, y4]
    }

    nonisolated var isModified: Bool {
        abs(y0 - 0.00) > 0.004 ||
        abs(y1 - 0.25) > 0.004 ||
        abs(y2 - 0.50) > 0.004 ||
        abs(y3 - 0.75) > 0.004 ||
        abs(y4 - 1.00) > 0.004
    }

    mutating func setPoint(_ index: Int, value: Float) {
        let clamped = max(0.0, min(1.0, value))
        switch index {
        case 0: y0 = clamped
        case 1: y1 = clamped
        case 2: y2 = clamped
        case 3: y3 = clamped
        case 4: y4 = clamped
        default: break
        }
    }

    /// Fritsch-Carlson 單調三次插值，避免控制點拉平時產生過衝振鈴 (Overshoot)
    nonisolated func evaluate(at rawX: Float) -> Float {
        let x = max(0.0, min(1.0, rawX))
        let ys = [y0, y1, y2, y3, y4]
        let h: Float = 0.25

        var d = [Float](repeating: 0, count: 4)
        for i in 0..<4 {
            d[i] = (ys[i + 1] - ys[i]) / h
        }

        var m = [Float](repeating: 0, count: 5)
        m[0] = d[0]
        m[4] = d[3]
        for i in 1..<4 {
            if d[i - 1] * d[i] <= 0 {
                m[i] = 0
            } else {
                m[i] = 0.5 * (d[i - 1] + d[i])
            }
        }

        for i in 0..<4 {
            if abs(d[i]) < 1e-6 {
                m[i] = 0
                m[i + 1] = 0
            } else {
                let a = m[i] / d[i]
                let b = m[i + 1] / d[i]
                let norm = a * a + b * b
                if norm > 9.0 {
                    let tau = 3.0 / sqrt(norm)
                    m[i] = tau * a * d[i]
                    m[i + 1] = tau * b * d[i]
                }
            }
        }

        let seg = min(3, max(0, Int(x / h)))
        let x0 = Float(seg) * h
        let t = (x - x0) / h
        let t2 = t * t
        let t3 = t2 * t

        let h00 = 2 * t3 - 3 * t2 + 1
        let h10 = t3 - 2 * t2 + t
        let h01 = -2 * t3 + 3 * t2
        let h11 = t3 - t2

        let val = h00 * ys[seg] + h10 * h * m[seg] + h01 * ys[seg + 1] + h11 * h * m[seg + 1]
        return max(0.0, min(1.0, val))
    }
}

// MARK: - 2. Lightroom 級 8 色相 HSL 混色器模型
enum HSLColorBand: Int, CaseIterable, Identifiable, Equatable, Sendable {
    case red = 0
    case orange = 1
    case yellow = 2
    case green = 3
    case aqua = 4
    case blue = 5
    case purple = 6
    case magenta = 7

    var id: Int { rawValue }

    nonisolated static let centerHues: [Float] = [0, 30, 60, 120, 180, 240, 280, 325]

    nonisolated var centerHueDegrees: Float {
        Self.centerHues[rawValue]
    }

    var swatchColor: Color {
        switch self {
        case .red: return Color(red: 0.95, green: 0.24, blue: 0.24)
        case .orange: return Color(red: 0.96, green: 0.56, blue: 0.16)
        case .yellow: return Color(red: 0.95, green: 0.86, blue: 0.20)
        case .green: return Color(red: 0.25, green: 0.82, blue: 0.36)
        case .aqua: return Color(red: 0.18, green: 0.82, blue: 0.82)
        case .blue: return Color(red: 0.24, green: 0.52, blue: 0.98)
        case .purple: return Color(red: 0.62, green: 0.36, blue: 0.96)
        case .magenta: return Color(red: 0.92, green: 0.28, blue: 0.72)
        }
    }

    func title(lang: AppLanguage) -> String {
        switch self {
        case .red: return lang == .zhHant ? "紅" : "Red"
        case .orange: return lang == .zhHant ? "橙" : "Orange"
        case .yellow: return lang == .zhHant ? "黃" : "Yellow"
        case .green: return lang == .zhHant ? "綠" : "Green"
        case .aqua: return lang == .zhHant ? "青" : "Aqua"
        case .blue: return lang == .zhHant ? "藍" : "Blue"
        case .purple: return lang == .zhHant ? "紫" : "Purple"
        case .magenta: return lang == .zhHant ? "洋紅" : "Magenta"
        }
    }
}

struct HSLBandAdjustment: Equatable, Sendable {
    var hue: Float = 0.0         // -1.0 ... +1.0 (±32°)
    var saturation: Float = 0.0  // -1.0 ... +1.0 (-100% ... +100%)
    var luminance: Float = 0.0   // -1.0 ... +1.0 (-100% ... +100%)

    nonisolated var isModified: Bool {
        abs(hue) > 0.01 || abs(saturation) > 0.01 || abs(luminance) > 0.01
    }
}

// MARK: - 3. 底片銀鹽顆粒預設集
enum FilmGrainPreset: String, CaseIterable, Identifiable, Equatable, Sendable {
    case off
    case fine100
    case classic400
    case rough1600

    var id: String { rawValue }

    func title(lang: AppLanguage) -> String {
        switch self {
        case .off: return lang == .zhHant ? "關閉" : "Off"
        case .fine100: return lang == .zhHant ? "細緻 100" : "Fine 100"
        case .classic400: return lang == .zhHant ? "經典 400" : "Classic 400"
        case .rough1600: return lang == .zhHant ? "粗獷 1600" : "Rough 1600"
        }
    }

    func subtitle(lang: AppLanguage) -> String {
        switch self {
        case .off: return lang == .zhHant ? "純淨無顆粒" : "Clean"
        case .fine100: return lang == .zhHant ? "微粒正片感" : "Micro Slide"
        case .classic400: return lang == .zhHant ? "人文負片銀鹽" : "35mm Negative"
        case .rough1600: return lang == .zhHant ? "高反差街拍粗粒" : "Pushed Grit"
        }
    }

    nonisolated var defaultIntensity: Float {
        switch self {
        case .off: return 0.0
        case .fine100: return 0.30
        case .classic400: return 0.56
        case .rough1600: return 0.82
        }
    }

    nonisolated var baseGrainScale: CGFloat {
        switch self {
        case .off: return 1.0
        case .fine100: return 1.05
        case .classic400: return 1.55
        case .rough1600: return 2.25
        }
    }

    nonisolated var contrastWeight: CGFloat {
        switch self {
        case .off: return 0.32
        case .fine100: return 0.28
        case .classic400: return 0.38
        case .rough1600: return 0.48
        }
    }
}

// MARK: - 4. 完整暗房參數結構
struct PhotoEditParameters: Equatable, Sendable {
    // 光影基礎
    var exposureEV: Float = 0.0
    var contrast: Float = 1.0
    var highlights: Float = 1.0
    var shadows: Float = 0.0
    var saturation: Float = 1.0
    var warmthKelvin: Float = 5200
    var vignette: Float = 0.0
    var underwaterStrength: Float = 0.0  // 0.0 ... 1.0 水下一鍵補色
    var underwaterSubjectMode: Bool = false  // 主體優先（Vision 遮罩）

    // 濾鏡與 3D LUT
    var selectedLUT: LUTItem? = nil
    var lutIntensity: Float = 1.0

    // RGB / R / G / B 曲線
    var curveRGB: ToneCurvePoints = .linear
    var curveRed: ToneCurvePoints = .linear
    var curveGreen: ToneCurvePoints = .linear
    var curveBlue: ToneCurvePoints = .linear

    // 8 色 HSL
    var hslBands: [HSLBandAdjustment] = Array(repeating: HSLBandAdjustment(), count: HSLColorBand.allCases.count)

    // 底片顆粒預設與微調
    var grainPreset: FilmGrainPreset = .off
    var filmGrain: Float = 0.0       // 0.0 ... 1.0
    var grainSizeScale: Float = 1.0  // 0.7 ... 1.8

    // 立體透視（梯形校正）與裁切旋轉
    var verticalKeystone: Float = 0.0    // -1.0 ... +1.0
    var horizontalKeystone: Float = 0.0  // -1.0 ... +1.0
    var straightenDegrees: Float = 0.0   // -15.0 ... +15.0
    var cropRatio: PhotoAspectRatio? = nil
    var quarterTurns: Int = 0

    nonisolated var hasActiveLight: Bool {
        abs(exposureEV) > 0.01 ||
        abs(contrast - 1.0) > 0.01 ||
        abs(highlights - 1.0) > 0.01 ||
        abs(shadows) > 0.01 ||
        abs(saturation - 1.0) > 0.01 ||
        abs(warmthKelvin - 5200) > 25 ||
        vignette > 0.01 ||
        underwaterStrength > 0.01
    }

    nonisolated var hasActiveCurves: Bool {
        curveRGB.isModified || curveRed.isModified || curveGreen.isModified || curveBlue.isModified
    }

    nonisolated var hasActiveHSL: Bool {
        hslBands.contains(where: { $0.isModified })
    }

    nonisolated var hasActiveGrain: Bool {
        filmGrain > 0.01
    }

    nonisolated var hasActiveGeometry: Bool {
        abs(verticalKeystone) > 0.005 ||
        abs(horizontalKeystone) > 0.005 ||
        abs(straightenDegrees) > 0.05 ||
        cropRatio != nil ||
        quarterTurns != 0
    }

    nonisolated var isModified: Bool {
        selectedLUT != nil ||
        hasActiveLight ||
        hasActiveCurves ||
        hasActiveHSL ||
        hasActiveGrain ||
        hasActiveGeometry
    }

    func curve(for channel: ToneCurveChannel) -> ToneCurvePoints {
        switch channel {
        case .rgb: return curveRGB
        case .red: return curveRed
        case .green: return curveGreen
        case .blue: return curveBlue
        }
    }

    mutating func setCurve(_ curve: ToneCurvePoints, for channel: ToneCurveChannel) {
        switch channel {
        case .rgb: curveRGB = curve
        case .red: curveRed = curve
        case .green: curveGreen = curve
        case .blue: curveBlue = curve
        }
    }
}

// MARK: - 5. 純 GPU 零二次銳化暗房影像管線
private enum PhotoEditPipeline {
    static let sharedCIContext: CIContext = {
        if let dev = MTLCreateSystemDefaultDevice() {
            return CIContext(mtlDevice: dev, options: [
                .workingColorSpace: CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB(),
                .cacheIntermediates: false
            ])
        }
        return CIContext(options: [.useSoftwareRenderer: false])
    }()

    /// iOS 17+ Vision 前景主體遮罩（全程本機離線運算），回傳與輸入同尺寸的 0~1 灰階遮罩
    @available(iOS 17.0, *)
    static func makeSubjectMask(from source: CIImage) -> CIImage? {
        let req = VNGenerateForegroundInstanceMaskRequest()
        let handler = VNImageRequestHandler(ciImage: source, options: [:])
        do {
            try handler.perform([req])
            guard let obs = req.results?.first, !obs.allInstances.isEmpty else { return nil }
            let buf = try obs.generateScaledMaskForImage(forInstances: obs.allInstances, from: handler)
            return CIImage(cvPixelBuffer: buf)
        } catch {
            return nil
        }
    }

    /// 主體優先：主體完整補色，背景只保留約 35% 補色維持水藍氛圍
    private static func applyUnderwaterWithMask(
        to img: CIImage,
        strength: Float,
        mask: CIImage
    ) -> CIImage {
        let ext = img.extent
        let subject = applyUnderwaterCorrection(to: img, strength: strength)
        let background = applyUnderwaterCorrection(to: img, strength: strength * 0.35)

        let mExt = mask.extent
        guard mExt.width > 1, mExt.height > 1 else { return subject }
        var m = mask
            .transformed(by: CGAffineTransform(translationX: -mExt.origin.x, y: -mExt.origin.y))
            .transformed(by: CGAffineTransform(scaleX: ext.width / mExt.width, y: ext.height / mExt.height))
        // 羽化邊緣避免主體輪廓出現色塊
        if let blur = CIFilter(name: "CIGaussianBlur") {
            blur.setValue(m.clampedToExtent(), forKey: kCIInputImageKey)
            blur.setValue(max(ext.width, ext.height) * 0.004, forKey: kCIInputRadiusKey)
            if let o = blur.outputImage { m = o.cropped(to: CGRect(origin: .zero, size: ext.size)) }
        }
        guard let blend = CIFilter(name: "CIBlendWithMask") else { return subject }
        blend.setValue(subject, forKey: kCIInputImageKey)
        blend.setValue(background, forKey: kCIInputBackgroundImageKey)
        blend.setValue(m, forKey: kCIInputMaskImageKey)
        return blend.outputImage?.cropped(to: ext) ?? subject
    }

    static func applyEdits(to input: CIImage, params: PhotoEditParameters, subjectMask: CIImage? = nil) -> CIImage {
        var img = normalizeOrigin(input)

        // 0. 水下補色（於原始構圖空間處理，遮罩才能對齊；之後的旋轉與裁切會一併套用）
        if params.underwaterStrength > 0.01 {
            if params.underwaterSubjectMode, let subjectMask {
                img = applyUnderwaterWithMask(to: img, strength: params.underwaterStrength, mask: subjectMask)
            } else {
                img = applyUnderwaterCorrection(to: img, strength: params.underwaterStrength)
            }
        }

        // 1. 90° 旋轉
        for _ in 0..<(params.quarterTurns % 4) {
            img = img.oriented(.right)
        }
        img = normalizeOrigin(img)

        // 2. 立體相片梯形校正 (3D Keystone) 與水平微調旋轉（自動外擴內切無黑邊）
        if abs(params.verticalKeystone) > 0.005 ||
           abs(params.horizontalKeystone) > 0.005 ||
           abs(params.straightenDegrees) > 0.05 {
            img = applyPerspectiveAndStraighten(
                to: img,
                vertical: params.verticalKeystone,
                horizontal: params.horizontalKeystone,
                straightenDegrees: params.straightenDegrees
            )
            img = normalizeOrigin(img)
        }

        // 3. 比例裁切
        if let ratio = params.cropRatio {
            img = MetalCameraRenderer.centerCrop(image: img, portraitWidthToHeight: ratio.portraitWidthToHeight)
            img = normalizeOrigin(img)
        }

        // 4b. 基礎光影與白平衡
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

        // 5. 內建富士/理光/自訂 3D LUT 套用
        if let lutFilter = params.selectedLUT?.makeFilter(intensity: params.lutIntensity) {
            lutFilter.setValue(img, forKey: kCIInputImageKey)
            if let out = lutFilter.outputImage { img = out }
        }

        // 6. RGB/R/G/B 色彩曲線 + 8 色 HSL 混色器（合併為單一 17³ Metal 3D LUT 硬體查表）
        if params.hasActiveCurves || params.hasActiveHSL,
           let gradeFilter = makeCurveAndHSLCubeFilter(params: params) {
            gradeFilter.setValue(img, forKey: kCIInputImageKey)
            if let out = gradeFilter.outputImage { img = out }
        }

        // 7. 光學暗角
        if params.vignette > 0.01, let f = CIFilter(name: "CIVignette") {
            f.setValue(img, forKey: kCIInputImageKey)
            f.setValue(params.vignette, forKey: kCIInputIntensityKey)
            f.setValue(1.35, forKey: kCIInputRadiusKey)
            if let out = f.outputImage { img = out }
        }

        // 8. 解析度自適應底片銀鹽顆粒（預覽與全尺寸匯出顆粒大小一致）
        if params.filmGrain > 0.01,
           let noise = CIFilter(name: "CIRandomGenerator")?.outputImage {
            let ext = img.extent
            let resFactor = max(1.0, max(ext.width, ext.height) / 1400.0)
            let grainScale = max(0.7, resFactor * params.grainPreset.baseGrainScale * CGFloat(params.grainSizeScale))
            let scaledNoise = noise
                .transformed(by: CGAffineTransform(scaleX: grainScale, y: grainScale))
                .cropped(to: ext)

            if let mono = CIFilter(name: "CIColorMatrix") {
                mono.setValue(scaledNoise, forKey: kCIInputImageKey)
                let weight = params.grainPreset.contrastWeight
                let g = CGFloat(params.filmGrain) * weight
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

    private static func applyUnderwaterCorrection(to input: CIImage, strength: Float) -> CIImage {
        let s = max(0.0, min(1.0, strength))
        let ext = input.extent
        guard ext.width > 1, ext.height > 1,
              let avgFilter = CIFilter(name: "CIAreaAverage") else { return input }
        avgFilter.setValue(input, forKey: kCIInputImageKey)
        avgFilter.setValue(CIVector(cgRect: ext), forKey: kCIInputExtentKey)
        guard let avgImage = avgFilter.outputImage else { return input }

        var px = [Float](repeating: 0, count: 4)
        sharedCIContext.render(
            avgImage,
            toBitmap: &px,
            rowBytes: 16,
            bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
            format: .RGBAf,
            colorSpace: nil
        )
        let avgR = max(0.02, px[0])
        let avgG = max(0.02, px[1])
        let avgB = max(0.02, px[2])

        // 紅光增益上限 5x，避免深水區放大雜訊；藍光只做輕微壓制
        let targetRedGain = max(1.0, min(5.0, avgG / avgR))
        let targetBlueGain = max(0.75, min(1.2, avgG / avgB))
        let gR = CGFloat(1.0 + (targetRedGain - 1.0) * s)
        let gB = CGFloat(1.0 + (targetBlueGain - 1.0) * s * 0.6)

        var out = input
        if let m = CIFilter(name: "CIColorMatrix") {
            m.setValue(out, forKey: kCIInputImageKey)
            m.setValue(CIVector(x: gR, y: 0, z: 0, w: 0), forKey: "inputRVector")
            m.setValue(CIVector(x: 0, y: 1, z: 0, w: 0), forKey: "inputGVector")
            m.setValue(CIVector(x: 0, y: 0, z: gB, w: 0), forKey: "inputBVector")
            m.setValue(CIVector(x: 0, y: 0, z: 0, w: 1), forKey: "inputAVector")
            m.setValue(CIVector(x: 0, y: 0, z: 0, w: 0), forKey: "inputBiasVector")
            if let o = m.outputImage { out = o }
        }

        // 去霧感：水中散射造成的低對比，輕微提升對比與飽和
        if let c = CIFilter(name: "CIColorControls") {
            c.setValue(out, forKey: kCIInputImageKey)
            c.setValue(1.0 + 0.14 * s, forKey: kCIInputContrastKey)
            c.setValue(1.0 + 0.10 * s, forKey: kCIInputSaturationKey)
            if let o = c.outputImage { out = o }
        }
        return out.cropped(to: ext)
    }

    private static func normalizeOrigin(_ img: CIImage) -> CIImage {
        let orig = img.extent.origin
        guard orig.x != 0 || orig.y != 0 else { return img }
        return img.transformed(by: CGAffineTransform(translationX: -orig.x, y: -orig.y))
    }

    // MARK: 立體梯形透視校正與無黑邊水平微調
    private static func applyPerspectiveAndStraighten(
        to source: CIImage,
        vertical: Float,
        horizontal: Float,
        straightenDegrees: Float
    ) -> CIImage {
        var img = normalizeOrigin(source)
        let w = img.extent.width
        let h = img.extent.height
        guard w > 8, h > 8 else { return img }
        let targetRect = CGRect(x: 0, y: 0, width: w, height: h)

        if abs(vertical) > 0.005 || abs(horizontal) > 0.005,
           let persp = CIFilter(name: "CIPerspectiveTransform") {
            // 向外延伸目標四邊形頂點，確保原始 [0, W] × [0, H] 100% 落於凸四邊形內部，裁切後零黑邊
            var tl = CGPoint(x: 0, y: h)
            var tr = CGPoint(x: w, y: h)
            var br = CGPoint(x: w, y: 0)
            var bl = CGPoint(x: 0, y: 0)

            let maxDX = w * 0.28
            let maxDY = h * 0.28

            if vertical > 0 {
                let dx = CGFloat(vertical) * maxDX
                let dyLift = dx * 0.32
                tl.x -= dx
                tr.x += dx
                tl.y += dyLift
                tr.y += dyLift
            } else if vertical < 0 {
                let dx = CGFloat(-vertical) * maxDX
                let dyDrop = dx * 0.32
                bl.x -= dx
                br.x += dx
                bl.y -= dyDrop
                br.y -= dyDrop
            }

            if horizontal > 0 {
                let dy = CGFloat(horizontal) * maxDY
                let dxStretch = dy * 0.32
                tr.y += dy
                br.y -= dy
                tr.x += dxStretch
                br.x += dxStretch
            } else if horizontal < 0 {
                let dy = CGFloat(-horizontal) * maxDY
                let dxStretch = dy * 0.32
                tl.y += dy
                bl.y -= dy
                tl.x -= dxStretch
                bl.x -= dxStretch
            }

            persp.setValue(img, forKey: kCIInputImageKey)
            persp.setValue(CIVector(cgPoint: tl), forKey: "inputTopLeft")
            persp.setValue(CIVector(cgPoint: tr), forKey: "inputTopRight")
            persp.setValue(CIVector(cgPoint: br), forKey: "inputBottomRight")
            persp.setValue(CIVector(cgPoint: bl), forKey: "inputBottomLeft")
            if let out = persp.outputImage {
                img = out.cropped(to: targetRect)
            }
        }

        if abs(straightenDegrees) > 0.05 {
            let rad = CGFloat(straightenDegrees) * .pi / 180.0
            let absRad = abs(rad)
            let cosA = cos(absRad)
            let sinA = sin(absRad)
            let scaleNeeded = max(cosA + (h / w) * sinA, cosA + (w / h) * sinA) * 1.002

            let cx = w * 0.5
            let cy = h * 0.5
            var transform = CGAffineTransform(translationX: cx, y: cy)
            transform = transform.rotated(by: rad)
            transform = transform.scaledBy(x: scaleNeeded, y: scaleNeeded)
            transform = transform.translatedBy(x: -cx, y: -cy)

            img = img.transformed(by: transform).cropped(to: targetRect)
        }

        return img
    }

    // MARK: 合併 RGB/R/G/B 曲線與 8 色 HSL 為單一 17³ Metal 3D Color Cube
    private static func makeCurveAndHSLCubeFilter(params: PhotoEditParameters) -> CIFilter? {
        let dim = 17
        let useCurves = params.hasActiveCurves
        let useHSL = params.hasActiveHSL

        var lutRGB = [Float](repeating: 0, count: 256)
        var lutR = [Float](repeating: 0, count: 256)
        var lutG = [Float](repeating: 0, count: 256)
        var lutB = [Float](repeating: 0, count: 256)

        if useCurves {
            for i in 0..<256 {
                let x = Float(i) / 255.0
                lutRGB[i] = params.curveRGB.evaluate(at: x)
                lutR[i] = params.curveRed.evaluate(at: x)
                lutG[i] = params.curveGreen.evaluate(at: x)
                lutB[i] = params.curveBlue.evaluate(at: x)
            }
        }

        @inline(__always)
        func sample1D(_ table: [Float], _ v: Float) -> Float {
            let scaled = max(0.0, min(255.0, v * 255.0))
            let idx = Int(scaled)
            let next = min(255, idx + 1)
            let frac = scaled - Float(idx)
            return table[idx] + (table[next] - table[idx]) * frac
        }

        let bands = params.hslBands
        let centers = HSLColorBand.centerHues
        let denom = Float(dim - 1)
        var cube = [Float](repeating: 0, count: dim * dim * dim * 4)
        var offset = 0

        for bIdx in 0..<dim {
            let b0 = Float(bIdx) / denom
            for gIdx in 0..<dim {
                let g0 = Float(gIdx) / denom
                for rIdx in 0..<dim {
                    var r = Float(rIdx) / denom
                    var g = g0
                    var b = b0

                    if useCurves {
                        r = sample1D(lutRGB, sample1D(lutR, r))
                        g = sample1D(lutRGB, sample1D(lutG, g))
                        b = sample1D(lutRGB, sample1D(lutB, b))
                    }

                    if useHSL && bands.count == 8 {
                        let (h, s, l) = rgbToHSL(r: r, g: g, b: b)
                        if s > 0.004 {
                            // 找出色相所在的相鄰兩組色帶區間，餘弦平滑插值權重和恆為 1.0
                            var segA = 7
                            var segB = 0
                            var span: Float = 360.0 - centers[7]
                            var local = h - centers[7]
                            if local < 0 { local += 360.0 }

                            for k in 0..<7 {
                                if h >= centers[k] && h < centers[k + 1] {
                                    segA = k
                                    segB = k + 1
                                    span = centers[k + 1] - centers[k]
                                    local = h - centers[k]
                                    break
                                }
                            }

                            let t = max(0.0, min(1.0, local / max(1.0, span)))
                            let wB = 0.5 - 0.5 * cos(Float.pi * t)
                            let wA = 1.0 - wB

                            let adjA = bands[segA]
                            let adjB = bands[segB]
                            let dHue = adjA.hue * wA + adjB.hue * wB
                            let dSat = adjA.saturation * wA + adjB.saturation * wB
                            let dLum = adjA.luminance * wA + adjB.luminance * wB

                            if abs(dHue) > 0.002 || abs(dSat) > 0.002 || abs(dLum) > 0.002 {
                                let chromaGate = min(1.0, s / 0.12)
                                var newH = (h + dHue * 32.0).truncatingRemainder(dividingBy: 360.0)
                                if newH < 0 { newH += 360.0 }

                                let newS: Float
                                if dSat >= 0 {
                                    newS = min(1.0, s + s * (1.0 - s) * dSat * 1.55 * chromaGate)
                                } else {
                                    newS = max(0.0, s * (1.0 + dSat))
                                }

                                let effLum = dLum * 0.42 * chromaGate * min(1.0, s * 1.5)
                                let newL: Float
                                if effLum >= 0 {
                                    newL = min(1.0, l + (1.0 - l) * effLum)
                                } else {
                                    newL = max(0.0, l * (1.0 + effLum))
                                }

                                let rgbOut = hslToRGB(h: newH, s: newS, l: newL)
                                r = rgbOut.0
                                g = rgbOut.1
                                b = rgbOut.2
                            }
                        }
                    }

                    cube[offset] = max(0.0, min(1.0, r))
                    cube[offset + 1] = max(0.0, min(1.0, g))
                    cube[offset + 2] = max(0.0, min(1.0, b))
                    cube[offset + 3] = 1.0
                    offset += 4
                }
            }
        }

        let cubeData = cube.withUnsafeBufferPointer { Data(buffer: $0) }
        guard let filter = CIFilter(name: "CIColorCubeWithColorSpace") else { return nil }
        filter.setValue(dim, forKey: "inputCubeDimension")
        filter.setValue(cubeData, forKey: "inputCubeData")
        filter.setValue(
            CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB(),
            forKey: "inputColorSpace"
        )
        return filter
    }

    private static func rgbToHSL(r: Float, g: Float, b: Float) -> (Float, Float, Float) {
        let maxC = max(r, max(g, b))
        let minC = min(r, min(g, b))
        let l = (maxC + minC) * 0.5
        let delta = maxC - minC
        guard delta > 1e-5 else { return (0, 0, l) }

        let s = l > 0.5 ? delta / max(1e-5, 2.0 - maxC - minC) : delta / max(1e-5, maxC + minC)
        var h: Float
        if maxC == r {
            h = ((g - b) / delta).truncatingRemainder(dividingBy: 6.0)
        } else if maxC == g {
            h = ((b - r) / delta) + 2.0
        } else {
            h = ((r - g) / delta) + 4.0
        }
        h *= 60.0
        if h < 0 { h += 360.0 }
        return (h, max(0, min(1, s)), max(0, min(1, l)))
    }

    private static func hslToRGB(h: Float, s: Float, l: Float) -> (Float, Float, Float) {
        guard s > 1e-5 else { return (l, l, l) }
        let c = (1.0 - abs(2.0 * l - 1.0)) * s
        let hp = h / 60.0
        let x = c * (1.0 - abs(hp.truncatingRemainder(dividingBy: 2.0) - 1.0))
        let m = l - c * 0.5

        let r1: Float
        let g1: Float
        let b1: Float
        switch hp {
        case 0..<1: (r1, g1, b1) = (c, x, 0)
        case 1..<2: (r1, g1, b1) = (x, c, 0)
        case 2..<3: (r1, g1, b1) = (0, c, x)
        case 3..<4: (r1, g1, b1) = (0, x, c)
        case 4..<5: (r1, g1, b1) = (x, 0, c)
        default:    (r1, g1, b1) = (c, 0, x)
        }
        return (r1 + m, g1 + m, b1 + m)
    }

    static func encodeJPEG(ciImage: CIImage, params: PhotoEditParameters, quality: CGFloat, subjectMask: CIImage? = nil) -> Data? {
        let finalCI = applyEdits(to: ciImage, params: params, subjectMask: subjectMask)
        let colorSpace = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
        return sharedCIContext.jpegRepresentation(
            of: finalCI,
            colorSpace: colorSpace,
            options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: quality]
        )
    }

    static nonisolated func saveEditedJPEGToPhotos(_ jpegData: Data) async -> String? {
        let idBox = SendableAssetIDBox()
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let req = PHAssetCreationRequest.forAsset()
                let opts = PHAssetResourceCreationOptions()
                opts.uniformTypeIdentifier = "public.jpeg"
                opts.originalFilename = "ZSC_EDIT_\(Int(Date().timeIntervalSince1970)).JPG"
                req.addResource(with: .photo, data: jpegData, options: opts)
                idBox.localID = req.placeholderForCreatedAsset?.localIdentifier
            }
            return idBox.localID
        } catch {
            return nil
        }
    }
}

// MARK: - 6. 暗房工具分頁與參數索引
private enum EditorTab: String, CaseIterable, Identifiable {
    case lut
    case adjust
    case curve
    case hsl
    case grain
    case geometry

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .lut: return "camera.filters"
        case .adjust: return "sun.max"
        case .curve: return "point.topleft.down.curvedto.point.bottomright.up"
        case .hsl: return "paintpalette"
        case .grain: return "circle.dotted"
        case .geometry: return "perspective"
        }
    }

    func title(lang: AppLanguage) -> String {
        switch self {
        case .lut: return lang == .zhHant ? "濾鏡" : "LUT"
        case .adjust: return lang == .zhHant ? "光影" : "Light"
        case .curve: return lang == .zhHant ? "曲線" : "Curve"
        case .hsl: return "HSL"
        case .grain: return lang == .zhHant ? "顆粒" : "Grain"
        case .geometry: return lang == .zhHant ? "幾何" : "Geo"
        }
    }

    func isActive(in params: PhotoEditParameters) -> Bool {
        switch self {
        case .lut: return params.selectedLUT != nil
        case .adjust: return params.hasActiveLight
        case .curve: return params.hasActiveCurves
        case .hsl: return params.hasActiveHSL
        case .grain: return params.hasActiveGrain
        case .geometry: return params.hasActiveGeometry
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
    case underwater

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .underwater: return "water.waves"
        case .exposure: return "plusminus.circle"
        case .contrast: return "circle.lefthalf.filled"
        case .highlights: return "sun.max"
        case .shadows: return "moon"
        case .warmth: return "thermometer.medium"
        case .saturation: return "drop"
        case .vignette: return "camera.aperture"
        }
    }

    func title(lang: AppLanguage) -> String {
        switch self {
        case .underwater: return lang == .zhHant ? "水下補色" : "Underwater"
        case .exposure: return lang == .zhHant ? "曝光" : "Exposure"
        case .contrast: return lang == .zhHant ? "對比" : "Contrast"
        case .highlights: return lang == .zhHant ? "高光" : "Highlights"
        case .shadows: return lang == .zhHant ? "陰影" : "Shadows"
        case .warmth: return lang == .zhHant ? "色溫" : "Warmth"
        case .saturation: return lang == .zhHant ? "飽和" : "Saturation"
        case .vignette: return lang == .zhHant ? "暗角" : "Vignette"
        }
    }
}

private enum GeometryControlMode: String, CaseIterable, Identifiable {
    case vertical
    case horizontal
    case straighten

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .vertical: return "trapezoid.and.line.vertical"
        case .horizontal: return "trapezoid.and.line.horizontal"
        case .straighten: return "angle"
        }
    }

    func title(lang: AppLanguage) -> String {
        switch self {
        case .vertical: return lang == .zhHant ? "垂直梯形" : "Vertical"
        case .horizontal: return lang == .zhHant ? "水平梯形" : "Horizontal"
        case .straighten: return lang == .zhHant ? "水平旋轉" : "Straighten"
        }
    }
}

// MARK: - 7. 觸控互動式色彩曲線元件
private struct InteractiveToneCurveGraph: View {
    let activeChannel: ToneCurveChannel
    @Binding var params: PhotoEditParameters
    let onChanged: () -> Void

    @State private var draggingIndex: Int? = nil

    var body: some View {
        GeometryReader { geo in
            let w = max(1, geo.size.width)
            let h = max(1, geo.size.height)
            let activeCurve = params.curve(for: activeChannel)

            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.black.opacity(0.46))

                // 4x4 曝光分區網格與對角基準線
                Path { path in
                    for step in 1..<4 {
                        let xf = w * CGFloat(step) / 4.0
                        let yf = h * CGFloat(step) / 4.0
                        path.move(to: CGPoint(x: xf, y: 0))
                        path.addLine(to: CGPoint(x: xf, y: h))
                        path.move(to: CGPoint(x: 0, y: yf))
                        path.addLine(to: CGPoint(x: w, y: yf))
                    }
                }
                .stroke(Color.white.opacity(0.11), lineWidth: 0.7)

                Path { path in
                    path.move(to: CGPoint(x: 0, y: h))
                    path.addLine(to: CGPoint(x: w, y: 0))
                }
                .stroke(Color.white.opacity(0.18), style: StrokeStyle(lineWidth: 0.9, dash: [4, 4]))

                // 背景顯示其他已修改通道曲線，方便跨通道比對色偏
                ForEach(ToneCurveChannel.allCases) { ch in
                    let chCurve = params.curve(for: ch)
                    if ch != activeChannel && chCurve.isModified {
                        curvePath(for: chCurve, width: w, height: h)
                            .stroke(ch.strokeColor.opacity(0.38), lineWidth: 1.3)
                    }
                }

                // 當前啟用通道樣條曲線
                curvePath(for: activeCurve, width: w, height: h)
                    .stroke(activeChannel.strokeColor, style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))

                // 5 顆控制節點 (x = 0, 0.25, 0.5, 0.75, 1.0)
                ForEach(0..<5, id: \.self) { idx in
                    let px = w * CGFloat(idx) * 0.25
                    let py = h * (1.0 - CGFloat(activeCurve.values[idx]))
                    let isDraggingThis = (draggingIndex == idx)

                    Circle()
                        .fill(isDraggingThis ? Color.yellow : activeChannel.strokeColor)
                        .frame(width: isDraggingThis ? 15 : 11, height: isDraggingThis ? 15 : 11)
                        .overlay(
                            Circle().stroke(Color.black.opacity(0.75), lineWidth: 1.5)
                        )
                        .position(x: px, y: py)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.white.opacity(0.18), lineWidth: 0.8)
            )
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let idx: Int
                        if let existing = draggingIndex {
                            idx = existing
                        } else {
                            let normX = max(0, min(1, value.startLocation.x / w))
                            idx = min(4, max(0, Int((normX * 4.0).rounded())))
                            draggingIndex = idx
                        }
                        let normY = Float(1.0 - max(0.0, min(1.0, value.location.y / h)))
                        var updated = params.curve(for: activeChannel)
                        updated.setPoint(idx, value: normY)
                        params.setCurve(updated, for: activeChannel)
                        onChanged()
                    }
                    .onEnded { _ in
                        draggingIndex = nil
                    }
            )
        }
    }

    private func curvePath(for curve: ToneCurvePoints, width: CGFloat, height: CGFloat) -> Path {
        Path { path in
            let samples = 64
            for i in 0...samples {
                let fx = Float(i) / Float(samples)
                let fy = curve.evaluate(at: fx)
                let pt = CGPoint(
                    x: width * CGFloat(fx),
                    y: height * (1.0 - CGFloat(fy))
                )
                if i == 0 {
                    path.move(to: pt)
                } else {
                    path.addLine(to: pt)
                }
            }
        }
    }
}

// MARK: - 8. 主暗房編輯器視圖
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
    @State private var subjectMaskCI: CIImage? = nil
    @State private var isGeneratingMask = false

    @State private var params = PhotoEditParameters()
    @State private var activeTab: EditorTab = .lut
    @State private var activeAdjustKey: AdjustParameterKey = .exposure
    @State private var activeCurveChannel: ToneCurveChannel = .rgb
    @State private var activeHSLBand: HSLColorBand = .red
    @State private var activeGeoMode: GeometryControlMode = .vertical

    @State private var isComparingOriginal = false
    @State private var isSaving = false
    @State private var isPreparingFrame = false
    @State private var frameExportPayload: FramePayload? = nil
    @State private var saveBanner: String? = nil

    @State private var libraryPickerItem: PhotosPickerItem? = nil

    @State private var showSlotNamingAlert = false
    @State private var slotNameDraft: String = ""

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()

                VStack(spacing: 10) {
                    // 1. 預覽畫布區
                    ZStack {
                        if let displayImg = (isComparingOriginal ? originalPreview : renderedPreview) {
                            Image(uiImage: displayImg)
                                .resizable()
                                .scaledToFit()
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .padding(.horizontal, 10)
                                .overlay {
                                    if activeTab == .geometry && !isComparingOriginal {
                                        geometryAlignmentGrid
                                    }
                                }
                        } else {
                            VStack(spacing: 12) {
                                Image(systemName: "photo.on.rectangle")
                                    .symbolRenderingMode(.monochrome)
                                    .font(.system(size: 38, weight: .light))
                                    .foregroundColor(.yellow.opacity(0.85))
                                Text(settings.tr(
                                    "傳入相片即可套用富士/理光 LUT、色彩曲線、8 色 HSL、銀鹽顆粒與立體梯形校正",
                                    "Import any photo to apply LUTs, Tone Curves, 8-Color HSL, Film Grain & Keystone"
                                ))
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

                    // 2. 下方專業暗房控制甲板
                    if previewSourceCI != nil {
                        editorControlDeck
                            .padding(.horizontal, 12)
                            .padding(.bottom, 10)
                    }
                }
            }
            .navigationTitle(settings.tr("專業零銳化暗房", "Pro Darkroom"))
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
                        Button(settings.tr("全部重設", "Reset")) {
                            params = PhotoEditParameters()
                            updatePreviewImage()
                        }
                        .font(.system(size: 13))
                        .foregroundColor(.orange)
                    }

                    // 邊框匯出：把目前的編輯結果加上邊框與拍攝資訊後另存（不需要先「另存新檔」）
                    Button {
                        prepareFrameExport()
                    } label: {
                        if isPreparingFrame {
                            ProgressView().tint(.white)
                        } else {
                            Image(systemName: "photo.artframe")
                                .symbolRenderingMode(.monochrome)
                                .foregroundColor(.white)
                        }
                    }
                    .disabled(fullSourceCI == nil || isSaving || isPreparingFrame)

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
            .sheet(item: $frameExportPayload) { payload in
                FrameExportView(image: payload.image, info: payload.info, cam: cam, settings: settings)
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

    // 幾何透視對齊輔助格線（僅在切換至「幾何」分頁時疊加顯示，方便校正建築垂直線與水平線）
    private var geometryAlignmentGrid: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            Path { path in
                for i in 1..<6 {
                    let x = w * CGFloat(i) / 6.0
                    let y = h * CGFloat(i) / 6.0
                    path.move(to: CGPoint(x: x, y: 12))
                    path.addLine(to: CGPoint(x: x, y: h - 12))
                    path.move(to: CGPoint(x: 12, y: y))
                    path.addLine(to: CGPoint(x: w - 12, y: y))
                }
            }
            .stroke(Color.yellow.opacity(0.24), style: StrokeStyle(lineWidth: 0.7, dash: [4, 4]))
        }
        .allowsHitTesting(false)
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

    // MARK: - 暗房控制甲板（6 大分頁：濾鏡 / 光影 / 曲線 / HSL / 顆粒 / 幾何）
    private var editorControlDeck: some View {
        VStack(spacing: 11) {
            switch activeTab {
            case .lut:
                lutAndSystemFilterControls
            case .adjust:
                adjustControls
            case .curve:
                toneCurveControls
            case .hsl:
                hslMixerControls
            case .grain:
                filmGrainControls
            case .geometry:
                geometryAndCropControls
            }

            // 6 大專業暗房工具列（含修改狀態圓點指示）
            HStack(spacing: 5) {
                ForEach(EditorTab.allCases) { tab in
                    let sel = (activeTab == tab)
                    let modified = tab.isActive(in: params)
                    Button {
                        activeTab = tab
                    } label: {
                        VStack(spacing: 3) {
                            HStack(spacing: 3) {
                                Image(systemName: tab.symbol)
                                    .symbolRenderingMode(.monochrome)
                                    .font(.system(size: 11, weight: .semibold))
                                if modified {
                                    Circle()
                                        .fill(sel ? Color.black : Color.yellow)
                                        .frame(width: 4.5, height: 4.5)
                                }
                            }
                            Text(tab.title(lang: settings.language))
                                .font(.system(size: 10.5, weight: .bold))
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(sel ? Color.yellow : Color.white.opacity(0.09))
                        .foregroundColor(sel ? .black : .white.opacity(0.9))
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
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

    // MARK: 1) 濾鏡與 3D LUT 面板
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

    // MARK: 2) 光影調色面板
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

            if activeAdjustKey == .underwater {
                Button {
                    toggleSubjectMode()
                } label: {
                    HStack(spacing: 6) {
                        if isGeneratingMask {
                            ProgressView().scaleEffect(0.7)
                        } else {
                            Image(systemName: params.underwaterSubjectMode ? "checkmark.circle.fill" : "person.crop.circle.dashed")
                                .symbolRenderingMode(.monochrome)
                        }
                        Text(settings.tr("主體優先（背景保留水藍）", "Subject First (keep blue water)"))
                            .font(.system(size: 11.5, weight: .bold))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(params.underwaterSubjectMode ? Color.cyan.opacity(0.28) : Color.white.opacity(0.09))
                    .foregroundColor(params.underwaterSubjectMode ? .cyan : .white.opacity(0.85))
                    .clipShape(Capsule())
                }
                .disabled(isGeneratingMask)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 9) {
                    ForEach(AdjustParameterKey.allCases) { key in
                        let sel = (activeAdjustKey == key)
                        Button {
                            activeAdjustKey = key
                        } label: {
                            VStack(spacing: 4) {
                                Image(systemName: key.symbol)
                                    .symbolRenderingMode(.monochrome)
                                    .font(.system(size: 14, weight: .medium))
                                Text(key.title(lang: settings.language))
                                    .font(.system(size: 10, weight: .medium))
                            }
                            .frame(width: 52, height: 46)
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
        case .underwater:
            Slider(value: Binding(
                get: { params.underwaterStrength },
                set: { params.underwaterStrength = $0; updatePreviewImage() }
            ), in: 0.0...1.0).tint(.cyan)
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
        }
    }

    // MARK: 3) RGB / R / G / B 色彩曲線面板
    private var toneCurveControls: some View {
        VStack(spacing: 9) {
            HStack(spacing: 6) {
                ForEach(ToneCurveChannel.allCases) { ch in
                    let sel = (activeCurveChannel == ch)
                    let mod = params.curve(for: ch).isModified
                    Button {
                        activeCurveChannel = ch
                    } label: {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(ch.strokeColor)
                                .frame(width: 7, height: 7)
                            Text(ch.shortLabel(lang: settings.language))
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                            if mod {
                                Text("•")
                                    .font(.system(size: 11, weight: .heavy))
                                    .foregroundColor(.yellow)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(sel ? Color.white.opacity(0.22) : Color.white.opacity(0.08))
                        .foregroundColor(.white)
                        .clipShape(Capsule())
                        .overlay(
                            Capsule().stroke(sel ? ch.strokeColor : Color.clear, lineWidth: 1.1)
                        )
                    }
                }

                Spacer()

                if params.curve(for: activeCurveChannel).isModified {
                    Button {
                        params.setCurve(.linear, for: activeCurveChannel)
                        updatePreviewImage()
                    } label: {
                        Text(settings.tr("重設通道", "Reset"))
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundColor(.orange)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(Color.white.opacity(0.1))
                            .clipShape(Capsule())
                    }
                }
            }

            InteractiveToneCurveGraph(
                activeChannel: activeCurveChannel,
                params: $params,
                onChanged: { updatePreviewImage() }
            )
            .frame(height: 148)

            // 快速底片曲線風格預設
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 7) {
                    curvePresetPill(
                        title: settings.tr("線性標準", "Linear"),
                        preset: .linear
                    )
                    curvePresetPill(
                        title: settings.tr("經典底片 S", "Film S-Curve"),
                        preset: .filmS
                    )
                    curvePresetPill(
                        title: settings.tr("暗部空氣消光", "Matte Fade"),
                        preset: .matteFade
                    )
                    curvePresetPill(
                        title: settings.tr("清透柔高光", "Soft Highlight"),
                        preset: .softHighlight
                    )
                }
            }
        }
    }

    private func curvePresetPill(title: String, preset: ToneCurvePoints) -> some View {
        let current = params.curve(for: activeCurveChannel)
        let isSame = (current == preset)
        return Button {
            params.setCurve(preset, for: activeCurveChannel)
            updatePreviewImage()
        } label: {
            Text(title)
                .font(.system(size: 10.5, weight: .semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(isSame ? Color.yellow.opacity(0.26) : Color.white.opacity(0.09))
                .foregroundColor(isSame ? .yellow : .white.opacity(0.85))
                .clipShape(Capsule())
        }
    }

    // MARK: 4) 8 色相 HSL 混色器面板
    private var hslMixerControls: some View {
        let bandIdx = activeHSLBand.rawValue
        let currentBand = params.hslBands.indices.contains(bandIdx) ? params.hslBands[bandIdx] : HSLBandAdjustment()

        return VStack(spacing: 9) {
            // 8 色相圓鈕列
            HStack(spacing: 0) {
                ForEach(HSLColorBand.allCases) { band in
                    let sel = (activeHSLBand == band)
                    let mod = params.hslBands.indices.contains(band.rawValue) && params.hslBands[band.rawValue].isModified
                    Button {
                        activeHSLBand = band
                    } label: {
                        VStack(spacing: 3) {
                            ZStack {
                                Circle()
                                    .fill(band.swatchColor)
                                    .frame(width: sel ? 24 : 20, height: sel ? 24 : 20)
                                    .overlay(
                                        Circle()
                                            .stroke(sel ? Color.white : Color.black.opacity(0.4), lineWidth: sel ? 2.2 : 1.0)
                                    )
                                if mod {
                                    Circle()
                                        .fill(Color.white)
                                        .frame(width: 5, height: 5)
                                }
                            }
                            Text(band.title(lang: settings.language))
                                .font(.system(size: 9.5, weight: sel ? .bold : .medium))
                                .foregroundColor(sel ? .yellow : .white.opacity(0.75))
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
            }

            // 色相 / 飽和度 / 明度 三軸滑桿
            VStack(spacing: 6) {
                hslSliderRow(
                    label: settings.tr("色相", "Hue"),
                    valueText: String(format: "%+.0f°", currentBand.hue * 32),
                    value: Binding(
                        get: { params.hslBands[bandIdx].hue },
                        set: { params.hslBands[bandIdx].hue = $0; updatePreviewImage() }
                    ),
                    tint: activeHSLBand.swatchColor
                )
                hslSliderRow(
                    label: settings.tr("飽和", "Sat"),
                    valueText: String(format: "%+.0f", currentBand.saturation * 100),
                    value: Binding(
                        get: { params.hslBands[bandIdx].saturation },
                        set: { params.hslBands[bandIdx].saturation = $0; updatePreviewImage() }
                    ),
                    tint: activeHSLBand.swatchColor
                )
                hslSliderRow(
                    label: settings.tr("明度", "Lum"),
                    valueText: String(format: "%+.0f", currentBand.luminance * 100),
                    value: Binding(
                        get: { params.hslBands[bandIdx].luminance },
                        set: { params.hslBands[bandIdx].luminance = $0; updatePreviewImage() }
                    ),
                    tint: activeHSLBand.swatchColor
                )
            }

            if currentBand.isModified {
                HStack {
                    Spacer()
                    Button {
                        params.hslBands[bandIdx] = HSLBandAdjustment()
                        updatePreviewImage()
                    } label: {
                        Text(settings.tr("重設此色相", "Reset Color"))
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundColor(.orange)
                    }
                }
            }
        }
    }

    private func hslSliderRow(
        label: String,
        valueText: String,
        value: Binding<Float>,
        tint: Color
    ) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(.gray)
                .frame(width: 34, alignment: .leading)
            Slider(value: value, in: -1.0...1.0)
                .tint(tint)
            Text(valueText)
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundColor(.white)
                .frame(width: 42, alignment: .trailing)
        }
    }

    // MARK: 5) 底片銀鹽顆粒預設與微調面板
    private var filmGrainControls: some View {
        VStack(spacing: 10) {
            HStack(spacing: 7) {
                ForEach(FilmGrainPreset.allCases) { preset in
                    let sel = (params.grainPreset == preset)
                    Button {
                        params.grainPreset = preset
                        params.filmGrain = preset.defaultIntensity
                        if preset == .off {
                            params.grainSizeScale = 1.0
                        }
                        updatePreviewImage()
                    } label: {
                        VStack(spacing: 2) {
                            Text(preset.title(lang: settings.language))
                                .font(.system(size: 11, weight: .bold))
                            Text(preset.subtitle(lang: settings.language))
                                .font(.system(size: 8.5, weight: .medium))
                                .opacity(0.75)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(sel ? Color.yellow : Color.white.opacity(0.09))
                        .foregroundColor(sel ? .black : .white)
                        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                    }
                }
            }

            HStack(spacing: 8) {
                Text(settings.tr("顆粒強度", "Amount"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.gray)
                    .frame(width: 54, alignment: .leading)
                Slider(value: Binding(
                    get: { params.filmGrain },
                    set: {
                        params.filmGrain = $0
                        if $0 > 0.01 && params.grainPreset == .off {
                            params.grainPreset = .classic400
                        } else if $0 <= 0.01 {
                            params.grainPreset = .off
                        }
                        updatePreviewImage()
                    }
                ), in: 0.0...1.0)
                .tint(.yellow)
                Text("\(Int((params.filmGrain * 100).rounded()))%")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundColor(.yellow)
                    .frame(width: 42, alignment: .trailing)
            }

            if params.filmGrain > 0.01 {
                HStack(spacing: 8) {
                    Text(settings.tr("顆粒粗細", "Size"))
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.gray)
                        .frame(width: 54, alignment: .leading)
                    Slider(value: Binding(
                        get: { params.grainSizeScale },
                        set: { params.grainSizeScale = $0; updatePreviewImage() }
                    ), in: 0.7...1.8)
                    .tint(.yellow)
                    Text(String(format: "%.1fx", params.grainSizeScale))
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundColor(.white)
                        .frame(width: 42, alignment: .trailing)
                }
            }
        }
    }

    // MARK: 6) 立體梯形透視校正與裁切旋轉面板
    private var geometryAndCropControls: some View {
        VStack(spacing: 10) {
            // 透視軸切換 (垂直梯形 / 水平梯形 / 水平微調角度)
            HStack(spacing: 7) {
                ForEach(GeometryControlMode.allCases) { mode in
                    let sel = (activeGeoMode == mode)
                    Button {
                        activeGeoMode = mode
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: mode.symbol)
                                .symbolRenderingMode(.monochrome)
                                .font(.system(size: 11, weight: .semibold))
                            Text(mode.title(lang: settings.language))
                                .font(.system(size: 11, weight: .bold))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 7)
                        .background(sel ? Color.yellow.opacity(0.24) : Color.white.opacity(0.08))
                        .foregroundColor(sel ? .yellow : .white.opacity(0.85))
                        .clipShape(Capsule())
                    }
                }
            }

            // 當前幾何軸滑桿與一鍵歸零
            HStack(spacing: 8) {
                switch activeGeoMode {
                case .vertical:
                    Slider(value: Binding(
                        get: { params.verticalKeystone },
                        set: { params.verticalKeystone = $0; updatePreviewImage() }
                    ), in: -1.0...1.0).tint(.yellow)
                    Text(String(format: "%+.0f", params.verticalKeystone * 100))
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundColor(.yellow)
                        .frame(width: 44, alignment: .trailing)
                    if abs(params.verticalKeystone) > 0.005 {
                        Button("0") {
                            params.verticalKeystone = 0
                            updatePreviewImage()
                        }
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(.orange)
                    }

                case .horizontal:
                    Slider(value: Binding(
                        get: { params.horizontalKeystone },
                        set: { params.horizontalKeystone = $0; updatePreviewImage() }
                    ), in: -1.0...1.0).tint(.yellow)
                    Text(String(format: "%+.0f", params.horizontalKeystone * 100))
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundColor(.yellow)
                        .frame(width: 44, alignment: .trailing)
                    if abs(params.horizontalKeystone) > 0.005 {
                        Button("0") {
                            params.horizontalKeystone = 0
                            updatePreviewImage()
                        }
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(.orange)
                    }

                case .straighten:
                    Slider(value: Binding(
                        get: { params.straightenDegrees },
                        set: { params.straightenDegrees = $0; updatePreviewImage() }
                    ), in: -15.0...15.0).tint(.yellow)
                    Text(String(format: "%+.1f°", params.straightenDegrees))
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundColor(.yellow)
                        .frame(width: 48, alignment: .trailing)
                    if abs(params.straightenDegrees) > 0.05 {
                        Button("0°") {
                            params.straightenDegrees = 0
                            updatePreviewImage()
                        }
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(.orange)
                    }
                }
            }

            // 90° 旋轉與畫幅比例裁切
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
                    .font(.system(size: 11.5, weight: .bold))
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7)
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
                            Text(settings.tr("原始比例", "Original"))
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

    private func toggleSubjectMode() {
        if params.underwaterSubjectMode {
            params.underwaterSubjectMode = false
            updatePreviewImage()
            return
        }
        if subjectMaskCI != nil {
            params.underwaterSubjectMode = true
            updatePreviewImage()
            return
        }
        guard #available(iOS 17.0, *), let base = previewSourceCI, !isGeneratingMask else {
            showTemporaryBanner(settings.tr("此功能需要 iOS 17 以上", "Requires iOS 17+"))
            return
        }
        isGeneratingMask = true
        let box = SendableCIImageBox(ciImage: base)
        Task { @MainActor in
            let result = await Task.detached(priority: .userInitiated) { () -> SendableCIImageBox? in
                guard let m = PhotoEditPipeline.makeSubjectMask(from: box.ciImage) else { return nil }
                // 先渲染成點陣圖，避免之後重複觸發 Vision 運算
                let ctx = PhotoEditPipeline.sharedCIContext
                if let cg = ctx.createCGImage(m, from: m.extent) {
                    return SendableCIImageBox(ciImage: CIImage(cgImage: cg))
                }
                return SendableCIImageBox(ciImage: m)
            }.value
            isGeneratingMask = false
            if let result {
                subjectMaskCI = result.ciImage
                params.underwaterSubjectMode = true
                updatePreviewImage()
            } else {
                showTemporaryBanner(settings.tr("未偵測到明確主體", "No clear subject found"))
            }
        }
    }

    private func setWorkingCIBuffers(_ fullCI: CIImage) {
        subjectMaskCI = nil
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
        let processed = PhotoEditPipeline.applyEdits(to: base, params: params, subjectMask: subjectMaskCI)
        renderedPreview = renderUIImage(from: processed)
    }

    private func renderUIImage(from ciImage: CIImage) -> UIImage? {
        guard let cg = PhotoEditPipeline.sharedCIContext.createCGImage(ciImage, from: ciImage.extent) else {
            return nil
        }
        return UIImage(cgImage: cg)
    }

    private func prepareFrameExport() {
        guard let full = fullSourceCI, !isPreparingFrame else { return }
        isPreparingFrame = true
        let currentParams = params
        let ciBox = SendableCIImageBox(ciImage: full)
        let maskBox = subjectMaskCI.map { SendableCIImageBox(ciImage: $0) }
        let filterName = currentParams.selectedLUT?.name
        let originalData = initialRawData

        Task { @MainActor in
            let jpegData = await Task.detached(priority: .userInitiated) {
                PhotoEditPipeline.encodeJPEG(ciImage: ciBox.ciImage, params: currentParams, quality: 0.95, subjectMask: maskBox?.ciImage)
            }.value

            guard let jpegData, let edited = UIImage(data: jpegData) else {
                isPreparingFrame = false
                return
            }

            // 編輯後的 JPEG 沒有 EXIF，所以拍攝資訊改讀原始照片
            var info = FrameExporter.info(fromData: originalData)
            if info.cameraModel == nil { info.cameraModel = "ZeroSharpenCam" }
            if let filterName, !filterName.isEmpty { info.filterName = filterName }
            if info.date == nil { info.date = Date() }

            frameExportPayload = FramePayload(image: edited, info: info)
            isPreparingFrame = false
        }
    }

    private func exportAndSaveEditedPhoto() {
        guard let full = fullSourceCI else { return }
        isSaving = true
        let currentParams = params
        let quality = settings.jpegQuality.compressionValue
        let lang = settings.language
        let ciBox = SendableCIImageBox(ciImage: full)
        let maskBox = subjectMaskCI.map { SendableCIImageBox(ciImage: $0) }
        let wasRaw = isRawSource

        Task { @MainActor in
            let jpegData = await Task.detached(priority: .userInitiated) {
                PhotoEditPipeline.encodeJPEG(ciImage: ciBox.ciImage, params: currentParams, quality: quality, subjectMask: maskBox?.ciImage)
            }.value

            guard let jpegData, let editedUI = UIImage(data: jpegData) else {
                isSaving = false
                return
            }

            let pixelW = Int(editedUI.size.width * editedUI.scale)
            let pixelH = Int(editedUI.size.height * editedUI.scale)
            let lutLabel = currentParams.selectedLUT?.name ?? (lang == .zhHant ? "暗房調色" : "EDITED")

            // 先寫入系統相簿並取得 PHAsset.localIdentifier，確保重開 App 後零重複空間持久保留
            let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            var savedAssetID: String? = nil
            if status == .authorized || status == .limited {
                savedAssetID = await PhotoEditPipeline.saveEditedJPEGToPhotos(jpegData)
            }

            let editedSummary = CapturedPhotoSummary(
                previewImage: editedUI,
                rawImageData: jpegData,
                assetLocalIdentifier: savedAssetID,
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

            cam.appendGalleryItem(editedSummary)
            onSavedEditedSummary?(editedSummary)
            isSaving = false

            if savedAssetID != nil {
                showTemporaryBanner(lang == .zhHant ? "✓ 已同步存入 App 相片集與手機相簿" : "✓ Saved to App & iOS Photos")
            } else if status == .authorized || status == .limited {
                showTemporaryBanner(lang == .zhHant ? "已存入 App 相片集（系統相簿寫入失敗）" : "Saved in App Gallery")
            } else {
                showTemporaryBanner(lang == .zhHant ? "✓ 已存入 App 相片集（開啟相簿權限可同步至系統相簿）" : "✓ Saved in App Gallery")
            }
        }
    }

    private func formattedAdjustReadout(for key: AdjustParameterKey) -> String {
        switch key {
        case .underwater: return String(format: "%.0f%%", params.underwaterStrength * 100)
        case .exposure: return String(format: "%+.2f EV", params.exposureEV)
        case .contrast: return String(format: "%+.0f%%", (params.contrast - 1.0) * 100)
        case .highlights: return String(format: "%.0f%%", params.highlights * 100)
        case .shadows: return String(format: "%+.0f%%", params.shadows * 100)
        case .warmth: return "\(Int(params.warmthKelvin.rounded()))K"
        case .saturation: return String(format: "%+.0f%%", (params.saturation - 1.0) * 100)
        case .vignette: return String(format: "%.0f%%", (params.vignette / 1.5) * 100)
        }
    }
}