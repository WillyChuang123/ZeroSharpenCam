# ZeroSharpenCam

**ZeroSharpenCam** is a lightweight iOS camera implementation built with SwiftUI, AVFoundation, Core Image, and Metal. It bypasses iOS's aggressive computational over-sharpening and waxy noise reduction by capturing **pure Bayer RAW** sensor data, decoding it with zero sharpening, optionally grading it with custom `.cube` 3D LUTs, and saving Display P3 JPEGs directly to your Photo Library.

---

## Key Features

- **Zero-Sharpening Pure Bayer RAW Pipeline**
  - Explicitly disables Apple ProRAW (`isAppleProRAWEnabled = false`) to capture unprocessed Bayer RAW data straight from the sensor.
  - Decodes RAW buffers via `CIRAWFilter` with physical-level overrides:
    - `sharpnessAmount = 0.0` — eliminates digital haloing and artificial edge sharpening.
    - `luminanceNoiseReductionAmount = 0.0` — preserves natural, film-like organic grain instead of smearing fine details.
    - `colorNoiseReductionAmount = 0.15` — applies subtle chroma noise cleanup.
  - Encodes output in the **Display P3** color space at `0.96` JPEG quality.
- **60fps Metal Viewfinder with Live 3D LUT Preview**
  - Streams camera frames via `AVCaptureVideoDataOutput` and renders them directly onto an `MTKView` using a Metal-backed `CIContext` in Display P3.
  - Uses event-driven drawing (`isPaused = true`, `enableSetNeedsDisplay = true`) with center-cropped aspect-fill scaling to keep GPU overhead low.
- **Drop-In `.cube` 3D LUT Support**
  - Automatically scans the app bundle on launch for `.cube` files (`LUT_3D_SIZE` format) and builds `CIColorCubeWithColorSpace` filters in memory.
  - Snapshot LUT binding (`pendingCaptureLUTs` keyed by capture `uniqueID`) ensures switching LUTs right after pressing the shutter never alters an in-flight photo.
- **Tactile Camera Controls**
  - **Lens Switching (`0.5x` / `1x`)**: Automatically detects rear Ultra-Wide availability and verifies pure Bayer RAW compatibility per lens.
  - **Tap to Focus & Expose**: Translates portrait touch coordinates into rear sensor space (`focusPointOfInterest` & `exposurePointOfInterest`) with an animated focus reticle.
  - **Swipe EV Compensation**: Drag vertically anywhere on the viewfinder to adjust exposure bias between `-2.0` and `+2.0` EV; tap the top yellow `EV` pill to reset to `0.0`.
  - **Haptic Shutter**: Medium impact haptic feedback on shutter press.

---

## Architecture & Project Structure

```text
ZeroSharpenCam/
├── ContentView.swift       # SwiftUI camera UI, tap-to-focus, drag-to-EV gestures, lens & LUT pickers
├── CameraEngine.swift      # AVCaptureSession management, pure Bayer RAW capture & CIRAWFilter pipeline
├── MetalCameraView.swift   # MTKView wrapper & Metal-backed Core Image real-time viewfinder renderer
└── LUTManager.swift        # Bundle .cube file scanner, 3D LUT parser, and CIFilter factory
```

### Capture & Render Flow

1. **Live Preview**: `AVCaptureVideoDataOutput` → `CIImage` → active `CIColorCubeWithColorSpace` filter (if selected) → `MetalCameraRenderer` (`MTKView` in Display P3).
2. **Photo Capture**: `AVCapturePhotoOutput` (non-ProRAW Bayer pixel format) → `CIRAWFilter` (`sharpness = 0`, `luminanceNR = 0`, `colorNR = 0.15`) → selected 3D LUT `CIFilter` → Display P3 JPEG (`0.96`) → `PHPhotoLibrary`.

---

## Getting Started

### Requirements

- **Xcode**: 15.0 or later
- **iOS**: 15.0+ (uses `videoRotationAngle` on iOS 17+ with automatic fallback to `videoOrientation` on earlier iOS versions)
- **Hardware**: A physical iPhone supporting rear **Bayer RAW** capture (camera capture and RAW formats are not available in the iOS Simulator; standard 12MP Bayer RAW is supported on iPhone 6s and newer Pro/non-Pro models depending on lens hardware)

### Setup in Xcode

1. Create a new **iOS App** project in Xcode (Interface: **SwiftUI**, Language: **Swift**).
2. Add the four source files to your app target:
   - `ContentView.swift`
   - `CameraEngine.swift`
   - `MetalCameraView.swift`
   - `LUTManager.swift`
3. Ensure your `@main` `App` struct renders `ContentView()`:
   ```swift
   import SwiftUI

   @main
   struct ZeroSharpenCamApp: App {
       var body: some Scene {
           WindowGroup {
               ContentView()
           }
       }
   }
   ```
4. Add the required privacy permissions to your target's **Info.plist**:

   | Key | Type | Description |
   | :--- | :--- | :--- |
   | `NSCameraUsageDescription` | `String` | Required to access the rear cameras for live preview and RAW photo capture. |
   | `NSPhotoLibraryAddUsageDescription` | `String` | Required to save processed zero-sharpening photos to the Photo Library. |

5. Build and run on a physical iPhone.

---

## Adding Custom `.cube` LUTs

1. Drag and drop any standard 3D `.cube` LUT files into your Xcode project.
2. Make sure **Target Membership** is checked (so they are included in **Copy Bundle Resources**).
3. Launch the app — `LUTManager` automatically parses `LUT_3D_SIZE` and RGB triplets, sorts your LUTs alphabetically by filename, and displays them as selectable chips above the shutter button alongside **原圖** (Original).

> **Note:** Standard 3D `.cube` files (e.g., `LUT_3D_SIZE 33` or `64` with normalized RGB float triplets) are supported. 1D LUTs are ignored.

---

## Raw Processing Parameters

If you want to fine-tune the film grain or noise profile, adjust the `CIRAWFilter` properties in `CameraEngine.swift`:

```swift
// CameraEngine.swift — photoOutput(_:didFinishProcessingPhoto:error:)
rawFilter.sharpnessAmount = 0.0                // 0.0 disables system sharpening
rawFilter.luminanceNoiseReductionAmount = 0.0  // 0.0 keeps natural luminance grain
rawFilter.colorNoiseReductionAmount = 0.15     // Light chroma noise reduction
```
