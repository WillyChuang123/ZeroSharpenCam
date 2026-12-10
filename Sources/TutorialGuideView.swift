import SwiftUI
import UIKit

struct TutorialGuideView: View {
    @ObservedObject var settings: AppSettingsStore
    @Environment(\.dismiss) private var dismiss

    @State private var selectedSection = 0
    @State private var copiedTag: String? = nil

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("", selection: $selectedSection) {
                    Text(settings.tr("手勢與功能教學", "Controls & RAW Guide")).tag(0)
                    Text(settings.tr("實體鍵與捷徑秒開", "Hardware Button & Shortcuts")).tag(1)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                ScrollView {
                    if selectedSection == 0 {
                        gestureAndFeatureCards
                            .padding(16)
                    } else {
                        shortcutSetupCards
                            .padding(16)
                    }
                }
            }
            .background(Color.black.ignoresSafeArea())
            .navigationTitle(settings.tr("使用教學與捷徑", "Guide & Shortcuts"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(settings.tr("開始拍攝", "Done")) {
                        dismiss()
                    }
                    .fontWeight(.bold)
                    .foregroundColor(.yellow)
                }
            }
        }
        .preferredColorScheme(.dark)
    }

    // MARK: - 分頁 1：手勢與純 Bayer RAW 驗證教學
    private var gestureAndFeatureCards: some View {
        VStack(spacing: 14) {
            GuideCard(
                icon: "checkmark.seal.fill",
                title: settings.tr("1. 如何確認拍到純 Bayer RAW？", "1. Verify Pure Bayer RAW Capture"),
                bullets: [
                    settings.tr(
                        "點選下方快捷毛玻璃列的格式按鈕切換「JPG / DNG / R+J」。當選為 DNG 或 R+J 時，快門外圈會變為琥珀金色，存進 iOS 原生相簿後左上角會直接顯示「RAW」標章。",
                        "Tap the format button in the lower control bar to cycle JPG / DNG / R+J. In DNG or R+J mode, the shutter ring turns gold and iOS Photos displays an official RAW badge."
                    ),
                    settings.tr(
                        "即使選用「JPG」，底層依然是先擷取 12MP 純 Bayer RAW 並將銳化與亮度降噪設為 0.0 後顯影直出。拍完可點左下角相片集檢視 RGGB 感光元件驗證代碼。",
                        "Even in JPG mode, the engine captures 12MP pure Bayer RAW first, sets sharpening & luminance NR to 0.0, and develops in Display P3."
                    )
                ]
            )

            GuideCard(
                icon: "viewfinder",
                title: settings.tr("2. 單手焦段滑選、框線裁切、直方圖與水平儀", "2. Thumb-Zone Focal Scrub, Framelines, Histogram & Level"),
                bullets: [
                    settings.tr(
                        "快捷膠囊已下移至大拇指舒適區：「單點焦段鈕」依序切換，「長按焦段鈕並左右滑動」可一次展開 13 / 24 / 26 / 28 / 35 / 50mm 與望遠端快速滑選；切換實體鏡頭時自動以磨砂模糊柔順過渡。",
                        "Single-tap the focal button to cycle, or press-and-hold + slide horizontally to scrub across 13 / 24 / 26 / 28 / 35 / 50mm & Telephoto presets with frosted lens-switch transitions."
                    ),
                    settings.tr(
                        "新增獨立「EV 按鈕」（單點歸零 0.0、長按上下/左右滑動微調補償）。於「設定 → 觀景窗」可自由開關「即時亮度直方圖」、「電子水平儀」與旁軸相機風格的「同畫面焦段裁切框線」。橫拍時介面圖示會自動跟隨旋轉。",
                        "Dedicated EV button supports tap-to-reset and hold-to-scrub. Toggle Live Histogram, Horizon Spirit Level, and Leica/GR-style in-frame Focal Crop Framelines in Settings."
                    )
                ]
            )

            GuideCard(
                icon: "camera.filters",
                title: settings.tr("3. 富士 / 理光 LUT 轉盤與 5 組自訂風格", "3. Fujifilm / Ricoh LUT Dial & 5 Custom Styles"),
                bullets: [
                    settings.tr(
                        "內建官方校準富士（ETN / XME / EBB / WDR / FCC / FCN / AST / VEL / ACR）與理光 GR（RGP / RGN / RGB）濾鏡；點右下角「LUT」左右滑動選取，長按上下滑動微調 0%–100% 強度。",
                        "Includes calibrated Fujifilm (ETN / XME / EBB / WDR / FCC / FCN / AST / VEL / ACR) & Ricoh GR simulations. Swipe to switch; hold and drag vertically for 0%–100% intensity."
                    ),
                    settings.tr(
                        "點選轉盤最左側「+」挑選參考照片即可提取專屬 3D LUT（上限 5 組，可手動刪除或滿額自動覆蓋最舊一組）。",
                        "Tap '+' on the left to extract a custom 3D LUT from any reference photo (up to 5 slots with manual delete & FIFO auto-overwrite)."
                    )
                ]
            )

            GuideCard(
                icon: "slider.horizontal.below.rectangle",
                title: settings.tr("4. 零重複空間相簿、左右滑動比對與專業暗房", "4. Zero-Copy Gallery, Swipe Compare & Pro Darkroom"),
                bullets: [
                    settings.tr(
                        "相片集直接連結 iOS 系統相簿 PHAsset 索引，重開 App 永久保留拍攝紀錄且「零重複佔用手機容量」；支援「全部 / RAW / JPG / 匯入」快速篩選、批次多選分享與刪除，放大檢視時可左右滑動快速比對上下張。",
                        "Gallery links directly to iOS Photos via PHAsset IDs — persisting across app restarts with zero duplicate storage. Includes ALL/RAW/JPG/Imported filters, multi-select, and left/right swipe comparison."
                    ),
                    settings.tr(
                        "內建專業暗房全面升級：支援「RGB / R / G / B 色彩曲線」、「8 色相 HSL 混色器」、「銀鹽顆粒預設集（細緻 100 / 經典 400 / 粗獷 1600）」以及無黑邊「垂直 / 水平立體梯形校正」。",
                        "Pro Darkroom features interactive RGB/R/G/B Tone Curves, 8-Color HSL Mixer, Film Grain Presets (100/400/1600), and borderless 3D Vertical/Horizontal Keystone correction."
                    )
                ]
            )
        }
    }

    // MARK: - 分頁 2：iPhone 相機控制滑動變焦 / 動作按鈕 / 鎖定畫面捷徑指南
    private var shortcutSetupCards: some View {
        VStack(spacing: 14) {
            GuideCard(
                icon: "camera.aperture",
                title: settings.tr("實體「相機控制鍵」滑動調焦距與快門 (iPhone 16 / 17+)", "Physical Camera Control Sliding Zoom & Shutter (iPhone 16+)"),
                bullets: [
                    settings.tr(
                        "ZeroSharpenCam 已原生整合 iOS 18+ 硬體「相機控制鍵 (Camera Control)」電容觸控滑軌：拍攝時輕按側邊相機鍵即可喚出「焦距 (mm)」與「曝光補償 (EV)」硬體滑桿，像原生相機一樣手指左右滑動無段變焦、全按直接觸發純 Bayer RAW 快門！",
                        "Natively integrates iOS 18+ hardware Camera Control capacitive sliders: lightly press and slide your finger on the side Camera Control button to smoothly zoom 35mm focal length or EV, and full-press to capture Pure Bayer RAW!"
                    ),
                    settings.tr(
                        "在 iOS 17.2+ 機型上，按壓音量鍵或側邊快門鍵亦會透過硬體事件直連快門，不會誤觸系統音量條。",
                        "On iOS 17.2+, physical volume/shutter presses also trigger hardware capture directly without changing media volume."
                    )
                ]
            )

            GuideCard(
                icon: "bolt.circle.fill",
                title: settings.tr("方式 A：iPhone 動作按鈕秒開 (15 Pro 以上)", "Option A: iPhone Action Button (15 Pro+)"),
                bullets: [
                    settings.tr(
                        "1. 先打開 iOS「捷徑 (Shortcuts)」App → 點右上角「+」→ 加入動作「開啟 App」→ 選擇「ZeroSharpenCam」並儲存。",
                        "1. Open iOS 'Shortcuts' app → tap '+' → add 'Open App' action → choose 'ZeroSharpenCam' and save."
                    ),
                    settings.tr(
                        "2. 前往 iOS「設定 → 動作按鈕」→ 滑動到「捷徑」→ 選擇剛建立的 ZeroSharpenCam 捷徑，長按側邊實體鍵即可一秒啟動相機！",
                        "2. Go to iOS Settings → Action Button → swipe to 'Shortcut' → select your ZeroSharpenCam shortcut."
                    )
                ]
            )

            GuideCard(
                icon: "lock.iphone",
                title: settings.tr("方式 B：鎖定畫面右下角相機鍵替換 (iOS 18+)", "Option B: Lock Screen Camera Button (iOS 18+)"),
                bullets: [
                    settings.tr(
                        "1. 在 iPhone 鎖定畫面長按空白處 → 點選底部「自訂」→ 選擇「鎖定畫面」。",
                        "1. Long-press your iPhone Lock Screen → tap 'Customize' → choose 'Lock Screen'."
                    ),
                    settings.tr(
                        "2. 點選右下角原廠相機圖示上的「—」移除 → 點擊「+」→ 搜尋「開啟 App」→ 選擇「ZeroSharpenCam」完成替換！",
                        "2. Tap '—' on the bottom-right camera control → tap '+' → choose 'Open App' → select 'ZeroSharpenCam'."
                    )
                ]
            )

            GuideCard(
                icon: "hand.point.up.left.fill",
                title: settings.tr("方式 C：輕點機背兩下啟動 (全機型適用)", "Option C: Back Tap Quick Launch (All iPhones)"),
                bullets: [
                    settings.tr(
                        "1. 於「捷徑」App 建立開啟 ZeroSharpenCam 的捷徑。",
                        "1. Create an 'Open ZeroSharpenCam' shortcut in the Shortcuts app."
                    ),
                    settings.tr(
                        "2. 前往 iOS「設定 → 輔助使用 → 觸控 → 背面輕點 → 點兩下」，勾選該捷徑即可敲兩下機背開啟相機。",
                        "2. Go to iOS Settings → Accessibility → Touch → Back Tap → Double Tap, and select your shortcut."
                    )
                ]
            )

            // 進階 URL Scheme 直達拍照或錄影模式 + 一鍵開啟捷徑 App
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "link.circle.fill")
                        .foregroundColor(.yellow)
                    Text(settings.tr("進階捷徑網址 (直達拍照或錄影模式)", "Direct Mode URL Schemes"))
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(.white)
                }

                Text(settings.tr(
                    "在「捷徑」App 中使用「打開 URL」動作貼上下列網址，可指定啟動時直接進入純 RAW 拍照或即時 LUT 錄影模式：",
                    "Use 'Open URLs' in iOS Shortcuts with either link below to jump straight into Pure RAW Photo or LUT Video mode:"
                ))
                .font(.system(size: 12))
                .foregroundColor(.white.opacity(0.75))

                urlCopyRow(
                    title: settings.tr("直達拍照模式", "Photo Mode"),
                    scheme: "zerosharpencam://photo"
                )

                urlCopyRow(
                    title: settings.tr("直達錄影模式", "Video Mode"),
                    scheme: "zerosharpencam://video"
                )

                Button {
                    if let url = URL(string: "shortcuts://") {
                        UIApplication.shared.open(url)
                    }
                } label: {
                    HStack {
                        Image(systemName: "arrow.up.forward.app.fill")
                        Text(settings.tr("一鍵打開 iOS「捷徑」App 設定", "Open iOS Shortcuts App"))
                            .fontWeight(.bold)
                    }
                    .font(.system(size: 13))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
                    .background(Color.yellow)
                    .foregroundColor(.black)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .padding(.top, 4)
            }
            .padding(15)
            .background(Color.white.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    private func urlCopyRow(title: String, scheme: String) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.gray)
                Text(scheme)
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                    .foregroundColor(.yellow)
            }
            Spacer()
            Button {
                UIPasteboard.general.string = scheme
                copiedTag = scheme
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    if copiedTag == scheme { copiedTag = nil }
                }
            } label: {
                Text(copiedTag == scheme ? settings.tr("已複製", "Copied") : settings.tr("複製", "Copy"))
                    .font(.system(size: 11, weight: .bold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(copiedTag == scheme ? Color.green : Color.white.opacity(0.16))
                    .foregroundColor(copiedTag == scheme ? .black : .white)
                    .clipShape(Capsule())
            }
        }
        .padding(10)
        .background(Color.black.opacity(0.35))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

private struct GuideCard: View {
    let icon: String
    let title: String
    let bullets: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(.yellow)
                Text(title)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(.white)
            }

            ForEach(bullets, id: \.self) { text in
                HStack(alignment: .top, spacing: 6) {
                    Text("•")
                        .foregroundColor(.yellow)
                    Text(text)
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(0.82))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color.white.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}
