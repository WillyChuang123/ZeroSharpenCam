import UIKit
import CoreGraphics
import ImageIO

/// 濾鏡風格提取與校準
///
/// 1. `extractSingleStyleCube`：只有「一張成品照」時的估算（無原圖可比對，只能做統計推測）。
///    - 色偏只取「近中性像素」估計（低彩度像素權重高），避免把場景本身的顏色（綠葉、紅牆）誤當成調色
///    - 色調（對比 / 黑位）用亮度百分位數推估，並依場景曝光程度打折
///    - 飽和度用 90 百分位的彩度推估
/// 2. `fitPairedStyleCube`：有「原圖 + 套用目標濾鏡後的同一場景」時的回歸擬合（可接近 1:1）。
///    先以二次多項式擬合整體色彩轉換（作為先驗，沒出現過的顏色也能合理外插），
///    再以 17³ 格點做帶平滑約束的最小平方回歸（共軛梯度法），最後取樣為 33³ 的 .cube。
enum StyleFitter {

    // MARK: - 公開型別

    struct PairedFitReport: Sendable {
        let cube: String
        /// 兩張照片的構圖對齊程度（0–1，越高越好；建議 ≥ 0.85）
        let alignmentScore: Double
        /// 訓練樣本的平均色值誤差（% of 255；越低越好；一般 < 2% 就相當接近）
        let fitErrorPercent: Double
        /// 一般自然色彩範圍內，有被樣本涵蓋到的比例（0–100）
        let coveragePercent: Double
        let sampleCount: Int
    }

    // MARK: - 載入（縮圖 + EXIF 方向已套用）

    /// 以 ImageIO 讀取縮圖並套用 EXIF 方向，避免載入 48MP 原圖造成記憶體壓力
    static func loadDownsampledCGImage(from data: Data, maxPixel: Int = 1280) -> CGImage? {
        let srcOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let src = CGImageSourceCreateWithData(data as CFData, srcOptions as CFDictionary) else { return nil }
        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel
        ]
        return CGImageSourceCreateThumbnailAtIndex(src, 0, thumbOptions as CFDictionary)
    }

    // MARK: - 單張相片提取

    static func extractSingleStyleCube(from cgImage: CGImage, lang: AppLanguage) throws -> String {
        let side = 128
        let aspect = CGFloat(cgImage.width) / CGFloat(max(1, cgImage.height))
        let w = aspect >= 1 ? side : max(32, Int((CGFloat(side) * aspect).rounded()))
        let h = aspect >= 1 ? max(32, Int((CGFloat(side) / aspect).rounded())) : side

        guard let grid = makeGrid(from: cgImage, width: w, height: h, crop: nil) else {
            throw makeError(lang, "無法讀取照片像素", "Cannot read photo pixels", code: -3)
        }

        let n = w * h
        var Ls = [Float](repeating: 0, count: n)
        var As = [Float](repeating: 0, count: n)
        var Bs = [Float](repeating: 0, count: n)
        var Cs = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let lab = rgbTolab(r: grid.rgb[i * 3], g: grid.rgb[i * 3 + 1], b: grid.rgb[i * 3 + 2])
            Ls[i] = lab.L
            As[i] = lab.a
            Bs[i] = lab.b
            Cs[i] = sqrtf(lab.a * lab.a + lab.b * lab.b)
        }

        let sortedL = Ls.sorted()
        let sortedC = Cs.sorted()
        let p1 = percentile(sortedL, 0.01)
        let p10 = percentile(sortedL, 0.10)
        let p50 = percentile(sortedL, 0.50)
        let p90 = percentile(sortedL, 0.90)
        let c90 = percentile(sortedC, 0.90)

        // 太暗或太亮的場景，亮度分佈主要反映「曝光」而不是「風格」，所以降低信任度
        let trust = clamp(1.0 - max(0, 0.38 - p50) / 0.18 - max(0, p50 - 0.72) / 0.18, 0, 1)
        let contrastScale = clamp(1.0 + (p90 - p10 - 0.52) * 0.5 * trust, 0.88, 1.22)
        let blackLift = clamp((p1 - 0.045) * 0.5 * trust, 0, 0.05)
        let satScale = clamp(1.0 + (powf(c90 / 0.115, 0.8) - 1.0) * 0.7, 0.72, 1.35)

        // 近中性像素加權：低彩度像素最可能代表「被調色的中性色」，高彩度像素多半是場景本身的顏色
        func zoneShift(_ zoneWeight: (Float) -> Float, limit: Float) -> (a: Float, b: Float) {
            var sw: Float = 0
            var sa: Float = 0
            var sb: Float = 0
            for i in 0..<n {
                let neutral = expf(-powf(Cs[i] / 0.04, 2))
                let wz = zoneWeight(Ls[i])
                let weight = neutral * wz
                sw += weight
                sa += weight * As[i]
                sb += weight * Bs[i]
            }
            guard sw > 1e-6 else { return (0, 0) }
            // 近中性樣本太少時打折（信心不足）
            let confidence = min(1.0, sw / (0.02 * Float(n)))
            return (
                clamp(sa / sw * 0.85 * confidence, -limit, limit),
                clamp(sb / sw * 0.85 * confidence, -limit, limit)
            )
        }

        let shadowShift = zoneShift({ shadowWeight($0) }, limit: 0.068)
        let midShift = zoneShift({ midWeight($0) }, limit: 0.050)
        let highShift = zoneShift({ highlightWeight($0) }, limit: 0.068)

        let dim = 33
        let denom = Float(dim - 1)
        let paramComment = String(
            format: "# ZSC_STYLE v3 single p1=%.3f p50=%.3f p90=%.3f c90=%.4f trust=%.2f contrast=%.3f blackLift=%.4f saturation=%.3f shadowAB=%.4f,%.4f midAB=%.4f,%.4f highAB=%.4f,%.4f",
            p1, p50, p90, c90, trust, contrastScale, blackLift, satScale,
            shadowShift.a, shadowShift.b, midShift.a, midShift.b, highShift.a, highShift.b
        )
        var lines: [String] = [
            "# ZeroSharpenCam Custom Style LUT",
            paramComment,
            "LUT_3D_SIZE \(dim)"
        ]
        lines.reserveCapacity(dim * dim * dim + 3)

        for bi in 0..<dim {
            let b = Float(bi) / denom
            for gi in 0..<dim {
                let g = Float(gi) / denom
                for ri in 0..<dim {
                    let r = Float(ri) / denom
                    var lab = rgbTolab(r: r, g: g, b: b)
                    lab.L = clamp((lab.L - 0.5) * contrastScale + 0.5 + blackLift * (1.0 - lab.L), 0, 1)

                    let wS = shadowWeight(lab.L)
                    let wM = midWeight(lab.L)
                    let wH = highlightWeight(lab.L)
                    let shiftA = shadowShift.a * wS + midShift.a * wM + highShift.a * wH
                    let shiftB = shadowShift.b * wS + midShift.b * wM + highShift.b * wH
                    let rolloff: Float = 1.0 - powf(abs(lab.L * 2.0 - 1.0), 3.2) * 0.65

                    lab.a = lab.a * satScale + shiftA * rolloff
                    lab.b = lab.b * satScale + shiftB * rolloff

                    let out = labToRGB(L: lab.L, a: lab.a, b: lab.b)
                    lines.append(String(format: "%.5f %.5f %.5f", clamp(out.r, 0, 1), clamp(out.g, 0, 1), clamp(out.b, 0, 1)))
                }
            }
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - 配對校準（原圖 + 套用目標濾鏡後的同一場景）

    static func fitPairedStyleCube(
        pairs: [(source: CGImage, target: CGImage)],
        lang: AppLanguage
    ) throws -> PairedFitReport {
        guard !pairs.isEmpty else {
            throw makeError(lang, "請先選擇照片", "Please choose photos first", code: -30)
        }

        var src: [Float] = []
        var tgt: [Float] = []
        var wts: [Float] = []
        var scores: [Double] = []

        for pair in pairs {
            let samples = try buildSamples(source: pair.source, target: pair.target, lang: lang)
            src.append(contentsOf: samples.source)
            tgt.append(contentsOf: samples.target)
            wts.append(contentsOf: samples.weights)
            scores.append(samples.score)
        }

        // 樣本過多時等距取樣（保持涵蓋範圍，同時控制運算量）
        var count = wts.count
        if count > 36000 {
            let stride = Int(ceil(Double(count) / 36000.0))
            var s2: [Float] = []
            var t2: [Float] = []
            var w2: [Float] = []
            var i = 0
            while i < count {
                s2.append(contentsOf: src[(i * 3)..<(i * 3 + 3)])
                t2.append(contentsOf: tgt[(i * 3)..<(i * 3 + 3)])
                w2.append(wts[i])
                i += stride
            }
            src = s2
            tgt = t2
            wts = w2
            count = wts.count
        }

        guard count >= 1500 else {
            throw makeError(lang, "可用的像素樣本太少，請換一組內容更豐富的場景", "Too few usable pixels. Try a scene with more variety", code: -31)
        }

        let result = regress(source: src, target: tgt, weights: wts, sampleCount: count)
        let avgScore = scores.reduce(0, +) / Double(scores.count)

        let cube = makeCubeText(
            lattice: result.lattice,
            latticeSize: result.latticeSize,
            comment: String(
                format: "# ZSC_STYLE v3 paired pairs=%ld samples=%ld align=%.3f err=%.3f%% coverage=%.0f%%",
                pairs.count, count, avgScore, result.errorPercent, result.coveragePercent
            )
        )

        return PairedFitReport(
            cube: cube,
            alignmentScore: avgScore,
            fitErrorPercent: result.errorPercent,
            coveragePercent: result.coveragePercent,
            sampleCount: count
        )
    }

    // MARK: - 配對：取樣與對齊

    private struct Grid {
        let width: Int
        let height: Int
        var rgb: [Float]   // 每像素 3 個 Float（Display P3 編碼值 0–1）
    }

    private struct PairSamples {
        let source: [Float]
        let target: [Float]
        let weights: [Float]
        let score: Double
    }

    private static func buildSamples(source: CGImage, target: CGImage, lang: AppLanguage) throws -> PairSamples {
        let aS = CGFloat(source.width) / CGFloat(max(1, source.height))
        let aT = CGFloat(target.width) / CGFloat(max(1, target.height))
        let common = min(aS, aT)

        let side = 160
        let w = common >= 1 ? side : max(48, Int((CGFloat(side) * common).rounded()))
        let h = common >= 1 ? max(48, Int((CGFloat(side) / common).rounded())) : side

        guard var gs = makeGrid(from: source, width: w, height: h, crop: cropRect(for: source, aspect: common)),
              var gt = makeGrid(from: target, width: w, height: h, crop: cropRect(for: target, aspect: common)) else {
            throw makeError(lang, "無法讀取照片像素", "Cannot read photo pixels", code: -32)
        }

        // 輕微模糊，降低雜訊與些微錯位的影響
        gs = boxBlur3(gs)
        gt = boxBlur3(gt)

        let ys = luma(gs)
        let yt = luma(gt)

        // 在 ±6 px 內搜尋最佳平移
        var best: (dx: Int, dy: Int, r: Double) = (0, 0, -1)
        let range = 6
        for dy in -range...range {
            for dx in -range...range {
                let r = correlation(ys, yt, w: w, h: h, dx: dx, dy: dy)
                if r > best.r {
                    best = (dx, dy, r)
                }
            }
        }

        guard best.r >= 0.5 else {
            throw makeError(
                lang,
                "兩張照片的構圖差異太大，無法對齊（相似度 \(Int((best.r * 100).rounded()))%）。請固定相機位置、拍同一個場景",
                "The two photos are too different to align (similarity \(Int((best.r * 100).rounded()))%). Keep the camera fixed and shoot the same scene",
                code: -33
            )
        }

        var s: [Float] = []
        var t: [Float] = []
        var wt: [Float] = []
        let margin = 3
        let x0 = max(margin, margin - best.dx)
        let x1 = min(w - margin, w - margin - best.dx)
        let y0 = max(margin, margin - best.dy)
        let y1 = min(h - margin, h - margin - best.dy)
        guard x1 > x0, y1 > y0 else {
            throw makeError(lang, "兩張照片重疊範圍太小", "Overlap too small", code: -34)
        }

        for y in y0..<y1 {
            for x in x0..<x1 {
                let si = y * w + x
                let ti = (y + best.dy) * w + (x + best.dx)

                // 平坦區域權重高（邊緣區域受些微錯位影響大）
                let gx = abs(ys[si + 1] - ys[si - 1])
                let gy = abs(ys[si + w] - ys[si - w])
                var weight = 1.0 / (1.0 + (gx + gy) / 0.08)

                let sr = gs.rgb[si * 3], sg = gs.rgb[si * 3 + 1], sb = gs.rgb[si * 3 + 2]
                let tr = gt.rgb[ti * 3], tg = gt.rgb[ti * 3 + 1], tb = gt.rgb[ti * 3 + 2]
                // 過曝 / 死黑的像素資訊量低，降低權重
                if max(sr, max(sg, sb)) > 0.985 || max(tr, max(tg, tb)) > 0.985 { weight *= 0.5 }
                if max(sr, max(sg, sb)) < 0.01 { weight *= 0.5 }

                s.append(sr); s.append(sg); s.append(sb)
                t.append(tr); t.append(tg); t.append(tb)
                wt.append(weight)
            }
        }

        return PairSamples(source: s, target: t, weights: wt, score: max(0, min(1, best.r)))
    }

    private static func cropRect(for image: CGImage, aspect: CGFloat) -> CGRect? {
        let w = CGFloat(image.width)
        let h = CGFloat(image.height)
        let a = w / max(1, h)
        if abs(a - aspect) / max(0.001, aspect) < 0.015 { return nil }
        if a > aspect {
            let newW = (h * aspect).rounded()
            return CGRect(x: ((w - newW) / 2).rounded(), y: 0, width: newW, height: h)
        } else {
            let newH = (w / aspect).rounded()
            return CGRect(x: 0, y: ((h - newH) / 2).rounded(), width: w, height: newH)
        }
    }

    private static func makeGrid(from cg: CGImage, width: Int, height: Int, crop: CGRect?) -> Grid? {
        var source = cg
        if let crop, let cropped = cg.cropping(to: crop) {
            source = cropped
        }
        let colorSpace = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        var ok = false
        bytes.withUnsafeMutableBytes { buffer in
            guard let ctx = CGContext(
                data: buffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: width * 4,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
            ) else { return }
            ctx.interpolationQuality = .high
            ctx.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
            ok = true
        }
        guard ok else { return nil }

        var rgb = [Float](repeating: 0, count: width * height * 3)
        for i in 0..<(width * height) {
            rgb[i * 3] = Float(bytes[i * 4]) / 255.0
            rgb[i * 3 + 1] = Float(bytes[i * 4 + 1]) / 255.0
            rgb[i * 3 + 2] = Float(bytes[i * 4 + 2]) / 255.0
        }
        return Grid(width: width, height: height, rgb: rgb)
    }

    private static func boxBlur3(_ grid: Grid) -> Grid {
        let w = grid.width
        let h = grid.height
        var out = grid.rgb
        for y in 1..<(h - 1) {
            for x in 1..<(w - 1) {
                for c in 0..<3 {
                    var sum: Float = 0
                    for dy in -1...1 {
                        for dx in -1...1 {
                            sum += grid.rgb[((y + dy) * w + (x + dx)) * 3 + c]
                        }
                    }
                    out[(y * w + x) * 3 + c] = sum / 9.0
                }
            }
        }
        return Grid(width: w, height: h, rgb: out)
    }

    private static func luma(_ grid: Grid) -> [Float] {
        let n = grid.width * grid.height
        var y = [Float](repeating: 0, count: n)
        for i in 0..<n {
            y[i] = 0.2126 * grid.rgb[i * 3] + 0.7152 * grid.rgb[i * 3 + 1] + 0.0722 * grid.rgb[i * 3 + 2]
        }
        return y
    }

    /// 來源亮度與「平移後的目標亮度」的皮爾森相關係數（濾鏡通常保持亮度單調，所以對齊時相關性會很高）
    private static func correlation(_ a: [Float], _ b: [Float], w: Int, h: Int, dx: Int, dy: Int) -> Double {
        var sa = 0.0, sb = 0.0, saa = 0.0, sbb = 0.0, sab = 0.0
        var n = 0.0
        let yStart = max(0, -dy)
        let yEnd = min(h, h - dy)
        let xStart = max(0, -dx)
        let xEnd = min(w, w - dx)
        guard yEnd > yStart, xEnd > xStart else { return -1 }
        for y in yStart..<yEnd {
            for x in xStart..<xEnd {
                let va = Double(a[y * w + x])
                let vb = Double(b[(y + dy) * w + (x + dx)])
                sa += va; sb += vb
                saa += va * va; sbb += vb * vb
                sab += va * vb
                n += 1
            }
        }
        guard n > 100 else { return -1 }
        let cov = sab / n - (sa / n) * (sb / n)
        let va = saa / n - (sa / n) * (sa / n)
        let vb = sbb / n - (sb / n) * (sb / n)
        let denom = sqrt(max(1e-9, va) * max(1e-9, vb))
        return cov / denom
    }

    // MARK: - 回歸

    private struct RegressionResult {
        let lattice: [[Double]]      // [channel][node]
        let latticeSize: Int
        let errorPercent: Double
        let coveragePercent: Double
    }

    private static func regress(source: [Float], target: [Float], weights: [Float], sampleCount ns: Int) -> RegressionResult {
        let N = 17
        let nodes = N * N * N

        // ---- 階段 A：二次多項式（10 項）擬合整體轉換，作為先驗 ----
        func features(_ r: Double, _ g: Double, _ b: Double) -> [Double] {
            [1, r, g, b, r * r, g * g, b * b, r * g, g * b, r * b]
        }
        var ata = [Double](repeating: 0, count: 10 * 13)   // 10×(10+3) 增廣矩陣
        for i in 0..<ns {
            let f = features(Double(source[i * 3]), Double(source[i * 3 + 1]), Double(source[i * 3 + 2]))
            let w = Double(weights[i])
            for p in 0..<10 {
                for q in 0..<10 {
                    ata[p * 13 + q] += w * f[p] * f[q]
                }
                for c in 0..<3 {
                    ata[p * 13 + 10 + c] += w * f[p] * Double(target[i * 3 + c])
                }
            }
        }
        for p in 0..<10 { ata[p * 13 + p] += 1e-3 }
        let coef = solveAugmented(&ata, rows: 10, cols: 13)   // 10×3

        // 格點先驗值
        var prior = [[Double]](repeating: [Double](repeating: 0, count: nodes), count: 3)
        for b in 0..<N {
            for g in 0..<N {
                for r in 0..<N {
                    let idx = (b * N + g) * N + r
                    let f = features(Double(r) / Double(N - 1), Double(g) / Double(N - 1), Double(b) / Double(N - 1))
                    for c in 0..<3 {
                        var v = 0.0
                        for p in 0..<10 { v += f[p] * coef[p * 3 + c] }
                        prior[c][idx] = min(1, max(0, v))
                    }
                }
            }
        }

        // ---- 階段 B：格點回歸（共軛梯度法）----
        var idxTable = [Int32](repeating: 0, count: ns * 8)
        var wtTable = [Float](repeating: 0, count: ns * 8)
        for i in 0..<ns {
            trilinear(
                r: Double(source[i * 3]), g: Double(source[i * 3 + 1]), b: Double(source[i * 3 + 2]),
                size: N, indices: &idxTable, weights: &wtTable, offset: i * 8
            )
        }

        let lamP = 0.2
        let lamS = 0.1

        func laplacian(_ v: [Double]) -> [Double] {
            var out = [Double](repeating: 0, count: nodes)
            for b in 0..<N {
                for g in 0..<N {
                    for r in 0..<N {
                        let i = (b * N + g) * N + r
                        var s = 0.0
                        if r > 0 { s += v[i] - v[i - 1] }
                        if r < N - 1 { s += v[i] - v[i + 1] }
                        if g > 0 { s += v[i] - v[i - N] }
                        if g < N - 1 { s += v[i] - v[i + N] }
                        if b > 0 { s += v[i] - v[i - N * N] }
                        if b < N - 1 { s += v[i] - v[i + N * N] }
                        out[i] = s
                    }
                }
            }
            return out
        }

        func applyH(_ v: [Double]) -> [Double] {
            var out = [Double](repeating: 0, count: nodes)
            for i in 0..<ns {
                var pred = 0.0
                let base = i * 8
                for k in 0..<8 {
                    pred += Double(wtTable[base + k]) * v[Int(idxTable[base + k])]
                }
                let r = Double(weights[i]) * pred
                for k in 0..<8 {
                    out[Int(idxTable[base + k])] += Double(wtTable[base + k]) * r
                }
            }
            let l2 = laplacian(laplacian(v))
            for j in 0..<nodes {
                out[j] += lamP * v[j] + lamS * l2[j]
            }
            return out
        }

        var lattice = [[Double]](repeating: [], count: 3)
        for c in 0..<3 {
            var rhs = [Double](repeating: 0, count: nodes)
            for i in 0..<ns {
                let base = i * 8
                let wy = Double(weights[i]) * Double(target[i * 3 + c])
                for k in 0..<8 {
                    rhs[Int(idxTable[base + k])] += Double(wtTable[base + k]) * wy
                }
            }
            for j in 0..<nodes { rhs[j] += lamP * prior[c][j] }

            var x = prior[c]
            let hx = applyH(x)
            var r = [Double](repeating: 0, count: nodes)
            for j in 0..<nodes { r[j] = rhs[j] - hx[j] }
            var p = r
            var rs = dot(r, r)
            for _ in 0..<100 {
                if rs < 1e-14 { break }
                let hp = applyH(p)
                let alpha = rs / max(1e-20, dot(p, hp))
                for j in 0..<nodes {
                    x[j] += alpha * p[j]
                    r[j] -= alpha * hp[j]
                }
                let rsNew = dot(r, r)
                let beta = rsNew / rs
                for j in 0..<nodes { p[j] = r[j] + beta * p[j] }
                rs = rsNew
            }
            lattice[c] = x
        }

        // ---- 評估：訓練誤差與涵蓋率 ----
        var errSum = 0.0
        var wSum = 0.0
        var mass = [Double](repeating: 0, count: nodes)
        for i in 0..<ns {
            let base = i * 8
            let w = Double(weights[i])
            for c in 0..<3 {
                var pred = 0.0
                for k in 0..<8 {
                    pred += Double(wtTable[base + k]) * lattice[c][Int(idxTable[base + k])]
                }
                let d = min(1, max(0, pred)) - Double(target[i * 3 + c])
                errSum += w * d * d
            }
            wSum += w * 3
            for k in 0..<8 {
                mass[Int(idxTable[base + k])] += Double(wtTable[base + k]) * w
            }
        }
        let rmse = sqrt(errSum / max(1e-9, wSum))

        // 涵蓋率只計算「一般自然色彩範圍」（lab 彩度 < 0.14）內的格點
        var natural = 0
        var covered = 0
        for b in 0..<N {
            for g in 0..<N {
                for r in 0..<N {
                    let lab = rgbTolab(
                        r: Float(r) / Float(N - 1),
                        g: Float(g) / Float(N - 1),
                        b: Float(b) / Float(N - 1)
                    )
                    let chroma = sqrtf(lab.a * lab.a + lab.b * lab.b)
                    if chroma < 0.14 {
                        natural += 1
                        if mass[(b * N + g) * N + r] > 1.0 { covered += 1 }
                    }
                }
            }
        }

        return RegressionResult(
            lattice: lattice,
            latticeSize: N,
            errorPercent: rmse * 100.0,
            coveragePercent: natural > 0 ? Double(covered) / Double(natural) * 100.0 : 0
        )
    }

    private static func makeCubeText(lattice: [[Double]], latticeSize N: Int, comment: String) -> String {
        let dim = 33
        let denom = Double(dim - 1)
        var lines: [String] = [
            "# ZeroSharpenCam Custom Style LUT",
            comment,
            "LUT_3D_SIZE \(dim)"
        ]
        lines.reserveCapacity(dim * dim * dim + 3)

        var idx = [Int32](repeating: 0, count: 8)
        var wt = [Float](repeating: 0, count: 8)
        for bi in 0..<dim {
            for gi in 0..<dim {
                for ri in 0..<dim {
                    trilinear(
                        r: Double(ri) / denom, g: Double(gi) / denom, b: Double(bi) / denom,
                        size: N, indices: &idx, weights: &wt, offset: 0
                    )
                    var out = [Double](repeating: 0, count: 3)
                    for c in 0..<3 {
                        var v = 0.0
                        for k in 0..<8 {
                            v += Double(wt[k]) * lattice[c][Int(idx[k])]
                        }
                        out[c] = min(1, max(0, v))
                    }
                    lines.append(String(format: "%.5f %.5f %.5f", out[0], out[1], out[2]))
                }
            }
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - 數學工具

    /// 三線性內插的 8 個格點索引與權重（索引排列：R 最快、B 最慢，與 .cube 格式一致）
    private static func trilinear(
        r: Double, g: Double, b: Double,
        size N: Int,
        indices: inout [Int32], weights: inout [Float],
        offset: Int
    ) {
        let maxIdx = Double(N - 1)
        let x = min(1, max(0, r)) * maxIdx
        let y = min(1, max(0, g)) * maxIdx
        let z = min(1, max(0, b)) * maxIdx
        let x0 = min(N - 2, Int(x.rounded(.down)))
        let y0 = min(N - 2, Int(y.rounded(.down)))
        let z0 = min(N - 2, Int(z.rounded(.down)))
        let fx = x - Double(x0)
        let fy = y - Double(y0)
        let fz = z - Double(z0)

        var k = 0
        for dz in 0...1 {
            for dy in 0...1 {
                for dx in 0...1 {
                    let wx = dx == 1 ? fx : 1 - fx
                    let wy = dy == 1 ? fy : 1 - fy
                    let wz = dz == 1 ? fz : 1 - fz
                    indices[offset + k] = Int32(((z0 + dz) * N + (y0 + dy)) * N + (x0 + dx))
                    weights[offset + k] = Float(wx * wy * wz)
                    k += 1
                }
            }
        }
    }

    private static func dot(_ a: [Double], _ b: [Double]) -> Double {
        var s = 0.0
        for i in 0..<a.count { s += a[i] * b[i] }
        return s
    }

    /// 高斯消去法（部分選主元）。`m` 為 rows × cols 的增廣矩陣（cols = rows + 右手邊欄數），回傳 rows × (cols - rows) 的解
    private static func solveAugmented(_ m: inout [Double], rows: Int, cols: Int) -> [Double] {
        for col in 0..<rows {
            var pivot = col
            var best = abs(m[col * cols + col])
            for r in (col + 1)..<rows where abs(m[r * cols + col]) > best {
                best = abs(m[r * cols + col])
                pivot = r
            }
            if pivot != col {
                for c in 0..<cols {
                    let tmp = m[col * cols + c]
                    m[col * cols + c] = m[pivot * cols + c]
                    m[pivot * cols + c] = tmp
                }
            }
            let diag = m[col * cols + col]
            guard abs(diag) > 1e-12 else { continue }
            for c in col..<cols { m[col * cols + c] /= diag }
            for r in 0..<rows where r != col {
                let factor = m[r * cols + col]
                if factor == 0 { continue }
                for c in col..<cols { m[r * cols + c] -= factor * m[col * cols + c] }
            }
        }
        let rhsCols = cols - rows
        var out = [Double](repeating: 0, count: rows * rhsCols)
        for r in 0..<rows {
            for c in 0..<rhsCols {
                out[r * rhsCols + c] = m[r * cols + rows + c]
            }
        }
        return out
    }

    private static func percentile(_ sorted: [Float], _ q: Float) -> Float {
        guard !sorted.isEmpty else { return 0 }
        let idx = min(sorted.count - 1, max(0, Int((Float(sorted.count - 1) * q).rounded())))
        return sorted[idx]
    }

    private static func smoothstep(_ x: Float, _ a: Float, _ b: Float) -> Float {
        let t = clamp((x - a) / (b - a), 0, 1)
        return t * t * (3 - 2 * t)
    }

    private static func shadowWeight(_ L: Float) -> Float { 1.0 - smoothstep(L, 0.18, 0.48) }
    private static func highlightWeight(_ L: Float) -> Float { smoothstep(L, 0.52, 0.82) }
    private static func midWeight(_ L: Float) -> Float { clamp(1.0 - shadowWeight(L) - highlightWeight(L), 0, 1) }

    private static func clamp(_ v: Float, _ low: Float, _ high: Float) -> Float {
        min(high, max(low, v))
    }

    private static func makeError(_ lang: AppLanguage, _ zh: String, _ en: String, code: Int) -> NSError {
        NSError(domain: "StyleFitter", code: code, userInfo: [
            NSLocalizedDescriptionKey: lang == .zhHant ? zh : en
        ])
    }

    // MARK: - lab

    private static func srgbToLinear(_ c: Float) -> Float {
        c <= 0.04045 ? c / 12.92 : powf((c + 0.055) / 1.055, 2.4)
    }

    private static func linearToSrgb(_ c: Float) -> Float {
        let v = min(1, max(0, c))
        return v <= 0.0031308 ? 12.92 * v : 1.055 * powf(v, 1.0 / 2.4) - 0.055
    }

    private static func rgbTolab(r: Float, g: Float, b: Float) -> (L: Float, a: Float, b: Float) {
        let lr = srgbToLinear(r)
        let lg = srgbToLinear(g)
        let lb = srgbToLinear(b)
        let l = cbrtf(0.4122214708 * lr + 0.5363325363 * lg + 0.0514459929 * lb)
        let m = cbrtf(0.2119034982 * lr + 0.6806995451 * lg + 0.1073969566 * lb)
        let s = cbrtf(0.0883024619 * lr + 0.2817188376 * lg + 0.6299787005 * lb)
        return (
            0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s,
            1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s,
            0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
        )
    }

    private static func labToRGB(L: Float, a: Float, b: Float) -> (r: Float, g: Float, b: Float) {
        let l_ = L + 0.3963377774 * a + 0.2158037573 * b
        let m_ = L - 0.1055613458 * a - 0.0638541728 * b
        let s_ = L - 0.0894841775 * a - 1.2914855480 * b
        let l = l_ * l_ * l_
        let m = m_ * m_ * m_
        let s = s_ * s_ * s_
        return (
            linearToSrgb(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s),
            linearToSrgb(-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s),
            linearToSrgb(-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s)
        )
    }
}