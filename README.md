# ZeroSharpenCam

[English](#english-documentation) | [繁體中文](#繁體中文說明)

---

<a id="english-documentation"></a>

## ZeroSharpenCam (English)

**ZeroSharpenCam** is a hardware-level, zero-sharpening pure **Bayer RAW** camera and pro darkroom tool crafted for iPhone (built with SwiftUI, AVFoundation, Core Image, Core Motion, and Metal). By explicitly bypassing Apple ProRAW's multi-frame computational pipeline and decoding raw sensor data with `0.0` sharpening and `0.0` luminance noise smearing, it restores an organic, optical film-like texture — complete with live 60fps 3D LUT previewing, 4K LUT video recording, hardware Camera Control sliding zoom, and a Lightroom-grade non-destructive darkroom editor.

### Key Features

- **Pure Hardware Bayer RAW Zero-Sharpening Pipeline (`JPG` / `DNG` / `RAW+JPG`)**
  - Explicitly disables Apple ProRAW (`isAppleProRAWEnabled = false`) to capture native 12MP Bayer CFA (`RGGB` / `BGGR`) raw sensor data.
  - Decodes via `CIRAWFilter` with physical-level overrides (`sharpnessAmount = 0.0`, `luminanceNoiseReductionAmount = 0.0`, `localToneMapAmount = 0.0`) in the **Display P3** wide color gamut.
  - **Pure `DNG` Ungraded Lock & `RAW+JPG` Dual-Asset Output**: Selecting `DNG` automatically locks an ungraded RAW preview (and restores your active LUT when switching back to `JPG` / `R+J`); `RAW+JPG` outputs two separate items (pure ungraded `.DNG` + LUT-graded `.JPG`) in both the App Gallery and iOS Photos.
- **Fujifilm (X-T6 / X100VI / X-E5 / X-M5) & Ricoh GR Film Simulations + Infinite Gradient LUT Dial**
  - Built-in calibrated official **Fujifilm 3D LUTs** (`ETN` X-Trans 5 ETERNA Cinema, `XME` X-M5 ETERNA Soft, `EBB` ETERNA Bleach Bypass, `WDR` Wide Dynamic Range) alongside mobile-tuned **Fujifilm** (`FCC` Classic Chrome, `FCN` Classic Neg, `AST` Astia, `VEL` Velvia, `ACR` Acros) and **Ricoh GR** (`RGP` Positive Film, `RGN` Negative Film, `RGB` Hi-Contrast B&W) presets.
  - **Infinite Wrap-Around Gradient Carousel**: Seamless circular loop with edge gradient fade-outs; swipe left/right to select a LUT, then **press-and-hold + drag vertically** to scrub `0%–100%` filter intensity.
  - **Custom Style Extraction (Up to 5 Styles, Delete or FIFO Overwrite)**: Tap `+` on the far left of the dial to extract a custom Oklab 3D LUT from any reference photo — placed directly left of Original (`OFF`), with manual deletion/renaming and automatic oldest-slot overwrite when full.
- **Ergonomic Thumb-Zone Viewfinder, Live Histogram, Horizon Level & Rangefinder Framelines**
  - **One-Handed Thumb-Zone Layout & Frosted Lens Transition**: Shifts the viewfinder frame upward and places the glass shortcut bar directly above the pro manual controls, with a frosted blur transition masking physical lens-switch delays (`13mm ↔ 24mm ↔ Telephoto`).
  - **Long-Press Focal Scrub & Dedicated EV Button**: Single-tap the focal button (`mm`) to cycle presets, or **press-and-hold + slide horizontally** to scrub across `13 / 24 / 26 / 28 / 35 / 50mm / Telephoto`; dedicated **EV button** supports single-tap reset (`0.0`) + press-and-hold drag adjustment.
  - **Live Luminance Histogram, Electronic Spirit Level, Rangefinder Crop Framelines & Landscape UI Rotation**: Real-time GPU 32-bin histogram with highlight-clipping alert, CoreMotion electronic horizon level, toggleable Leica/GR-style in-frame focal crop framelines, and smooth icon/HUD rotation when shooting horizontally.
- **Zero-Duplicate-Storage Persistent Gallery & Lightroom-Grade Pro Darkroom**
  - **Zero-Duplicate-Storage PhotoKit Persistence**: Stores lightweight `PHAsset.localIdentifier` references locally so your ZeroSharpenCam photo history persists across app restarts while streaming thumbnails and full-res RAW/JPEGs directly from iOS Photos — **0 MB of duplicated photo files**.
  - **Filters, Multi-Select & Swipe A/B Comparison**: Quick filter pills (`All / RAW / JPG / Imported`), batch multi-select Share & Delete, and full-screen **1x–6x pinch-to-zoom** with **left/right swipe paging** to compare adjacent shots.
  - **Lightroom-Grade Darkroom Editor**: Interactive **`RGB / R / G / B` Monotone Cubic Tone Curves** (with Film S / Matte / Soft Highlight presets), **8-Color HSL Mixer** (`Red / Orange / Yellow / Green / Aqua / Blue / Purple / Magenta`), resolution-normalized **Film Grain Presets** (`Fine 100 / Classic 400 / Rough 1600`), and borderless **3D Vertical / Horizontal Keystone & Straighten** geometry correction.
- **Physical Camera Control Sliding Zoom & Quick-Launch Shortcuts**
  - Natively integrates **iOS 18+ hardware Camera Control capacitive sliders** (`AVCaptureSlider`) to slide 35mm focal length (`mm`) and `EV` with your finger on iPhone 16 / 17 / 18+, plus `AVCaptureEventInteraction` physical shutter presses and `zerosharpencam://photo` / `zerosharpencam://video` URL schemes for the **Action Button**, **Lock Screen Camera Button**, and **Back Tap**.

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

**ZeroSharpenCam** 是一款專為 iPhone 打造的**物理級零銳化純 Bayer RAW 相機與專業暗房工具**（基於 SwiftUI、AVFoundation、Core Image、Core Motion 與 Metal 建構）。透過強制關閉 Apple ProRAW 多幀演算法、以 `0.0` 銳化與 `0.0` 亮度塗抹解碼感光元件原始數據，還原最自然有機的光學底片質感，並支援即時 60fps 3D LUT 預覽、4K 濾鏡錄影、實體相機控制鍵滑動變焦與 Lightroom 級非破壞性暗房編輯。

---

### 核心特色 (Key Features)

- **純物理 Bayer RAW 零銳化管線 (`JPG` / `DNG` / `RAW+JPG`)**
  - 強制關閉 Apple ProRAW (`isAppleProRAWEnabled = false`)，直接擷取 12MP 感光元件 Bayer CFA (`RGGB` / `BGGR`) 原始感光數據。
  - 透過 `CIRAWFilter` 物理級覆寫 `sharpnessAmount = 0.0`、`luminanceNoiseReductionAmount = 0.0` 與 `localToneMapAmount = 0.0`（零局部色調映射），以 **Display P3** 廣色域直出。
  - **純 `DNG` 原圖無濾鏡鎖定 & `RAW+JPG` 雙檔案獨立呈現**：切換至 `DNG` 自動鎖定無濾鏡原圖預覽（切回 `JPG` / `R+J` 自動恢復原本濾鏡）；`RAW+JPG` 會在 App 相片集與系統相簿同步產出兩張獨立照片（1 張純 `.DNG` 原圖 ＋ 1 張套用濾鏡之零銳化 `.JPG`）。
- **內建富士（X-T6 / X100VI / X-E5 / X-M5）與理光（Ricoh GR）底片模擬 ＋ 無限循環 LUT 轉盤**
  - 內建由官方 **Fujifilm 3D LUT** 經 F-Log/F-Gamut 校準轉換之 `ETN`（X-Trans 5 ETERNA 電影）、`XME`（X-M5 ETERNA 柔和）、`EBB`（ETERNA 跳漂）、`WDR`（寬動態自然），以及專為手機街拍調校的**富士系列**（`FCC` Classic Chrome、`FCN` Classic Neg、`AST` Astia、`VEL` Velvia、`ACR` Acros）與**理光 GR 系列**（`RGP` 正片、`RGN` 負片、`RGB` 高反差黑白）。
  - **無限循環漸層捲軸**：首尾無縫相接並帶左右漸層淡出視覺；左右滑動即時切換濾鏡，**選定後長按上下滑動**即可無段微調 `0%–100%` 濾鏡強度。
  - **自訂風格提取（上限 5 組，支援手動刪除與滿額自動依序覆蓋）**：點擊轉盤最左側 `+` 從相簿挑任一張參考照片，自動以 Oklab 感知色彩空間提取色偏與曲線生成 3D LUT，並自動排列於「原圖 (`OFF`)」左方。
- **單手人體工學觀景窗、磨砂鏡頭切換過場、直方圖、水平儀與旁軸框線**
  - **畫面上移與拇指區快捷列 ＋ 鏡頭切換磨砂過場**：將取景畫面上移並把毛玻璃快捷列下移至大拇指操作帶；`13mm ↔ 24mm ↔ 望遠` 實體鏡頭切換期間自動觸發柔順磨砂模糊過場，消除硬體切換斷裂感。
  - **焦段長按滑軌展開 & 獨立 EV 補償按鈕**：「單點焦段鈕」快速循環切換，「長按焦段鈕並左右滑動」直接展開 `13 / 24 / 26 / 28 / 35 / 50mm / 望遠` 全焦段無縫滑選；新增獨立 **EV 按鈕**（單點歸零 `0.0`、長按拖曳微調曝光）。
  - **即時亮度直方圖、電子水平儀、旁軸同畫面裁切框線與橫拍 UI 旋轉**：提供即時 GPU 亮度直方圖（含高光過曝警示）、電子水平儀、可於設定開關的 Leica/GR 風格「同畫面焦段裁切框線」，橫向構圖時介面按鈕與圖示自動平滑旋轉。
- **零重複空間持久化相片集 & Lightroom 級專業暗房**
  - **零重複儲存空間佔用（Zero-Copy PhotoKit 索引）**：本機僅記錄輕量 `PHAsset.localIdentifier` 與光學標籤索引，重開 App 自動從系統相簿串流還原拍攝清單，**絕不在沙盒重複複製照片檔、0 MB 額外空間浪費**。
  - **快速分類篩選、批次多選與左右滑動比對**：支援 `全部 / RAW / JPG / 匯入照片` 一鍵篩選、多選批次分享與刪除；全螢幕 **1x–6x 雙指／雙擊放大檢視** 支援**左右滑動翻頁**快速比對上下張細節。
  - **Lightroom 級暗房編輯器**：整合觸控式 **`RGB / R / G / B` 單調三次樣條色彩曲線**（內建底片 S / 空氣消光 / 清透柔高光預設）、**8 色相 HSL 混色器**（紅 / 橙 / 黃 / 綠 / 青 / 藍 / 紫 / 洋紅）、解析度自適應**底片銀鹽顆粒預設集**（細緻 100 / 經典 400 / 粗獷 1600）與自動無黑邊**立體垂直／水平梯形透視校正**。
- **實體「相機控制鍵」滑動變焦 & 秒開捷徑支援**
  - 原生整合 **iOS 18+ 硬體「相機控制鍵 (Camera Control)」電容滑軌**（`AVCaptureSlider`），在 iPhone 16 / 17 / 18+ 側邊鍵滑動手指即可無段調整等效焦距 (`mm`) 與 `EV` 曝光補償，並支援實體快門／音量鍵拍攝與 `zerosharpencam://photo`、`zerosharpencam://video` 動作按鈕／鎖定畫面秒開捷徑。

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
