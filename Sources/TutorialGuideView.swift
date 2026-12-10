import SwiftUI
import UIKit

struct TutorialGuideView: View {
    @ObservedObject var settings: AppSettingsStore
    @Environment(\.dismiss) private var dismiss

    @State private var selectedSection = 0
    @State private var copiedTag: String? = nil
    @Environment(\.colorScheme) private var colorScheme
    /// 與設定頁共用同一個外觀選項（dark / light / system）
    @AppStorage("zsc_settings_appearance") private var appearanceRaw: String = "dark"

    private var preferredScheme: ColorScheme? {
        switch appearanceRaw {
        case "light": return .light
        case "system": return nil
        default: return .dark
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("", selection: $selectedSection) {
                    Text(settings.tr("手勢與功能教學", "Controls & RAW Guide")).tag(0)
                    Text(settings.tr("實體按鈕與快速開啟", "Buttons & Quick Launch")).tag(1)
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
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
            .navigationTitle(settings.tr("使用教學與捷徑", "Guide & Shortcuts"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(settings.tr("開始拍攝", "Done")) {
                        dismiss()
                    }
                    .fontWeight(.bold)
                    .foregroundColor(Color.tutorialAccent(colorScheme))
                }
            }
        }
        .preferredColorScheme(preferredScheme)
    }

    // MARK: - 分頁 1：手勢與純 Bayer RAW 驗證教學
    private var gestureAndFeatureCards: some View {
        VStack(spacing: 14) {
            GuideCard(
                icon: "checkmark.seal.fill",
                title: settings.tr("1. 如何確認拍到 RAW？", "1. How to Confirm a RAW Shot"),
                bullets: [
                    settings.tr(
                        "點選下方快捷毛玻璃列的格式按鈕切換「JPG / DNG / R+J」。當選為 DNG 或 R+J 時，快門外圈會變為琥珀金色，存進 iOS 原生相簿後左上角會直接顯示「RAW」標章。",
                        "Tap the format button in the lower control bar to cycle JPG / DNG / R+J. In DNG or R+J mode, the shutter ring turns gold and iOS Photos displays an official RAW badge."
                    ),
                    settings.tr(
                        "就算選「JPG」，App 也是先拍 12MP 的 RAW，再關掉銳化與降噪後輸出，所以畫面不會被手機演算法加強。",
                        "Even in JPG mode, the app shoots a 12MP RAW first, then outputs it with sharpening and noise reduction turned off."
                    )
                ]
            )

            GuideCard(
                icon: "viewfinder",
                title: settings.tr("2. 單手焦段滑選、框線裁切、直方圖與水平儀", "2. Thumb-Zone Focal Scrub, Framelines, Histogram & Level"),
                bullets: [
                    settings.tr(
                        "「單點焦段鈕」依序切換，「長按焦段鈕並左右滑動」可一次展開 13 / 24 / 26 / 28 / 35 / 50mm 與望遠端快速滑選。",
                        "Single-tap the focal button to cycle, or press-and-hold + slide horizontally to scrub across 13 / 24 / 26 / 28 / 35 / 50mm."
                    ),
                    settings.tr(
                        "「EV 按鈕」（單點歸零 0.0、長按上下/左右滑動微調補償）。於「設定 → 觀景窗」可自由開關「即時亮度直方圖」、「電子水平儀」與旁軸相機風格的「同畫面焦段裁切框線」。橫拍時介面圖示會自動跟隨旋轉。",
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
                title: settings.tr("4. 相片集與暗房編輯", "4. Gallery & Darkroom"),
                bullets: [
                    settings.tr(
                        "照片只存在系統相簿，App 直接讀取，重開後仍看得到，也不會多佔手機空間。可用「全部 / RAW / JPG / 匯入」篩選、多選分享或刪除，放大檢視時左右滑動即可比對前後張。",
                        "Photos are stored only in iOS Photos and read from there, so they stay after restarting and use no extra space. Filter by All / RAW / JPG / Imported, multi-select to share or delete, and swipe left/right to compare shots."
                    ),
                    settings.tr(
                        "內建專業暗房全面升級：支援「RGB / R / G / B 色彩曲線」、「8 色相 HSL 混色器」、「銀鹽顆粒預設集（細緻 100 / 經典 400 / 粗獷 1600）」以及無黑邊「垂直 / 水平立體梯形校正」。",
                        "Pro Darkroom features interactive RGB/R/G/B Tone Curves, 8-Color HSL Mixer, Film Grain Presets (100/400/1600), and borderless 3D Vertical/Horizontal Keystone correction."
                    )
                ]
            )
        }
    }

    // MARK: - 分頁 2：實體按鈕與快速開啟
    private var shortcutSetupCards: some View {
        VStack(spacing: 14) {
            GuideCard(
                icon: "bolt.circle.fill",
                title: settings.tr("動作按鈕 (iPhone 15 Pro 以上)", "Action Button (iPhone 15 Pro+)"),
                bullets: [
                    settings.tr(
                        "1. 打開 iPhone「設定」→「動作按鈕」，往左滑到「捷徑」。",
                        "1. Open iPhone Settings → Action Button, and swipe to \"Shortcut\"."
                    ),
                    settings.tr(
                        "2. 點「選擇捷徑」，在清單找到 ZeroSharpenCam，選「Photo Mode」(拍照) 或「Video Mode」(錄影)。不用自己建立捷徑。",
                        "2. Tap \"Choose a Shortcut\", find ZeroSharpenCam and pick \"Photo Mode\" or \"Video Mode\". No need to build one yourself."
                    ),
                    settings.tr(
                        "3. 之後長按動作按鈕就會直接開啟相機。",
                        "3. Press and hold the Action Button to open the camera."
                    )
                ]
            )

            GuideCard(
                icon: "camera.aperture",
                title: settings.tr("相機控制鍵 (iPhone 16 以上)", "Camera Control (iPhone 16+)"),
                bullets: [
                    settings.tr(
                        "App 開啟後，輕按相機控制鍵可用手指左右滑動調整焦距與曝光補償，按下去即拍照。",
                        "Once the app is open, lightly press Camera Control and slide to change focal length or exposure. Press fully to shoot."
                    ),
                    settings.tr(
                        "目前 iOS 只允許特定相機擴充的 App 設為「按一下開啟」，第三方 App 暫時不能指定。想快速開啟請用動作按鈕或鎖定畫面。",
                        "iOS currently only lets camera-extension apps be set as the Camera Control launcher, so quick launch uses the Action Button or Lock Screen instead."
                    )
                ]
            )

            GuideCard(
                icon: "lock.iphone",
                title: settings.tr("鎖定畫面快速開啟 (iOS 18 以上)", "Lock Screen Quick Launch (iOS 18+)"),
                bullets: [
                    settings.tr(
                        "1. 長按鎖定畫面 →「自訂」→ 選「鎖定畫面」，點下方控制項的「+」。",
                        "1. Long-press the Lock Screen → Customize → Lock Screen, then tap \"+\" on a control."
                    ),
                    settings.tr(
                        "2. 找到「捷徑」控制項，選擇 ZeroSharpenCam 的「Photo Mode」，完成。",
                        "2. Choose the Shortcuts control and pick ZeroSharpenCam \"Photo Mode\"."
                    )
                ]
            )

            GuideCard(
                icon: "hand.point.up.left.fill",
                title: settings.tr("輕點機背兩下 (所有機型)", "Back Tap (All iPhones)"),
                bullets: [
                    settings.tr(
                        "前往「設定 → 輔助使用 → 觸控 → 背面輕點 → 點兩下」，選 ZeroSharpenCam 的「Photo Mode」。",
                        "Go to Settings → Accessibility → Touch → Back Tap → Double Tap and choose ZeroSharpenCam \"Photo Mode\"."
                    )
                ]
            )

            // 進階 URL Scheme 直達拍照或錄影模式 + 一鍵開啟捷徑 App
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "link.circle.fill")
                        .foregroundColor(Color.tutorialAccent(colorScheme))
                    Text(settings.tr("進階捷徑網址 (直達拍照或錄影模式)", "Direct Mode URL Schemes"))
                        .font(.system(size: 14, weight: .bold))
                        .foregroundColor(.primary)
                }

                Text(settings.tr(
                    "在「捷徑」App 中使用「打開 URL」動作貼上下列網址，可指定啟動時直接進入純 RAW 拍照或即時 LUT 錄影模式：",
                    "Use 'Open URLs' in iOS Shortcuts with either link below to jump straight into Pure RAW Photo or LUT Video mode:"
                ))
                .font(.system(size: 12))
                .foregroundColor(.secondary)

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
            .background(Color(.secondarySystemGroupedBackground))
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    private func urlCopyRow(title: String, scheme: String) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(.secondary)
                Text(scheme)
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                    .foregroundColor(Color.tutorialAccent(colorScheme))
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
                    .background(copiedTag == scheme ? Color.green : Color.primary.opacity(0.12))
                    .foregroundColor(copiedTag == scheme ? .black : .primary)
                    .clipShape(Capsule())
            }
        }
        .padding(10)
        .background(Color.primary.opacity(0.06))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

private extension Color {
    /// 深色用亮黃；淺色背景改用較深的琥珀色以維持對比
    static func tutorialAccent(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? .yellow : Color(red: 0.78, green: 0.52, blue: 0.0)
    }
}

private struct GuideCard: View {
    @Environment(\.colorScheme) private var colorScheme
    let icon: String
    let title: String
    let bullets: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(Color.tutorialAccent(colorScheme))
                Text(title)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundColor(.primary)
            }

            ForEach(bullets, id: \.self) { text in
                HStack(alignment: .top, spacing: 6) {
                    Text("•")
                        .foregroundColor(Color.tutorialAccent(colorScheme))
                    Text(text)
                        .font(.system(size: 12))
                        .foregroundColor(.primary.opacity(0.82))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}