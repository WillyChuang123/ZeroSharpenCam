import SwiftUI
import UIKit

/// 全 App 共用的外觀設定（相機 / 相片集 / 設定頁 / 教學頁都使用同一個選項）
enum ZSCAppearance {
    static let storageKey = "zsc_app_appearance"

    /// dark（預設，維持原本風格）/ light / system（跟隨系統）
    static func scheme(for raw: String) -> ColorScheme? {
        switch raw {
        case "light": return .light
        case "system": return nil
        default: return .dark
        }
    }

    /// 取得「實際生效」的外觀：跟隨系統時讀取系統目前的深淺色
    static func resolvedScheme(_ raw: String) -> ColorScheme {
        if let forced = scheme(for: raw) { return forced }
        return UIScreen.main.traitCollection.userInterfaceStyle == .dark ? .dark : .light
    }

    /// 直接套用到所有視窗（UIKit 層級）。
    /// 只靠 SwiftUI 的 preferredColorScheme，已經開啟的設定頁 / 相簿等 sheet 不會同步更新；
    /// 改成設定視窗的 overrideUserInterfaceStyle 後，所有已開啟的畫面會立即跟著切換。
    @MainActor
    static func applyWindowStyle(_ raw: String) {
        let style: UIUserInterfaceStyle
        switch raw {
        case "light": style = .light
        case "system": style = .unspecified
        default: style = .dark
        }
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else { continue }
            for window in windowScene.windows {
                window.overrideUserInterfaceStyle = style
            }
        }
    }
}

/// 色票：#F4F4F1（紙白）與 #6D5E54（灰褐）
///
/// - 淺色模式：背景 #F4F4F1、強調色 #6D5E54
/// - 深色模式：背景由 #6D5E54 加深而來（仍維持深色）；若想讓深色模式直接使用 #6D5E54 本色，
///   把 `darkBackground` 改成 `taupe` 即可
enum ZSCPalette {
    static let paper = Color(red: 244.0 / 255.0, green: 244.0 / 255.0, blue: 241.0 / 255.0)   // #F4F4F1
    static let taupe = Color(red: 109.0 / 255.0, green: 94.0 / 255.0, blue: 84.0 / 255.0)     // #6D5E54
    static let darkBackground = Color(red: 38.0 / 255.0, green: 33.0 / 255.0, blue: 29.0 / 255.0)
    static let darkSurface = Color(red: 54.0 / 255.0, green: 48.0 / 255.0, blue: 43.0 / 255.0)

    /// 頁面底色（設定頁、相簿格狀頁、教學頁、清單管理）
    static func background(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? darkBackground : paper
    }

    /// 卡片 / 群組底色
    static func surface(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? darkSurface : Color.white.opacity(0.72)
    }

    /// 相機畫面在淺色模式下的取景框外底色（渲染器也使用同一個顏色）
    static let cameraLightBackdrop = UIColor(red: 244.0 / 255.0, green: 244.0 / 255.0, blue: 241.0 / 255.0, alpha: 1.0)
}

extension Color {
    /// 強調色：深色背景維持亮黃（作為「作用中」的訊號）；淺色模式使用 #6D5E54
    static func zscAccent(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? .yellow : ZSCPalette.taupe
    }
}

extension View {
    /// onChange 的相容包裝：iOS 17 以上使用新寫法（兩個參數的 closure），iOS 16 退回舊寫法。
    /// 專案最低支援 iOS 16.0，直接使用新寫法會無法編譯。
    @ViewBuilder
    func onValueChange<V: Equatable>(of value: V, perform action: @escaping (V) -> Void) -> some View {
        if #available(iOS 17.0, *) {
            self.onChange(of: value) { _, newValue in action(newValue) }
        } else {
            self.onChange(of: value, perform: action)
        }
    }
}