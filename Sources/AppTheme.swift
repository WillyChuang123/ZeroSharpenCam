import SwiftUI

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
}

extension Color {
    /// 強調色：深色背景用亮黃；淺色背景上亮黃對比不足，改用較深的琥珀色
    static func zscAccent(_ scheme: ColorScheme) -> Color {
        scheme == .dark ? .yellow : Color(red: 0.78, green: 0.52, blue: 0.0)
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