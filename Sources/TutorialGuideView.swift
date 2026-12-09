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
                    Text(settings.tr("捷徑與秒開設置", "Shortcuts & Quick Launch")).tag(1)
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
                        "點選上方毛玻璃列的格式按鈕切換「JPG / DNG / R+J」。當選為 DNG 或 R+J 時，快門外圈會變為琥珀金色，存進 iOS 原生相簿後左上角會直接顯示「RAW」標章。",
                        "Tap the format button to cycle JPG / DNG / R+J. In DNG or R+J mode, the shutter ring turns gold and iOS Photos displays an official RAW badge."
                    ),
                    settings.tr(
                        "即使選用「JPG」，底層依然是先擷取 12MP 純 Bayer RAW 並將銳化與亮度降噪設為 0.0 後顯影直出。拍完可點左下角縮圖檢視 RGGB 感光元件驗證代碼。",
                        "Even in JPG mode, the engine captures 12MP pure Bayer RAW first, sets sharpening & luminance NR to 0.0, and develops in Display P3."
                    )
                ]
            )

            GuideCard(
                icon: "camera.filters",
                title: settings.tr("2. 濾鏡選單、長按調強度與「照片抓色調」", "2. LUT Menu, Hold-to-Adjust & Photo Match"),
                bullets: [
                    settings.tr(
                        "單點「濾鏡」展開選單；選取濾鏡後，直接「長按濾鏡按鈕並上下滑動」即可無段微調 0%–100% 強度（即時同步於頂部規格列）。",
                        "Tap 'LUT' to open the picker. Once a LUT is active, press-and-hold the 'LUT' button and slide up/down to adjust 0%–100% strength."
                    ),
                    settings.tr(
                        "免找 .cube 檔秘訣：點選「✨ 照片抓色調」，從相簿挑一張其他相機拍出、你很喜歡的色調照片，系統會自動分析色偏與曲線生成專屬 3D LUT！",
                        "No .cube file needed: tap '✨ Match Photo' and pick any reference photo you love — the app automatically extracts its color look into a custom 3D LUT."
                    )
                ]
            )

            GuideCard(
                icon: "slider.vertical.3",
                title: settings.tr("3. 快門 / ISO / 白平衡 / 對焦手勢", "3. Pro Optical Controls Gesture"),
                bullets: [
                    settings.tr(
                        "長按下方「快門 / ISO / 白平衡 / 對焦」任一格 0.2 秒後上下滑動，即可直接微調數值，不會彈出佔畫面的滑桿列。",
                        "Press-and-hold Shutter, ISO, WB, or Focus for 0.2s and drag vertically to scrub smoothly without popping up extra bars."
                    ),
                    settings.tr(
                        "「單點一下」該參數格，即可瞬間恢復為 AUTO 自動模式。",
                        "Single-tap any manual parameter cell to immediately reset it back to AUTO."
                    )
                ]
            )

            GuideCard(
                icon: "hand.tap.fill",
                title: settings.tr("4. 對焦曝光、一鍵淨空與暗房編輯", "4. Focus/EV, Clean View & Darkroom Editor"),
                bullets: [
                    settings.tr(
                        "點選畫面對焦、上下滑動觀景窗調整 EV 曝光補償（點擊頂部 EV 數字可歸零）；長按畫面 0.5 秒可鎖定 AE/AF。",
                        "Tap viewfinder to focus, drag vertically for EV compensation (tap top EV readout to zero), or long-press 0.5s for AE/AF Lock."
                    ),
                    settings.tr(
                        "點右上角「👁️」可一鍵隱藏所有懸浮按鈕以淨空構圖；點左下角「編輯器」圖示可隨時開啟零銳化暗房調整曝光、高光陰影、底片顆粒與 LUT。",
                        "Tap top-right '👁️' for unobstructed framing. Open the built-in Editor anytime to re-grade DNG RAW or library photos."
                    )
                ]
            )
        }
    }

    // MARK: - 分頁 2：iPhone 動作按鈕 / 鎖定畫面 / 背面輕點捷徑設置指南
    private var shortcutSetupCards: some View {
        VStack(spacing: 14) {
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
