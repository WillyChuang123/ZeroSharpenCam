import AppIntents
import Foundation

/// 讓「捷徑」App 與動作按鈕設定頁可以直接看到 ZeroSharpenCam，不用自己建立捷徑。
@available(iOS 16.0, *)
struct OpenPhotoModeIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Photo Mode"
    static let description = IntentDescription("Open ZeroSharpenCam in photo mode.")
    static let openAppWhenRun: Bool = true

    func perform() async throws -> some IntentResult {
        UserDefaults.standard.set("photo", forKey: "zsc_pending_launch_mode")
        return .result()
    }
}

@available(iOS 16.0, *)
struct OpenVideoModeIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Video Mode"
    static let description = IntentDescription("Open ZeroSharpenCam in video mode.")
    static let openAppWhenRun: Bool = true

    func perform() async throws -> some IntentResult {
        UserDefaults.standard.set("video", forKey: "zsc_pending_launch_mode")
        return .result()
    }
}

@available(iOS 16.0, *)
struct ZeroSharpenShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: OpenPhotoModeIntent(),
            phrases: [
                "Open \(.applicationName) photo mode",
                "Take a photo with \(.applicationName)"
            ],
            shortTitle: "Photo Mode",
            systemImageName: "camera"
        )
        AppShortcut(
            intent: OpenVideoModeIntent(),
            phrases: [
                "Open \(.applicationName) video mode",
                "Record a video with \(.applicationName)"
            ],
            shortTitle: "Video Mode",
            systemImageName: "video"
        )
    }
}
