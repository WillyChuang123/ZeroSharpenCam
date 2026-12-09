# ZeroSharpenCam

[English](#english-documentation) | [繁體中文](#繁體中文說明)

---

<a id="english-documentation"></a>

## ZeroSharpenCam (English)

**ZeroSharpenCam** is a hardware-level, zero-sharpening pure **Bayer RAW** camera and darkroom tool crafted for iPhone (built with SwiftUI, AVFoundation, Core Image, and Metal). By explicitly bypassing Apple ProRAW's multi-frame computational pipeline and decoding raw sensor data with `0.0` sharpening and `0.0` luminance noise smearing, it restores an organic, optical film-like texture — complete with live 60fps 3D LUT previewing, 4K LUT video recording, and a built-in non-destructive darkroom editor.

### Key Features

- **Pure Hardware Bayer RAW Zero-Sharpening Pipeline (`JPG` / `DNG` / `RAW+JPG`)**
  - Explicitly disables Apple ProRAW (`isAppleProRAWEnabled = false`) to capture native 12MP Bayer CFA (`RGGB` / `BGGR`) raw sensor data.
  - Decodes via `CIRAWFilter` with physical-level overrides (`sharpnessAmount = 0.0`, `luminanceNoiseReductionAmount = 0.0`) in the **Display P3** wide color gamut, supporting pure `.DNG`, zero-sharpened `.JPG`, or combined `RAW+JPG` PhotoKit assets.
- **Infinite Gradient 3D LUT Dial + Photo Color Match Styles**
  - Built-in concise 3-letter film & optical stock codes (`NEG` Classic Neg, `GLD` Warm Gold, `AIR` Airy Cyan, `MNO` Silver Mono, plus `CHR` / `FDE` / `INS` / `PRC` / `TRF` / `NOR` / `TNL`) to keep the top telemetry bar crisp and fixed-width.
  - **Infinite Wrap-Around Gradient Carousel**: Seamless circular loop with edge gradient fade-outs; swipe left/right to select a LUT, then **press-and-hold + drag vertically** to scrub `0%–100%` filter intensity.
  - **Custom Style Extraction (Up to 5 Styles, Delete or FIFO Overwrite)**: Tap `+` on the far left of the dial and pick any reference photo from your album to automatically extract its color cast and tonal curve in perceptual Oklab space into a 3D LUT — placed directly to the left of Original (`OFF`). Custom styles can be deleted or renamed anytime, and when all 5 slots are full, adding a new photo prompts to automatically overwrite the oldest style in upload order.
- **Fixed-Canvas Frosted-Glass Viewfinder & Tactile Pro Controls**
  - The base Metal viewfinder stays locked at full-screen geometry with zero resizing or layout jumps when menus open or close; includes one-tap Clean View (`👁`) for unobstructed framing and instant **English / 繁體中文** switching.
  - Auto-discovers all physical rear lenses (single-tap focal length cycling) and supports press-and-hold vertical scrubbing for **Aperture (with variable-aperture hardware reservation), Shutter, ISO, White Balance, and Manual Focus** (single-tap to reset to `AUTO`).
- **Real-Time 3D LUT Video Recording & Gallery Darkroom Workflow**
  - Records `4K / 1080p` (`24 / 30 / 60 fps`, `HEVC` / `H.264`) video with live 3D LUT grading and synchronized audio.
  - Tap the bottom-left **Gallery** button to browse captured shots, authorize & import photos from your iOS Photo Library, inspect verified Bayer RAW metadata, and enter the **built-in non-destructive Darkroom Editor** (Exposure, Highlights/Shadows, Warmth, Film Grain, Crop/Rotate, Hold-to-Compare Original).
- **iPhone Quick-Launch Shortcuts Support**
  - Supports `zerosharpencam://photo` and `zerosharpencam://video` URL schemes for instant launching via the iPhone **Action Button**, **iOS 18+ Lock Screen Camera Button replacement**, or **Back Tap**.

---

### Free Trial & Installation Guide

Publishing officially on the Apple App Store (or distributing external TestFlight links) requires an annual **Apple Developer Program membership (99 USD / year)**. Before official store publication, you can install and test ZeroSharpenCam on your own iPhone **completely free** using a standard personal Apple ID via either method below:

#### Option 1: GitHub Actions Automated IPA + Local Sideloading (Recommended, No Xcode Required)
1. Go to **Actions → Build Unsigned IPA** in this GitHub repository, download the latest `ZeroSharpenCam-IPA` artifact, and unzip `ZeroSharpenCam.ipa`.
2. On your Mac or Windows PC, install a trusted local signing tool:
   - **[AltStore](https://altstore.io/) / [SideStore](https://sidestore.io/)**: Sign locally with your free personal Apple ID. Paired with SideStore or AltServer over Wi-Fi, the 7-day free certificate refreshes automatically in the background without reconnecting a cable.
   - **[Sideloadly](https://sideloadly.io/)**: Connect your iPhone to your computer, drag in `ZeroSharpenCam.ipa`, and sign locally with your free personal Apple ID.
3. On first install, open iPhone **Settings → General → VPN & Device Management** to trust your developer profile. On iOS 16+, enable **Settings → Privacy & Security → Developer Mode**.

#### Option 2: Direct Build via Xcode on Mac
1. Install Xcode and XcodeGen (`brew install xcodegen`) on your Mac.
2. Run `xcodegen generate` in the project root to generate `ZeroSharpenCam.xcodeproj`, then open it in Xcode.
3. Under **Signing & Capabilities**, check *Automatically manage signing*, sign in with your free personal Apple ID, set a unique `Bundle Identifier`, connect your iPhone, and press `Cmd + R` to build and run (also includes an automatic virtual sensor mode for testing in the Xcode iOS Simulator).

---

### Security & Privacy Statement

ZeroSharpenCam is engineered strictly around **Privacy by Design** and 100% local processing:

1. **100% Offline, Zero-Network Architecture**
   - This codebase contains **zero networking modules (no `URLSession`, no third-party analytics/tracking SDKs, no ad frameworks, and no remote servers)** and enforces strict transport restrictions (`NSAllowsArbitraryLoads = false`) in `Info.plist`. Your photos, videos, microphone audio, and GPS coordinates can physically never leave your device.
2. **Sandbox Isolation & Hardware-Backed Encryption**
   - External USB file sharing is disabled (`UIFileSharingEnabled = false`) to prevent unauthorized host computers or public charging kiosks from reading the app sandbox.
   - Custom extracted style LUTs are written with iOS hardware-backed data protection (`completeFileProtectionUntilFirstUserAuthentication`), and temporary `/tmp` video buffers are automatically purged on launch and completion.
3. **Strict Input Bounds & Memory Safety**
   - Imported `.cube` LUT files undergo strict file-size (`<= 12MB`), 3D dimension (`2...65`), and `[0.0, 1.0]` float clamping checks to prevent malformed files from triggering buffer overflows or memory exhaustion.
4. **User-Controlled GPS Location Privacy**
   - Location embedding can be toggled off anytime in Settings, and exporting edited copies from the built-in Darkroom Editor strips original GPS metadata by default to protect your location privacy when sharing online.
5. **Sideloading Credential Safety Reminder**
   - When sideloading `.ipa` builds for free, always use official Xcode or trusted local signing tools that authenticate directly with Apple's official servers. **Never enter your personal Apple ID or password into untrusted third-party web signing services.**

---

### Copyright & License

**Copyright © 2026 WillyChuang. All Rights Reserved.**

- All source code, UI/UX interaction designs, custom icon assets, and documentation in this repository are protected by copyright law.
- Without prior written permission from the author (**WillyChuang**), repackaging this project for commercial redistribution or publication on app marketplaces (such as the App Store), embedding tracking/advertising modules, or redistributing with copyright and security notices removed is strictly prohibited. Personal study, research, and non-commercial self-compiled device installation are permitted.

---
---

<a id="繁體中文說明"></a>

## ZeroSharpenCam (繁體中文)

**ZeroSharpenCam** 是一款專為 iPhone 打造的**物理級零銳化純 Bayer RAW 相機與暗房工具**（基於 SwiftUI、AVFoundation、Core Image 與 Metal 建構）。透過強制關閉 Apple ProRAW 多幀演算法、以 `0.0` 銳化與 `0.0` 亮度塗抹解碼感光元件原始數據，還原最自然有機的光學底片質感，並支援即時 3D LUT 預覽、4K 濾鏡錄影與內建非破壞性暗房編輯。

---

### 核心特色 (Key Features)

- **純物理 Bayer RAW 零銳化管線 (`JPG` / `DNG` / `RAW+JPG`)**
  - 強制關閉 Apple ProRAW (`isAppleProRAWEnabled = false`)，直接擷取 12MP 感光元件 Bayer CFA (`RGGB` / `BGGR`) 原始感光數據。
  - 透過 `CIRAWFilter` 物理級覆寫 `sharpnessAmount = 0.0` 與 `luminanceNoiseReductionAmount = 0.0`，以 **Display P3** 廣色域輸出，支援單存 `.DNG`、零銳化 `.JPG` 或雙格式合併資產。
- **無限循環漸層 LUT 轉盤 ＋ 照片自動提取自訂風格**
  - 內建精簡三字母底片與系統光學代號（`NEG` 經典負片、`GLD` 暖調金裝、`AIR` 清透日系、`MNO` 銀鹽黑白，以及 `CHR` / `FDE` / `INS` / `PRC` / `TRF` / `NOR` / `TNL`），讓頂部規格欄始終俐落對齊。
  - **無限循環漸層捲軸**：首尾無縫相接並帶左右漸層淡出視覺；左右滑動即時切換濾鏡，**選定後長按上下滑動**即可無段微調 `0%–100%` 濾鏡強度。
  - **自訂風格提取（上限 5 組，支援手動刪除與滿額自動依序覆蓋）**：點擊轉盤最左側 `+` 從相簿挑任一張參考照片，自動以 Oklab 感知色彩空間提取色偏與曲線生成 3D LUT，並自動排列於「原圖 (`OFF`)」左方；選取任一自訂風格可隨時點選「刪除」或改名，滿 5 組時繼續新增會提示並依上傳先後順序自動覆蓋最舊的一組。
- **固定不跳動毛玻璃觀景窗 & 專業光學手勢**
  - 底層 Metal 觀景窗鎖定全螢幕尺寸，開關任何選單皆零縮放跳動；支援一鍵隱藏介面 (`👁`) 淨空構圖，以及繁體中文／English 瞬間切換。
  - 自動偵測全機型實體鏡頭（單點循環切換焦段），支援 **光圈（預留可變光圈架構）、快門、ISO、白平衡、手動對焦** 長按上下滑動微調、單點回 `AUTO`。
- **即時 3D LUT 影片錄製 & 相片集暗房工作流**
  - 支援 `4K / 1080p`（`24 / 30 / 60 fps`、`HEVC` / `H.264`）即時套用濾鏡錄影。
  - 左下角開啟**相片集（Gallery）**：檢視已拍作品、授權後從系統相簿加入照片，點擊目標相片檢視 RAW 驗證規格並進入**內建非破壞性暗房編輯器**（曝光、高光陰影、色溫、底片顆粒、裁切旋轉、原圖對比）。
- **iPhone 秒開相機捷徑支援**
  - 內建 `zerosharpencam://photo` 與 `zerosharpencam://video` URL Scheme，完美搭配 iPhone **動作按鈕（Action Button）**、**iOS 18+ 鎖定畫面相機鍵替換** 與 **背面輕點（Back Tap）**。

---

### 免上架試用與安裝建議 (Free Trial & Installation Guide)

由於正式上架 Apple App Store（或開放外部 TestFlight）需要每年支付 Apple 官方 **Apple Developer Program 年費（99 USD / 年）**，在尚未正式上架前，你可以完全免費使用**個人 Apple ID** 透過以下任一安全方案安裝至自己的 iPhone 試用：

#### 方案一：GitHub Actions 自動打包 IPA ＋ 本機側載工具（推薦，免安裝 Xcode）
1. 在本倉庫的 GitHub 頁面進入 **Actions → Build Unsigned IPA**，下載最新編譯完成的 `ZeroSharpenCam-IPA` 壓縮檔並解壓出 `ZeroSharpenCam.ipa`。
2. 在你的電腦（Mac 或 Windows）下載開源／知名本機簽章工具：
   - **[AltStore](https://altstore.io/) / [SideStore](https://sidestore.io/)**：使用你自己的免費 Apple ID 本機簽章安裝；搭配 SideStore 或相同 Wi-Fi 下的 AltServer，可在背景自動完成免費帳號每 7 天的憑證續簽，無須重新接線。
   - **[Sideloadly](https://sideloadly.io/)**：將 iPhone 接上電腦，拖入 `ZeroSharpenCam.ipa`，輸入個人免費 Apple ID 完成本機簽章並安裝。
3. 首次安裝後，前往 iPhone **「設定 → 一般 → VPN 與裝置管理」** 信任你的開發者帳號；若為 iOS 16 以上機型，請於 **「設定 → 隱私權與安全性 → 開發者模式」** 將開關開啟即可正常使用。

#### 方案二：使用 Mac 本機 Xcode 真機直裝
1. 於 Mac 安裝 Xcode 與 XcodeGen（`brew install xcodegen`）。
2. 於專案目錄執行 `xcodegen generate` 產生 `ZeroSharpenCam.xcodeproj` 並以 Xcode 開啟。
3. 在 **Signing & Capabilities** 勾選 *Automatically manage signing*，登入你的免費個人 Apple ID 並修改一個專屬的 `Bundle Identifier`，接上 iPhone 按下 `Cmd + R` 即可直接編譯安裝（亦可在 Xcode iOS Simulator 直接體驗內建模擬感光元件模式）。

---

### 資安與隱私保護聲明 (Security & Privacy Statement)

ZeroSharpenCam 以最高標準的「本機隱私優先（Privacy by Design）」原則設計：

1. **100% 離線零連網架構（Zero Network Access）**
   - 本專案程式碼**不包含任何網路連線模組（無 `URLSession`、無第三方分析追蹤 SDK、無廣告模組、無遠端伺服器）**，並於 `Info.plist` 強制啟用嚴格傳輸限制（`NSAllowsArbitraryLoads = false`）。您的相片、影片、麥克風音訊與 GPS 座標在物理上絕不可能離開您的手機。
2. **沙盒隔離與硬體級檔案加密（Sandbox & Data Protection）**
   - 關閉外部 USB 檔案共享暴露（`UIFileSharingEnabled = false`），防止手機連接公共充電埠或陌生電腦時遭外部讀取沙盒目錄。
   - 使用者提取的自訂風格 LUT 寫入時皆啟用 iOS 系統級加密保護（`completeFileProtectionUntilFirstUserAuthentication`），且每次啟動自動清除 `/tmp` 暫存影音緩衝檔。
3. **外部檔案邊界安全驗證（Input Sanitization）**
   - 匯入外部 `.cube` 濾鏡時強制檢查檔案大小上限（`<= 12MB`）、3D 維度範圍（`2...65`）與色彩數值邊界（`0.0...1.0`），杜絕惡意構造檔案引發記憶體溢位（Buffer/Memory DoS）。
4. **GPS 位置隱私自主控制**
   - 預設可隨時於設定中關閉「寫入 GPS 座標」；且透過內建暗房編輯器「另存新檔」時預設自動剝除原始位置中繼資料，保護社群分享時的居住地隱私。
5. **側載簽章安全提醒**
   - 使用免費側載方案安裝 `.ipa` 時，請務必僅透過本機官方 Xcode 或官方開源簽章工具連線至 Apple 官方認證伺服器，**切勿將個人 Apple ID 與密碼輸入任何來路不明的線上網頁代簽平台**。

---

### 版權聲明 (Copyright & License)

**Copyright © 2026 WillyChuang. All Rights Reserved.**

- 本專案原始碼、介面互動設計、自訂圖示資產與文件受著作權法保護。
- 未經原作者（**WillyChuang**）書面授權，禁止將本專案打包重新上架至商業應用商店（App Store 等）販售、植入追蹤廣告或移除版權與資安聲明後重新散佈。個人學習研究與非商業自用編譯安裝不在此限。
