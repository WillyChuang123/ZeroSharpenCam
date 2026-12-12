import SwiftUI
import PhotosUI

/// 配對校準：用「原圖 + 套用目標濾鏡後的同一場景」回歸出最接近的 3D LUT
struct StyleMatchWizardView: View {
    @ObservedObject var cam: CameraEngine
    @ObservedObject var settings: AppSettingsStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @AppStorage(ZSCAppearance.storageKey) private var appearanceRaw: String = "dark"

    private struct PairSlot: Identifiable {
        let id = UUID()
        var source: CGImage? = nil
        var target: CGImage? = nil
        var sourcePreview: UIImage? = nil
        var targetPreview: UIImage? = nil
    }

    private final class PairBox: @unchecked Sendable {
        let pairs: [(source: CGImage, target: CGImage)]
        init(_ pairs: [(source: CGImage, target: CGImage)]) { self.pairs = pairs }
    }

    @State private var slots: [PairSlot] = [PairSlot()]
    @State private var styleName: String = ""
    @State private var isAnalyzing = false
    @State private var report: StyleFitter.PairedFitReport? = nil
    @State private var errorText: String? = nil

    private var effScheme: ColorScheme { ZSCAppearance.scheme(for: appearanceRaw) ?? colorScheme }
    private var accent: Color { Color.zscAccent(effScheme) }

    private var readyPairCount: Int {
        slots.filter { $0.source != nil && $0.target != nil }.count
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    tipsCard

                    ForEach(Array(slots.enumerated()), id: \.element.id) { index, slot in
                        pairCard(index: index, slot: slot)
                    }

                    if slots.count < 3 {
                        Button {
                            slots.append(PairSlot())
                            report = nil
                        } label: {
                            Label(settings.tr("再加一組不同場景（提高準確度）", "Add another scene (more accurate)"), systemImage: "plus.circle")
                                .font(.system(size: 13, weight: .semibold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                                .background(ZSCPalette.surface(effScheme))
                                .foregroundColor(accent)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                    }

                    TextField(settings.tr("濾鏡名稱（選填，最多 10 字）", "Name (optional, up to 10 chars)"), text: $styleName)
                        .textFieldStyle(.roundedBorder)
                        .submitLabel(.done)

                    Button {
                        analyze()
                    } label: {
                        HStack {
                            if isAnalyzing {
                                ProgressView()
                            }
                            Text(isAnalyzing
                                 ? settings.tr("分析中…", "Analyzing…")
                                 : settings.tr("分析並計算濾鏡", "Analyze & Compute"))
                                .fontWeight(.bold)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(readyPairCount > 0 ? accent : Color.gray.opacity(0.35))
                        .foregroundColor(effScheme == .dark ? .black : .white)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .disabled(readyPairCount == 0 || isAnalyzing)

                    if let errorText {
                        Text(errorText)
                            .font(.system(size: 12))
                            .foregroundColor(.red)
                    }

                    if let report {
                        resultCard(report)
                    }
                }
                .padding(16)
            }
            .background(ZSCPalette.background(effScheme).ignoresSafeArea())
            .navigationTitle(settings.tr("配對校準濾鏡", "Match a Filter"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(settings.tr("關閉", "Close")) { dismiss() }
                        .foregroundColor(accent)
                }
            }
        }
    }

    // MARK: - 說明

    private var tipsCard: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(settings.tr("怎麼做才最接近？", "How to get the closest match"))
                .font(.system(size: 14, weight: .bold))
            tip("1", settings.tr(
                "用本相機拍一張「原圖」（濾鏡選「原圖」，格式選 JPG 或 DNG）。",
                "Shoot an original with this camera (filter OFF, JPG or DNG)."
            ))
            tip("2", settings.tr(
                "【最準】把這張原圖匯入目標相機，套用想複製的濾鏡（強度 100%）後匯出。若目標相機無法匯入照片：直接用目標相機在同一位置、同一角度拍同一個場景（用腳架或靠穩）。",
                "[Most accurate] Import that original into the target camera, apply the filter you want to copy (100%) and export. If it can't import photos, shoot the same scene with the target camera from the same spot (tripod or braced)."
            ))
            tip("3", settings.tr(
                "兩張都不要裁切、旋轉或加其他效果，曝光與白平衡盡量固定。",
                "Don't crop, rotate or add other effects; keep exposure and white balance the same."
            ))
            tip("4", settings.tr(
                "選色彩豐富的場景（綠色植物、藍天、膚色、灰階都有），或多加一兩組不同場景，結果會更完整。",
                "Choose a colorful scene (greens, sky, skin, grays) or add one or two more scenes for fuller coverage."
            ))
        }
        .font(.system(size: 12))
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ZSCPalette.surface(effScheme))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func tip(_ number: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(number)
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundColor(accent)
                .frame(width: 14)
            Text(text)
                .foregroundColor(.primary.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - 一組配對

    private func pairCard(index: Int, slot: PairSlot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(settings.tr("第 \(index + 1) 組", "Scene \(index + 1)"))
                    .font(.system(size: 13, weight: .bold))
                Spacer()
                if slots.count > 1 {
                    Button {
                        slots.remove(at: index)
                        report = nil
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 12))
                            .foregroundColor(.red.opacity(0.85))
                    }
                }
            }

            HStack(spacing: 10) {
                PhotoPickTile(
                    title: settings.tr("① 原圖", "① Original"),
                    hint: settings.tr("本相機拍的", "From this camera"),
                    preview: slot.sourcePreview,
                    scheme: effScheme
                ) { cg, ui in
                    slots[index].source = cg
                    slots[index].sourcePreview = ui
                    report = nil
                    errorText = nil
                }
                PhotoPickTile(
                    title: settings.tr("② 套用濾鏡後", "② Filtered"),
                    hint: settings.tr("目標相機的結果", "From the target camera"),
                    preview: slot.targetPreview,
                    scheme: effScheme
                ) { cg, ui in
                    slots[index].target = cg
                    slots[index].targetPreview = ui
                    report = nil
                    errorText = nil
                }
            }
        }
        .padding(14)
        .background(ZSCPalette.surface(effScheme))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: - 結果

    private func resultCard(_ report: StyleFitter.PairedFitReport) -> some View {
        let alignText: String
        if report.alignmentScore >= 0.9 {
            alignText = settings.tr("良好", "Good")
        } else if report.alignmentScore >= 0.75 {
            alignText = settings.tr("尚可", "Fair")
        } else {
            alignText = settings.tr("偏低，建議重拍", "Low — consider reshooting")
        }

        let errText: String
        if report.fitErrorPercent < 1.5 {
            errText = settings.tr("非常接近", "Very close")
        } else if report.fitErrorPercent < 3.0 {
            errText = settings.tr("接近", "Close")
        } else {
            errText = settings.tr("有明顯差異（可能是構圖不一致，或目標濾鏡含局部處理）", "Noticeable gap (misaligned shots or local effects)")
        }

        let covText: String
        if report.coveragePercent >= 60 {
            covText = settings.tr("充足", "Good")
        } else if report.coveragePercent >= 30 {
            covText = settings.tr("普通，再加一組不同色彩的場景會更好", "Fair — add a scene with other colors")
        } else {
            covText = settings.tr("偏低，請加入色彩更豐富的場景", "Low — add a more colorful scene")
        }

        return VStack(alignment: .leading, spacing: 8) {
            Text(settings.tr("計算完成", "Result"))
                .font(.system(size: 14, weight: .bold))
            resultRow(settings.tr("構圖對齊", "Alignment"), "\(Int((report.alignmentScore * 100).rounded()))% · \(alignText)")
            resultRow(settings.tr("色彩誤差", "Color error"), String(format: "%.1f%% · %@", report.fitErrorPercent, errText))
            resultRow(settings.tr("色彩涵蓋", "Coverage"), "\(Int(report.coveragePercent.rounded()))% · \(covText)")

            Button {
                let trimmed = styleName.trimmingCharacters(in: .whitespacesAndNewlines)
                if cam.addCustomStyleFromCubeContent(report.cube, customName: trimmed.isEmpty ? nil : trimmed, lang: settings.language) != nil {
                    dismiss()
                }
            } label: {
                Text(settings.tr("儲存為自訂濾鏡", "Save as Custom Filter"))
                    .fontWeight(.bold)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .background(accent)
                    .foregroundColor(effScheme == .dark ? .black : .white)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            .padding(.top, 4)

            Text(settings.tr(
                "自訂濾鏡最多 \(LUTManager.maxCustomStyleCount) 組，超過時會覆蓋最舊的一組。",
                "Up to \(LUTManager.maxCustomStyleCount) custom filters; the oldest is replaced when full."
            ))
            .font(.system(size: 11))
            .foregroundColor(.secondary)
        }
        .font(.system(size: 12))
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(ZSCPalette.surface(effScheme))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func resultRow(_ title: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text(title)
                .foregroundColor(.secondary)
                .frame(width: 64, alignment: .leading)
            Text(value)
                .foregroundColor(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - 運算

    private func analyze() {
        let pairs: [(source: CGImage, target: CGImage)] = slots.compactMap { slot in
            guard let s = slot.source, let t = slot.target else { return nil }
            return (source: s, target: t)
        }
        guard !pairs.isEmpty else { return }

        isAnalyzing = true
        errorText = nil
        report = nil
        let lang = settings.language
        let box = PairBox(pairs)

        Task { @MainActor in
            do {
                let result = try await Task.detached(priority: .userInitiated) {
                    try StyleFitter.fitPairedStyleCube(pairs: box.pairs, lang: lang)
                }.value
                report = result
            } catch {
                errorText = error.localizedDescription
            }
            isAnalyzing = false
        }
    }
}

// MARK: - 選圖方塊

private struct PhotoPickTile: View {
    let title: String
    let hint: String
    let preview: UIImage?
    let scheme: ColorScheme
    let onPicked: (CGImage, UIImage) -> Void

    @State private var item: PhotosPickerItem? = nil

    var body: some View {
        PhotosPicker(selection: $item, matching: .images) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.primary.opacity(0.06))

                if let preview {
                    Image(uiImage: preview)
                        .resizable()
                        .scaledToFill()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .clipped()
                } else {
                    VStack(spacing: 4) {
                        Image(systemName: "photo.badge.plus")
                            .font(.system(size: 20))
                        Text(title)
                            .font(.system(size: 12, weight: .bold))
                        Text(hint)
                            .font(.system(size: 10))
                            .foregroundColor(.secondary)
                    }
                    .foregroundColor(Color.zscAccent(scheme))
                }
            }
            .frame(height: 120)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(Color.primary.opacity(0.15), lineWidth: 0.8)
            )
        }
        .onValueChange(of: item) { newItem in
            guard let newItem else { return }
            Task { @MainActor in
                if let data = try? await newItem.loadTransferable(type: Data.self),
                   let cg = StyleFitter.loadDownsampledCGImage(from: data, maxPixel: 1280) {
                    onPicked(cg, UIImage(cgImage: cg))
                }
            }
        }
    }
}