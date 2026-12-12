import Foundation
import CoreImage
import UIKit

enum LUTSourceKind: String, Sendable, Hashable {
    case builtIn
    case systemFilter
    case customStyle
    case cubeFile
}

/// 內建 Apple CoreImage 系統相片濾鏡（統一賦予 3 個英文字母帥氣代號）
enum SystemPhotoFilterPreset: String, CaseIterable, Identifiable, Sendable {
    case chrome = "CIPhotoEffectChrome"
    case fade = "CIPhotoEffectFade"
    case instant = "CIPhotoEffectInstant"
    case process = "CIPhotoEffectProcess"
    case transfer = "CIPhotoEffectTransfer"
    case noir = "CIPhotoEffectNoir"
    case tonal = "CIPhotoEffectTonal"

    var id: String { rawValue }

    var codeName: String {
        switch self {
        case .chrome: return "CHR"
        case .fade: return "FDE"
        case .instant: return "INS"
        case .process: return "PRC"
        case .transfer: return "TRF"
        case .noir: return "NOR"
        case .tonal: return "TNL"
        }
    }

    func subtitle(lang: AppLanguage) -> String {
        switch self {
        case .chrome: return lang == .zhHant ? "正片" : "Chrome"
        case .fade: return lang == .zhHant ? "褪色" : "Fade"
        case .instant: return lang == .zhHant ? "拍立得" : "Instant"
        case .process: return lang == .zhHant ? "冷調" : "Process"
        case .transfer: return lang == .zhHant ? "暖調" : "Transfer"
        case .noir: return lang == .zhHant ? "濃黑" : "Noir"
        case .tonal: return lang == .zhHant ? "灰階" : "Tonal"
        }
    }
}

struct CustomStyleMeta: Codable, Hashable, Sendable {
    let filename: String
    var name: String
    let createdAt: Date
}

struct LUTItem: Identifiable, Hashable, Sendable {
    let id: String
    var name: String
    let subtitle: String?
    let dimension: Int
    let cubeData: Data
    let sourceKind: LUTSourceKind
    let fileURL: URL?

    var isRemovable: Bool {
        sourceKind == .customStyle || sourceKind == .cubeFile
    }

    func makeFilter(intensity: Float = 1.0) -> CIFilter? {
        let clamped = max(0.0, min(1.0, intensity))
        guard clamped > 0.005 else { return nil }

        let activeData: Data
        if clamped >= 0.995 {
            activeData = cubeData
        } else {
            activeData = Self.blendWithIdentity(cubeData: cubeData, dimension: dimension, intensity: clamped)
        }

        return CIFilter(name: "CIColorCubeWithColorSpace", parameters: [
            "inputCubeDimension": dimension,
            "inputCubeData": activeData,
            "inputColorSpace": CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
        ])
    }

    private static func blendWithIdentity(cubeData: Data, dimension: Int, intensity: Float) -> Data {
        let totalFloats = dimension * dimension * dimension * 4
        var result = [Float](repeating: 1.0, count: totalFloats)
        let denom = Float(max(1, dimension - 1))

        cubeData.withUnsafeBytes { rawBuf in
            guard let src = rawBuf.bindMemory(to: Float.self).baseAddress else { return }
            var idx = 0
            for b in 0..<dimension {
                let idB = Float(b) / denom
                for g in 0..<dimension {
                    let idG = Float(g) / denom
                    for r in 0..<dimension {
                        let idR = Float(r) / denom
                        result[idx]     = idR + (src[idx]     - idR) * intensity
                        result[idx + 1] = idG + (src[idx + 1] - idG) * intensity
                        result[idx + 2] = idB + (src[idx + 2] - idB) * intensity
                        result[idx + 3] = 1.0
                        idx += 4
                    }
                }
            }
        }
        return result.withUnsafeBufferPointer { Data(buffer: $0) }
    }
}

enum LUTManager {
    static let maxCustomStyleCount = 5

    /// 內建濾鏡（10 款）：
    /// 富士 ETERNA 電影感 / Classic Chrome / Classic Neg / Velvia / ACROS 黑白、
    /// 理光 GR 正片 / 負片 / 高反差黑白、拍立得 (PLD)、日系清透 (AIR)
    static let baseLUTKeepCodes: Set<String> = ["ETN", "FCC", "FCN", "VEL", "ACR", "RGP", "RGN", "RGB", "PLD", "AIR"]
    private static let maxAllowedCubeFileBytes = 12 * 1024 * 1024
    private static let maxAllowedCubeDimension = 65
    private static let customMetaDefaultsKey = "zsc_custom_styles_meta_v2"

    private static var userLUTDirectory: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("UserLUTs", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try? FileManager.default.createDirectory(
                at: dir,
                withIntermediateDirectories: true,
                attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication]
            )
        }
        return dir
    }

    // MARK: - 濾鏡清單：使用者隱藏的項目（只影響相機轉盤，不會刪除檔案，可隨時重新顯示）
    private static let hiddenLUTIDsDefaultsKey = "zsc_hidden_lut_ids_v1"

    static func loadHiddenLUTIDs() -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: hiddenLUTIDsDefaultsKey) ?? [])
    }

    static func saveHiddenLUTIDs(_ ids: Set<String>) {
        UserDefaults.standard.set(Array(ids).sorted(), forKey: hiddenLUTIDsDefaultsKey)
    }

    static func loadCustomStyleMetas() -> [CustomStyleMeta] {
        guard let data = UserDefaults.standard.data(forKey: customMetaDefaultsKey),
              let decoded = try? JSONDecoder().decode([CustomStyleMeta].self, from: data) else {
            return []
        }
        return decoded.filter {
            FileManager.default.fileExists(atPath: userLUTDirectory.appendingPathComponent($0.filename).path)
        }
    }

    private static func saveCustomStyleMetas(_ metas: [CustomStyleMeta]) {
        if let data = try? JSONEncoder().encode(metas) {
            UserDefaults.standard.set(data, forKey: customMetaDefaultsKey)
        }
    }

    static func customStyleCount() -> Int {
        loadCustomStyleMetas().count
    }

    static func oldestCustomStyleMeta() -> CustomStyleMeta? {
        loadCustomStyleMetas().first
    }

    static func suggestedNextCustomStyleCode() -> String {
        let metas = loadCustomStyleMetas()
        let activeMetas = metas.count >= maxCustomStyleCount ? Array(metas.dropFirst()) : metas
        let used = Set(activeMetas.map { $0.name.uppercased() })
        for idx in 1...maxCustomStyleCount {
            let candidate = String(format: "C%02d", idx)
            if !used.contains(candidate) {
                return candidate
            }
        }
        return String(format: "C%02d", min(maxCustomStyleCount, activeMetas.count + 1))
    }

    static func purgeStaleTemporaryMediaFiles() {
        let tmp = FileManager.default.temporaryDirectory
        guard let urls = try? FileManager.default.contentsOfDirectory(at: tmp, includingPropertiesForKeys: nil) else {
            return
        }
        for url in urls where url.lastPathComponent.hasPrefix("ZSC_VID_") || url.lastPathComponent.hasPrefix("ZSC_SHARE_") {
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// 載入無限循環捲軸順序：
    /// [官方富士 ETERNA / ETERNA-BB + 精選富士與理光 GR 街拍底片 -> 系統 3 字母濾鏡 (CHR...TNL) -> 外部 .cube -> 自訂風格 (排在環尾端，緊貼在 index 0「原圖」左方！)]
    static func loadAllLUTs(lang: AppLanguage = .zhHant) -> [LUTItem] {
        var items: [LUTItem] = []

        // 1. Bundle 內建官方富士 3D LUT (經 F-Log/F-Gamut 校準轉換之 ETN.cube / EBB.cube) 及其他隨附 .cube
        var handledBundleFiles = Set<String>()
        let officialBundledMeta: [(file: String, code: String, zh: String, en: String)] = [
            ("ETN", "ETN", "富士 官方 ETERNA", "Fuji Official Eterna"),
            ("XME", "XME", "富士 X-M5 ETERNA", "Fuji X-M5 Eterna"),
            ("EBB", "EBB", "富士官方 ETERNA 跳漂", "Fuji Eterna Bleach"),
            ("WDR", "WDR", "富士官方 WDR 寬動態", "Fuji Official WDR")
        ]
        for entry in officialBundledMeta {
            if let url = Bundle.main.url(forResource: entry.file, withExtension: "cube"),
               let parsed = parseCubeFile(
                   at: url,
                   sourceKind: .builtIn,
                   overrideDisplayName: entry.code,
                   subtitle: lang == .zhHant ? entry.zh : entry.en
               ) {
                items.append(parsed)
                handledBundleFiles.insert(url.lastPathComponent)
            }
        }

        // 2. 內建富士 (Fujifilm) 與理光 (Ricoh GR) 街拍底片模擬陣容
        items.append(contentsOf: buildFilmPresetLUTs(lang: lang))

        // 3. 其他 Bundle 內建 .cube（若有額外放入）
        if let bundleURLs = Bundle.main.urls(forResourcesWithExtension: "cube", subdirectory: nil) {
            let bundled = bundleURLs
                .filter { !handledBundleFiles.contains($0.lastPathComponent) }
                .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
                .compactMap { parseCubeFile(at: $0, sourceKind: .builtIn) }
            items.append(contentsOf: bundled)
        }

        // 4. 系統 CoreImage 經典濾鏡 (3 字母代號：CHR / FDE / INS / PRC / TRF / NOR / TNL)
        items.append(contentsOf: buildSystemPhotoFilterLUTs(lang: lang))

        // 基礎濾鏡只保留精選的 10 款（加上最多 5 組自訂風格），其餘不顯示。
        // 想增減請修改 `baseLUTKeepCodes`（以 3 字母代號比對）；系統 CoreImage 濾鏡已不再列出。
        items = items.filter { $0.sourceKind == .builtIn && baseLUTKeepCodes.contains($0.name.uppercased()) }

        let metas = loadCustomStyleMetas()
        let customFilenames = Set(metas.map(\.filename))

        // 4. 外部匯入的 .cube 檔案
        if let userURLs = try? FileManager.default.contentsOfDirectory(
            at: userLUTDirectory,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) {
            let extra = userURLs
                .filter {
                    $0.pathExtension.lowercased() == "cube" &&
                    !customFilenames.contains($0.lastPathComponent)
                }
                .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
                .compactMap { parseCubeFile(at: $0, sourceKind: .cubeFile) }
            items.append(contentsOf: extra)
        }

        // 5. 自訂風格（最多 5 組）：置於環狀陣列末端，使最新增加的自訂風格直接出現在「原圖」正左方 (-1..-5)
        let customItems: [LUTItem] = metas.compactMap { meta in
            let url = userLUTDirectory.appendingPathComponent(meta.filename)
            return parseCubeFile(
                at: url,
                sourceKind: .customStyle,
                overrideDisplayName: meta.name,
                subtitle: lang == .zhHant ? "自訂" : "Custom"
            )
        }
        items.append(contentsOf: customItems)

        return items
    }

    /// 新增參考照片自訂風格（上限 5 組；超過時依上傳先後順序自動覆蓋最早建立的一組，新增後排在原圖正左方）
    static func addCustomStyleFromPhoto(
        _ image: UIImage,
        customName: String?,
        allowOverwriteOldest: Bool = true,
        lang: AppLanguage
    ) throws -> (item: LUTItem, overwrittenName: String?) {
        guard let cgImage = image.cgImage else {
            throw NSError(domain: "LUTManager", code: -2, userInfo: [
                NSLocalizedDescriptionKey: lang == .zhHant ? "無法讀取照片像素" : "Cannot read photo pixels"
            ])
        }
        return try addCustomStyleFromCGImage(
            cgImage,
            customName: customName,
            allowOverwriteOldest: allowOverwriteOldest,
            lang: lang
        )
    }

    static func addCustomStyleFromCGImage(
        _ cgImage: CGImage,
        customName: String?,
        allowOverwriteOldest: Bool = true,
        lang: AppLanguage
    ) throws -> (item: LUTItem, overwrittenName: String?) {
        if loadCustomStyleMetas().count >= maxCustomStyleCount && !allowOverwriteOldest {
            throw NSError(domain: "LUTManager", code: -20, userInfo: [
                NSLocalizedDescriptionKey: lang == .zhHant
                    ? "自訂風格最多儲存 \(maxCustomStyleCount) 組（可選取風格點選垃圾桶刪除）"
                    : "Maximum \(maxCustomStyleCount) custom styles reached"
            ])
        }

        let cubeContent = try StyleFitter.extractSingleStyleCube(from: cgImage, lang: lang)
        return try addCustomStyleFromCubeContent(
            cubeContent,
            customName: customName,
            allowOverwriteOldest: allowOverwriteOldest,
            lang: lang
        )
    }

    /// 以「已經產生好的 .cube 文字」建立自訂風格（單張提取、配對校準共用）
    static func addCustomStyleFromCubeContent(
        _ cubeContent: String,
        customName: String?,
        allowOverwriteOldest: Bool = true,
        lang: AppLanguage
    ) throws -> (item: LUTItem, overwrittenName: String?) {
        var metas = loadCustomStyleMetas()
        if metas.count >= maxCustomStyleCount && !allowOverwriteOldest {
            throw NSError(domain: "LUTManager", code: -20, userInfo: [
                NSLocalizedDescriptionKey: lang == .zhHant
                    ? "自訂風格最多儲存 \(maxCustomStyleCount) 組（可選取風格點選垃圾桶刪除）"
                    : "Maximum \(maxCustomStyleCount) custom styles reached"
            ])
        }

        let filename = "custom_\(Int(Date().timeIntervalSince1970 * 1000)).cube"
        let destURL = userLUTDirectory.appendingPathComponent(filename)

        guard let utf8Data = cubeContent.data(using: .utf8) else {
            throw NSError(domain: "LUTManager", code: -4, userInfo: [
                NSLocalizedDescriptionKey: "編碼風格檔失敗"
            ])
        }
        try utf8Data.write(to: destURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])

        var overwrittenOldestName: String? = nil
        while metas.count >= maxCustomStyleCount {
            let oldest = metas.removeFirst()
            if overwrittenOldestName == nil {
                overwrittenOldestName = oldest.name
            }
            let oldestURL = userLUTDirectory.appendingPathComponent(oldest.filename)
            try? FileManager.default.removeItem(at: oldestURL)
        }

        let usedCodes = Set(metas.map { $0.name.uppercased() })
        let fallbackCode = (1...maxCustomStyleCount)
            .map { String(format: "C%02d", $0) }
            .first(where: { !usedCodes.contains($0) }) ?? String(format: "C%02d", min(maxCustomStyleCount, metas.count + 1))

        let trimmed = (customName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let displayTitle = trimmed.isEmpty ? fallbackCode : String(trimmed.prefix(10))

        // 附加至末端，使環狀索引 -1（原圖正左方）永遠是最新加入的風格！
        metas.append(CustomStyleMeta(filename: filename, name: displayTitle, createdAt: Date()))
        saveCustomStyleMetas(metas)

        guard let item = parseCubeFile(
            at: destURL,
            sourceKind: .customStyle,
            overrideDisplayName: displayTitle,
            subtitle: lang == .zhHant ? "自訂" : "Custom"
        ) else {
            throw NSError(domain: "LUTManager", code: -5, userInfo: [
                NSLocalizedDescriptionKey: "建立自訂風格失敗"
            ])
        }
        return (item, overwrittenOldestName)
    }

    static func renameCustomStyle(_ item: LUTItem, newName: String) {
        guard item.sourceKind == .customStyle, let fname = item.fileURL?.lastPathComponent else { return }
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var metas = loadCustomStyleMetas()
        if let idx = metas.firstIndex(where: { $0.filename == fname }) {
            metas[idx].name = String(trimmed.prefix(10))
            saveCustomStyleMetas(metas)
        }
    }

    static func importCubeFile(from sourceURL: URL) throws -> LUTItem {
        let accessed = sourceURL.startAccessingSecurityScopedResource()
        defer {
            if accessed { sourceURL.stopAccessingSecurityScopedResource() }
        }

        let resourceValues = try? sourceURL.resourceValues(forKeys: [.fileSizeKey])
        if let fileSize = resourceValues?.fileSize, fileSize > maxAllowedCubeFileBytes {
            throw NSError(domain: "LUTManager", code: -10, userInfo: [
                NSLocalizedDescriptionKey: ".cube 檔案超過 12MB 安全上限"
            ])
        }

        let rawData = try Data(contentsOf: sourceURL)
        guard rawData.count <= maxAllowedCubeFileBytes else {
            throw NSError(domain: "LUTManager", code: -10, userInfo: [
                NSLocalizedDescriptionKey: ".cube 檔案超過安全大小上限"
            ])
        }

        let baseName = sourceURL.deletingPathExtension().lastPathComponent
        let shortCode = String(sanitizeFilename(baseName.isEmpty ? "CUB" : baseName).prefix(8))
        let destURL = uniqueDestinationURL(prefix: "", name: shortCode)

        try rawData.write(to: destURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])

        guard let item = parseCubeFile(at: destURL, sourceKind: .cubeFile) else {
            try? FileManager.default.removeItem(at: destURL)
            throw NSError(domain: "LUTManager", code: -1, userInfo: [
                NSLocalizedDescriptionKey: "無效的 .cube 檔案格式"
            ])
        }
        return item
    }

    static func deleteUserLUT(_ item: LUTItem) {
        guard item.isRemovable, let url = item.fileURL else { return }
        let fname = url.lastPathComponent
        try? FileManager.default.removeItem(at: url)

        if item.sourceKind == .customStyle {
            var metas = loadCustomStyleMetas()
            metas.removeAll { $0.filename == fname }
            saveCustomStyleMetas(metas)
        }
    }

    private static func generatelabCubeString(from cgImage: CGImage) throws -> String {
        let sampleSize = 96
        var pixels = [UInt8](repeating: 0, count: sampleSize * sampleSize * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &pixels,
            width: sampleSize,
            height: sampleSize,
            bitsPerComponent: 8,
            bytesPerRow: sampleSize * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw NSError(domain: "LUTManager", code: -3, userInfo: [
                NSLocalizedDescriptionKey: "色彩分析初始化失敗"
            ])
        }
        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: sampleSize, height: sampleSize))

        var sumL: Float = 0, sumL2: Float = 0, sumC: Float = 0
        var shadowA: Float = 0, shadowB: Float = 0, shadowCount: Float = 0
        var midA: Float = 0, midB: Float = 0, midCount: Float = 0
        var highA: Float = 0, highB: Float = 0, highCount: Float = 0

        let count = sampleSize * sampleSize
        for i in 0..<count {
            let r = Float(pixels[i * 4]) / 255.0
            let g = Float(pixels[i * 4 + 1]) / 255.0
            let b = Float(pixels[i * 4 + 2]) / 255.0
            let lab = rgbTolab(r: r, g: g, b: b)

            sumL += lab.L
            sumL2 += lab.L * lab.L
            sumC += sqrtf(lab.a * lab.a + lab.b * lab.b)

            if lab.L < 0.42 {
                shadowA += lab.a; shadowB += lab.b; shadowCount += 1
            } else if lab.L < 0.72 {
                midA += lab.a; midB += lab.b; midCount += 1
            } else {
                highA += lab.a; highB += lab.b; highCount += 1
            }
        }

        let n = Float(count)
        let meanL = sumL / n
        let stdL = sqrtf(max(0.001, sumL2 / n - meanL * meanL))
        let meanChroma = sumC / n

        let sShiftA = clamp((shadowCount > 10 ? shadowA / shadowCount : 0) * 0.72, -0.068, 0.068)
        let sShiftB = clamp((shadowCount > 10 ? shadowB / shadowCount : 0) * 0.72, -0.068, 0.068)
        let mShiftA = clamp((midCount > 10 ? midA / midCount : 0) * 0.62, -0.058, 0.058)
        let mShiftB = clamp((midCount > 10 ? midB / midCount : 0) * 0.62, -0.058, 0.058)
        let hShiftA = clamp((highCount > 10 ? highA / highCount : 0) * 0.72, -0.068, 0.068)
        let hShiftB = clamp((highCount > 10 ? highB / highCount : 0) * 0.72, -0.068, 0.068)

        // 一般對比的照片 (stdL≈0.22) 對應 1.0＝不改變反差；參考照片比較平／比較硬才相對降低／提高。
        // 舊版基準是 0.84，會讓每組風格都固定變灰、白點也被壓低。
        let contrastScale = clamp(1.0 + (stdL - 0.22) * 1.25, 0.82, 1.28)
        let blackLift = clamp((meanL - 0.48) * 0.16, -0.030, 0.052)
        let satScale = clamp(meanChroma / 0.056, 0.68, 1.38)

        let dim = 25
        let denom = Float(dim - 1)
        // 把抓到的各項參數一併寫進 .cube 註解（解析時會被略過，不影響套用），方便日後檢視或除錯
        let paramComment = String(
            format: "# ZSC_STYLE v2 meanL=%.3f stdL=%.3f chroma=%.4f contrast=%.3f blackLift=%.4f saturation=%.3f shadowAB=%.4f,%.4f midAB=%.4f,%.4f highAB=%.4f,%.4f",
            meanL, stdL, meanChroma, contrastScale, blackLift, satScale,
            sShiftA, sShiftB, mShiftA, mShiftB, hShiftA, hShiftB
        )
        var cubeLines: [String] = [
            "# ZeroSharpenCam Custom Style LUT",
            paramComment,
            "LUT_3D_SIZE \(dim)"
        ]
        cubeLines.reserveCapacity(dim * dim * dim + 2)

        for bi in 0..<dim {
            let b = Float(bi) / denom
            for gi in 0..<dim {
                let g = Float(gi) / denom
                for ri in 0..<dim {
                    let r = Float(ri) / denom
                    var lab = rgbTolab(r: r, g: g, b: b)

                    let centeredL = (lab.L - 0.5) * contrastScale + 0.5 + blackLift * (1.0 - lab.L)
                    lab.L = clamp(centeredL, 0.0, 1.0)

                    let wShadow = max(0.0, 1.0 - lab.L * 2.2)
                    let wHigh = max(0.0, (lab.L - 0.45) * 1.8)
                    let wMid = max(0.0, 1.0 - abs(lab.L - 0.52) * 2.1)
                    let wSum = max(0.001, wShadow + wMid + wHigh)

                    let shiftA = (sShiftA * wShadow + mShiftA * wMid + hShiftA * wHigh) / wSum
                    let shiftB = (sShiftB * wShadow + mShiftB * wMid + hShiftB * wHigh) / wSum

                    let rolloff: Float = 1.0 - powf(abs(lab.L * 2.0 - 1.0), 3.2) * 0.65
                    lab.a = lab.a * satScale + shiftA * rolloff
                    lab.b = lab.b * satScale + shiftB * rolloff

                    let outRGB = labToRGB(L: lab.L, a: lab.a, b: lab.b)
                    cubeLines.append(String(format: "%.5f %.5f %.5f", outRGB.r, outRGB.g, outRGB.b))
                }
            }
        }
        return cubeLines.joined(separator: "\n")
    }

    static func parseCubeFile(
        at url: URL,
        sourceKind: LUTSourceKind = .cubeFile,
        overrideDisplayName: String? = nil,
        subtitle: String? = nil
    ) -> LUTItem? {
        guard let attr = try? FileManager.default.attributesOfItem(atPath: url.path),
              let fSize = attr[.size] as? Int,
              fSize <= maxAllowedCubeFileBytes,
              var content = (try? String(contentsOf: url, encoding: .utf8))
                ?? (try? String(contentsOf: url, encoding: .isoLatin1)) else {
            return nil
        }
        // 部分軟體匯出的 .cube 帶有 UTF-8 BOM，會讓第一行（常是 LUT_3D_SIZE / TITLE）無法辨識；
        // 另外標題含非 UTF-8 字元（Latin-1）的檔案也改用備援編碼讀取
        if content.hasPrefix("\u{FEFF}") { content.removeFirst() }

        var size = 0
        var cubeFloats: [Float] = []

        for line in content.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") || trimmed.hasPrefix("TITLE") || trimmed.hasPrefix("DOMAIN") || trimmed.hasPrefix("LUT_1D") {
                continue
            }
            if trimmed.hasPrefix("LUT_3D_SIZE") {
                let parsedSize = Int(trimmed.components(separatedBy: .whitespaces).last ?? "0") ?? 0
                guard parsedSize >= 2 && parsedSize <= maxAllowedCubeDimension else { return nil }
                size = parsedSize
                cubeFloats.reserveCapacity(size * size * size * 4)
                continue
            }
            let parts = trimmed.split(whereSeparator: { $0 == " " || $0 == "\t" }).compactMap { Float($0) }
            if parts.count == 3 {
                cubeFloats.append(clamp(parts[0], 0.0, 1.0))
                cubeFloats.append(clamp(parts[1], 0.0, 1.0))
                cubeFloats.append(clamp(parts[2], 0.0, 1.0))
                cubeFloats.append(1.0)
            }
        }

        guard size >= 2, cubeFloats.count == size * size * size * 4 else { return nil }
        let data = cubeFloats.withUnsafeBufferPointer { Data(buffer: $0) }
        let rawName = url.deletingPathExtension().lastPathComponent
        let displayName = overrideDisplayName ?? String(rawName.prefix(8)).uppercased()
        return LUTItem(
            id: "\(sourceKind.rawValue)_\(url.lastPathComponent)",
            name: displayName,
            subtitle: subtitle,
            dimension: size,
            cubeData: data,
            sourceKind: sourceKind,
            fileURL: url
        )
    }

    // MARK: - 7 款 Apple 系統濾鏡 (3 字母代號 CHR / FDE / INS / PRC / TRF / NOR / TNL)
    private static func buildSystemPhotoFilterLUTs(lang: AppLanguage) -> [LUTItem] {
        let dim = 17
        let width = dim * dim
        let height = dim
        var srcBytes = [UInt8](repeating: 255, count: width * height * 4)
        let denom = Float(dim - 1)

        var pIdx = 0
        for b in 0..<dim {
            for g in 0..<dim {
                for r in 0..<dim {
                    srcBytes[pIdx]     = UInt8((Float(r) / denom * 255.0).rounded())
                    srcBytes[pIdx + 1] = UInt8((Float(g) / denom * 255.0).rounded())
                    srcBytes[pIdx + 2] = UInt8((Float(b) / denom * 255.0).rounded())
                    srcBytes[pIdx + 3] = 255
                    pIdx += 4
                }
            }
        }

        let cs = CGColorSpaceCreateDeviceRGB()
        let baseData = Data(srcBytes)
        let baseCI = CIImage(
            bitmapData: baseData,
            bytesPerRow: width * 4,
            size: CGSize(width: width, height: height),
            format: .RGBA8,
            colorSpace: cs
        )
        let bakeCtx = CIContext(options: [.workingColorSpace: cs])
        var dstBytes = [UInt8](repeating: 0, count: width * height * 4)

        return SystemPhotoFilterPreset.allCases.compactMap { preset in
            guard let ciFilter = CIFilter(name: preset.rawValue) else { return nil }
            ciFilter.setValue(baseCI, forKey: kCIInputImageKey)
            guard let outCI = ciFilter.outputImage else { return nil }

            bakeCtx.render(
                outCI,
                toBitmap: &dstBytes,
                rowBytes: width * 4,
                bounds: CGRect(x: 0, y: 0, width: width, height: height),
                format: .RGBA8,
                colorSpace: cs
            )

            var floats = [Float](repeating: 1.0, count: width * height * 4)
            for i in 0..<(width * height) {
                floats[i * 4]     = Float(dstBytes[i * 4]) / 255.0
                floats[i * 4 + 1] = Float(dstBytes[i * 4 + 1]) / 255.0
                floats[i * 4 + 2] = Float(dstBytes[i * 4 + 2]) / 255.0
                floats[i * 4 + 3] = 1.0
            }
            let cubeData = floats.withUnsafeBufferPointer { Data(buffer: $0) }
            return LUTItem(
                id: "sys_\(preset.rawValue)",
                name: preset.codeName,
                subtitle: preset.subtitle(lang: lang),
                dimension: dim,
                cubeData: cubeData,
                sourceKind: .systemFilter,
                fileURL: nil
            )
        }
    }

    // MARK: - 精選富士 (Fujifilm) 與理光 (Ricoh GR) 手機街拍底片模擬 (統一 3 字母代號)
    private static func buildFilmPresetLUTs(lang: AppLanguage) -> [LUTItem] {
        [
            // --- Fujifilm 富士街拍系列 ---
            makeProceduralLUT(
                id: "builtin_fuji_classic_chrome",
                name: "FCC",
                subtitle: lang == .zhHant ? "富士 Classic Chrome" : "Fuji Classic Chrome"
            ) { r, g, b in
                // 紀實雜誌正片：沉穩暗部反差、低飽和青灰藍天與橄欖綠葉、溫潤金棕膚色
                let lum = 0.299 * r + 0.587 * g + 0.114 * b
                let sLum = sCurve(lum, strength: 1.18, toeLift: 0.014, shoulderRoll: 0.035)
                let gain = lum > 0.001 ? (sLum / lum) : 1.0
                var cr = r * gain, cg = g * gain, cb = b * gain
                // 降低整體飽和至 ~0.82 並注入青綠橄欖紀實偏色
                cr = sLum + (cr - sLum) * 0.84
                cg = sLum + (cg - sLum) * 0.80
                cb = sLum + (cb - sLum) * 0.78
                let shadowW = max(0, 1.0 - sLum * 1.9)
                let midW = max(0, 1.0 - abs(sLum - 0.5) * 2.0)
                return (
                    clamp(cr + midW * 0.012 - shadowW * 0.010, 0, 1),
                    clamp(cg + midW * 0.004 + shadowW * 0.006, 0, 1),
                    clamp(cb - midW * 0.016 + shadowW * 0.014, 0, 1)
                )
            },
            makeProceduralLUT(
                id: "builtin_fuji_classic_neg",
                name: "FCN",
                subtitle: lang == .zhHant ? "富士 Classic Neg" : "Fuji Classic Neg"
            ) { r, g, b in
                // Superia 經典負片：高色彩反差、冷青綠暗部 + 暖橘紅亮部
                let cr = sCurve(r, strength: 1.22, toeLift: 0.018, shoulderRoll: 0.025)
                let cg = sCurve(g, strength: 1.15, toeLift: 0.026, shoulderRoll: 0.030)
                let cb = sCurve(b, strength: 1.10, toeLift: 0.030, shoulderRoll: 0.045)
                let lum = 0.299 * cr + 0.587 * cg + 0.114 * cb
                let shadowW = max(0, 1.0 - lum * 2.1)
                let highW = max(0, (lum - 0.42) * 1.7)
                // 紅橙色微向硃砂偏移，暗部偏冷青綠
                let nr = lum + (cr - lum) * 0.90 + highW * 0.022 - shadowW * 0.018
                let ng = lum + (cg - lum) * 0.86 + shadowW * 0.014 + highW * 0.005
                let nb = lum + (cb - lum) * 0.85 + shadowW * 0.020 - highW * 0.024
                return (clamp(nr, 0, 1), clamp(ng, 0, 1), clamp(nb, 0, 1))
            },
            makeProceduralLUT(
                id: "builtin_fuji_astia",
                name: "AST",
                subtitle: lang == .zhHant ? "富士 Astia 柔和" : "Fuji Astia Soft"
            ) { r, g, b in
                // 柔和人像正片：溫和亮部過渡、通透粉潤膚色、清澈青藍天空
                let cr = filmCurve(r, contrast: 1.03, lift: 0.018)
                let cg = filmCurve(g, contrast: 1.04, lift: 0.016)
                let cb = filmCurve(b, contrast: 1.05, lift: 0.018)
                let lum = 0.299 * cr + 0.587 * cg + 0.114 * cb
                let nr = lum + (cr - lum) * 1.06 + 0.008
                let ng = lum + (cg - lum) * 1.04 + (cb > cr ? 0.010 : 0.002)
                let nb = lum + (cb - lum) * 1.08
                return (clamp(nr, 0, 1), clamp(ng, 0, 1), clamp(nb, 0, 1))
            },
            makeProceduralLUT(
                id: "builtin_fuji_velvia",
                name: "VEL",
                subtitle: lang == .zhHant ? "富士 Velvia 鮮豔" : "Fuji Velvia Vivid"
            ) { r, g, b in
                // 風景反轉片：濃厚飽和度、深邃藍天與濃郁翠綠、紮實黑位
                let lum = 0.299 * r + 0.587 * g + 0.114 * b
                let sLum = sCurve(lum, strength: 1.20, toeLift: 0.004, shoulderRoll: 0.020)
                let gain = lum > 0.001 ? (sLum / lum) : 1.0
                let cr = r * gain, cg = g * gain, cb = b * gain
                // 保護高飽和不溢出的自適應增艷
                let maxC = max(cr, max(cg, cb)), minC = min(cr, min(cg, cb))
                let chroma = maxC - minC
                let satBoost: Float = 1.26 - chroma * 0.16
                return (
                    clamp(sLum + (cr - sLum) * satBoost + 0.006, 0, 1),
                    clamp(sLum + (cg - sLum) * satBoost, 0, 1),
                    clamp(sLum + (cb - sLum) * (satBoost + 0.04), 0, 1)
                )
            },
            makeProceduralLUT(
                id: "builtin_fuji_acros",
                name: "ACR",
                subtitle: lang == .zhHant ? "富士 Acros 黑白" : "Fuji Acros B&W"
            ) { r, g, b in
                // Neopan Acros 銀鹽黑白：細膩綠色正色性感光權重與綿密暗部灰階
                let lum = 0.265 * r + 0.635 * g + 0.100 * b
                let acros = sCurve(lum, strength: 1.18, toeLift: 0.010, shoulderRoll: 0.022)
                return (acros, acros, clamp(acros * 0.995, 0, 1))
            },

            // --- Ricoh GR 理光街拍系列 ---
            makeProceduralLUT(
                id: "builtin_ricoh_positive",
                name: "RGP",
                subtitle: lang == .zhHant ? "理光 GR 正片" : "Ricoh GR Positive"
            ) { r, g, b in
                // Ricoh GR III 正片：深沉濃郁街拍反差、乾淨鮮明正紅、微帶冷青深邃暗部與黃綠葉色
                let lum = 0.299 * r + 0.587 * g + 0.114 * b
                let sLum = sCurve(lum, strength: 1.24, toeLift: 0.006, shoulderRoll: 0.032)
                let gain = lum > 0.001 ? (sLum / lum) : 1.0
                var cr = r * gain, cg = g * gain, cb = b * gain
                cr = sLum + (cr - sLum) * 1.16
                cg = sLum + (cg - sLum) * 1.12
                cb = sLum + (cb - sLum) * 1.15
                let shadowW = max(0, 1.0 - sLum * 2.2)
                let greenDom = max(0, cg - max(cr, cb))
                return (
                    clamp(cr + greenDom * 0.10 - shadowW * 0.010, 0, 1),
                    clamp(cg + greenDom * 0.04, 0, 1),
                    clamp(cb + shadowW * 0.016 - greenDom * 0.08, 0, 1)
                )
            },
            makeProceduralLUT(
                id: "builtin_ricoh_negative",
                name: "RGN",
                subtitle: lang == .zhHant ? "理光 GR 負片" : "Ricoh GR Negative"
            ) { r, g, b in
                // Ricoh GR III 負片：溫潤懷舊奶調、微霧灰黑位、珊瑚橘紅與藍青綠葉
                let cr = filmCurve(r, contrast: 0.96, lift: 0.042)
                let cg = filmCurve(g, contrast: 0.95, lift: 0.038)
                let cb = filmCurve(b, contrast: 0.93, lift: 0.034)
                let lum = 0.299 * cr + 0.587 * cg + 0.114 * cb
                let redDom = max(0, cr - cg)
                let greenDom = max(0, cg - cr)
                let nr = lum + (cr - lum) * 0.85 + 0.014
                let ng = lum + (cg - lum) * 0.84 + redDom * 0.08 + 0.006
                let nb = lum + (cb - lum) * 0.82 + greenDom * 0.10 - 0.008
                return (clamp(nr, 0, 1), clamp(ng, 0, 1), clamp(nb, 0, 1))
            },
            makeProceduralLUT(
                id: "builtin_ricoh_hibw",
                name: "RGB",
                subtitle: lang == .zhHant ? "理光 GR 高反差黑白" : "Ricoh Hi-Contrast B&W"
            ) { r, g, b in
                // 森山大道風格高反差黑白：紅濾鏡壓暗藍天權重 + 強烈黑白對撞 S 曲線
                let lum = 0.420 * r + 0.480 * g + 0.100 * b
                let stark = sCurve(lum, strength: 1.48, toeLift: 0.0, shoulderRoll: 0.008)
                return (stark, stark, stark)
            },

            // --- 經典暖金與日系清透 ---
            makeProceduralLUT(
                id: "builtin_warm_gold",
                name: "GLD",
                subtitle: lang == .zhHant ? "柯達暖調金裝" : "Kodak Gold 200"
            ) { r, g, b in
                let cr = filmCurve(r, contrast: 1.08, lift: 0.020)
                let cg = filmCurve(g, contrast: 1.06, lift: 0.018)
                let cb = filmCurve(b, contrast: 1.02, lift: 0.010)
                return (
                    clamp(cr * 1.045 + 0.012, 0, 1),
                    clamp(cg * 1.015 + 0.006, 0, 1),
                    clamp(cb * 0.915, 0, 1)
                )
            },
            makeProceduralLUT(
                id: "builtin_polaroid",
                name: "PLD",
                subtitle: lang == .zhHant ? "拍立得即顯底片" : "Polaroid Instant"
            ) { r, g, b in
                // 拍立得：霧面低反差、抬高的青藍暗部、偏暖奶黃的高光、整體稍微褪色，藍色略偏青
                let cr = filmCurve(r, contrast: 0.88, lift: 0.062)
                let cg = filmCurve(g, contrast: 0.90, lift: 0.056)
                let cb = filmCurve(b, contrast: 0.86, lift: 0.072)
                let lum = 0.299 * cr + 0.587 * cg + 0.114 * cb
                let shadowW = max(0, 1.0 - lum * 2.4)
                let highW = max(0, (lum - 0.55) * 2.2)
                let sat: Float = 0.86
                var nr = lum + (cr - lum) * sat
                var ng = lum + (cg - lum) * sat
                var nb = lum + (cb - lum) * sat
                nr += -shadowW * 0.020 + highW * 0.030
                ng += shadowW * 0.014 + highW * 0.012
                nb += shadowW * 0.024 - highW * 0.040
                let blueDom = max(0, nb - max(nr, ng))
                ng += blueDom * 0.10
                nr -= blueDom * 0.04
                return (clamp(nr, 0, 1), clamp(ng, 0, 1), clamp(nb, 0, 1))
            },
            makeProceduralLUT(
                id: "builtin_airy_cyan",
                name: "AIR",
                subtitle: lang == .zhHant ? "清透日系空氣" : "Airy Cyan"
            ) { r, g, b in
                let cr = filmCurve(r, contrast: 0.94, lift: 0.042)
                let cg = filmCurve(g, contrast: 0.97, lift: 0.048)
                let cb = filmCurve(b, contrast: 0.98, lift: 0.055)
                return (
                    clamp(cr * 0.98, 0, 1),
                    clamp(cg * 1.015, 0, 1),
                    clamp(cb * 1.035, 0, 1)
                )
            }
        ]
    }

    private static func sCurve(_ x: Float, strength: Float, toeLift: Float, shoulderRoll: Float) -> Float {
        let clamped = clamp(x, 0, 1)
        // Smooth logistic-like S-curve anchored near 0.46 middle gray
        let pivot: Float = 0.46
        let shifted: Float
        if clamped < pivot {
            let t = clamped / pivot
            shifted = pivot * powf(t, strength)
        } else {
            let t = (1.0 - clamped) / (1.0 - pivot)
            shifted = 1.0 - (1.0 - pivot) * powf(t, strength * 0.92)
        }
        let compressed = toeLift + shifted * (1.0 - toeLift - shoulderRoll)
        return clamp(compressed, 0, 1)
    }

    private static func makeProceduralLUT(
        id: String,
        name: String,
        subtitle: String,
        transform: (Float, Float, Float) -> (Float, Float, Float)
    ) -> LUTItem {
        let dim = 17
        let denom = Float(dim - 1)
        var floats: [Float] = []
        floats.reserveCapacity(dim * sizeCubeHelper(dim) * 4)
        for bi in 0..<dim {
            let b = Float(bi) / denom
            for gi in 0..<dim {
                let g = Float(gi) / denom
                for ri in 0..<dim {
                    let r = Float(ri) / denom
                    let (or, og, ob) = transform(r, g, b)
                    floats.append(or)
                    floats.append(og)
                    floats.append(ob)
                    floats.append(1.0)
                }
            }
        }
        let data = floats.withUnsafeBufferPointer { Data(buffer: $0) }
        return LUTItem(id: id, name: name, subtitle: subtitle, dimension: dim, cubeData: data, sourceKind: .builtIn, fileURL: nil)
    }

    private static func sizeCubeHelper(_ dim: Int) -> Int { dim * dim }

    private static func filmCurve(_ x: Float, contrast: Float, lift: Float) -> Float {
        let s = (x - 0.5) * contrast + 0.5
        return clamp(s * (1.0 - lift) + lift, 0.0, 1.0)
    }

    private static func srgbToLinear(_ c: Float) -> Float {
        c <= 0.04045 ? (c / 12.92) : powf((c + 0.055) / 1.055, 2.4)
    }

    private static func linearToSrgb(_ c: Float) -> Float {
        let v = max(0.0, min(1.0, c))
        return v <= 0.0031308 ? (12.92 * v) : (1.055 * powf(v, 1.0 / 2.4) - 0.055)
    }

    private static func rgbTolab(r: Float, g: Float, b: Float) -> (L: Float, a: Float, b: Float) {
        let lr = srgbToLinear(r)
        let lg = srgbToLinear(g)
        let lb = srgbToLinear(b)

        let l = cbrtf(0.4122214708 * lr + 0.5363325363 * lg + 0.0514459929 * lb)
        let m = cbrtf(0.2119034982 * lr + 0.6806995451 * lg + 0.1073969566 * lb)
        let s = cbrtf(0.0883024619 * lr + 0.2817188376 * lg + 0.6299787005 * lb)

        return (
            L: 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
            a: 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
            b: 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
        )
    }

    private static func labToRGB(L: Float, a: Float, b: Float) -> (r: Float, g: Float, b: Float) {
        let l_ = L + 0.3963377774 * a + 0.2158037573 * b
        let m_ = L - 0.1055613458 * a - 0.0638541728 * b
        let s_ = L - 0.0894841775 * a - 1.2914855480 * b

        let l = l_ * l_ * l_
        let m = m_ * m_ * m_
        let s = s_ * s_ * s_

        let lr = +4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s
        let lg = -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s
        let lb = -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s

        return (linearToSrgb(lr), linearToSrgb(lg), linearToSrgb(lb))
    }

    private static func clamp(_ v: Float, _ low: Float, _ high: Float) -> Float {
        max(low, min(high, v))
    }

    private static func sanitizeFilename(_ name: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\?%*|\"<>:")
        let cleaned = name.components(separatedBy: invalid).joined(separator: "_")
        return cleaned.isEmpty ? "LUT" : cleaned
    }

    private static func uniqueDestinationURL(prefix: String, name: String) -> URL {
        var candidate = userLUTDirectory.appendingPathComponent("\(prefix)\(name).cube")
        var counter = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = userLUTDirectory.appendingPathComponent("\(prefix)\(name)_\(counter).cube")
            counter += 1
        }
        return candidate
    }
}