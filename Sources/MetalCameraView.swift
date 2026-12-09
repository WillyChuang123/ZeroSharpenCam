import SwiftUI
import MetalKit
import CoreImage
import UIKit

final class MetalCameraRenderer: NSObject, MTKViewDelegate, @unchecked Sendable {
    private let device: MTLDevice?
    private let commandQueue: MTLCommandQueue?
    private let ciContext: CIContext?
    private let colorSpace = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()

    private nonisolated let frameLock = NSLock()
    nonisolated(unsafe) private var latestImage: CIImage?
    nonisolated(unsafe) private var latestFrameBaseMM: CGFloat = 24.0
    nonisolated(unsafe) private var targetEquivalentMM: CGFloat = 24.0
    nonisolated(unsafe) private var targetPortraitRatio: CGFloat = 3.0 / 4.0
    nonisolated(unsafe) private var displayMode: ViewfinderDisplayMode = .cropFit
    nonisolated(unsafe) weak var previewLayer: CALayer?
    nonisolated(unsafe) var onPreviewLayerReady: (@Sendable () -> Void)?
    weak var mtkView: MTKView?

    override init() {
        let dev = MTLCreateSystemDefaultDevice()
        self.device = dev
        self.commandQueue = dev?.makeCommandQueue()
        if let dev {
            self.ciContext = CIContext(mtlDevice: dev, options: [
                .workingColorSpace: CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB(),
                .cacheIntermediates: false
            ])
        } else {
            self.ciContext = nil
        }
        super.init()
    }

    nonisolated func setTargetPortraitRatio(_ ratio: CGFloat) {
        frameLock.lock()
        targetPortraitRatio = ratio
        frameLock.unlock()
        Task { @MainActor [weak self] in
            self?.mtkView?.setNeedsDisplay()
        }
    }

    nonisolated func setTargetEquivalentMM(_ mm: CGFloat) {
        frameLock.lock()
        targetEquivalentMM = max(10.0, mm)
        frameLock.unlock()
        Task { @MainActor [weak self] in
            self?.mtkView?.setNeedsDisplay()
        }
    }

    nonisolated func setDisplayMode(_ mode: ViewfinderDisplayMode) {
        frameLock.lock()
        displayMode = mode
        frameLock.unlock()
        Task { @MainActor [weak self] in
            self?.mtkView?.setNeedsDisplay()
        }
    }

    nonisolated func updateFrame(_ image: CIImage, frameBaseMM: CGFloat = 24.0) {
        frameLock.lock()
        latestImage = image
        latestFrameBaseMM = max(10.0, frameBaseMM)
        frameLock.unlock()

        Task { @MainActor [weak self] in
            self?.mtkView?.setNeedsDisplay()
        }
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        frameLock.lock()
        let rawImage = latestImage
        let frameBaseMM = latestFrameBaseMM
        let targetMM = targetEquivalentMM
        let ratio = targetPortraitRatio
        let mode = displayMode
        frameLock.unlock()

        guard let rawImage,
              let commandQueue,
              let ciContext,
              let drawable = view.currentDrawable,
              let commandBuffer = commandQueue.makeCommandBuffer() else { return }

        let drawableSize = view.drawableSize
        guard drawableSize.width > 1, drawableSize.height > 1 else { return }

        // 依據「產生該幀之實體鏡頭實際基礎等效焦距 frameBaseMM」動態計算裁切倍率，徹底消除跨鏡頭切換時的忽大忽小割裂跳動！
        let effectiveZoom = max(1.0, targetMM / max(10.0, frameBaseMM))
        let zoomedImage = Self.centerZoomCrop(image: rawImage, zoomFactor: effectiveZoom, snapToIntegral: false)
        let blackBG = CIImage(color: CIColor.black).cropped(to: CGRect(origin: .zero, size: drawableSize))
        let composited: CIImage

        switch mode {
        case .cropFit:
            let cropped = Self.centerCrop(image: zoomedImage, portraitWidthToHeight: ratio, snapToIntegral: false)
            let ext = cropped.extent
            let scale = min(drawableSize.width / ext.width, drawableSize.height / ext.height)
            let scaled = cropped.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            let tx = (drawableSize.width - scaled.extent.width) / 2.0 - scaled.extent.origin.x
            let ty = (drawableSize.height - scaled.extent.height) / 2.0 - scaled.extent.origin.y
            composited = scaled.transformed(by: CGAffineTransform(translationX: tx, y: ty)).composited(over: blackBG)

        case .fullScreenFill:
            let ext = zoomedImage.extent
            let scale = max(drawableSize.width / ext.width, drawableSize.height / ext.height)
            let scaled = zoomedImage.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            let tx = (drawableSize.width - scaled.extent.width) / 2.0 - scaled.extent.origin.x
            let ty = (drawableSize.height - scaled.extent.height) / 2.0 - scaled.extent.origin.y
            composited = scaled.transformed(by: CGAffineTransform(translationX: tx, y: ty)).composited(over: blackBG)
        }

        ciContext.render(
            composited,
            to: drawable.texture,
            commandBuffer: commandBuffer,
            bounds: CGRect(origin: .zero, size: drawableSize),
            colorSpace: colorSpace
        )

        commandBuffer.present(drawable)
        commandBuffer.commit()
    }

    nonisolated static func centerZoomCrop(image: CIImage, zoomFactor: CGFloat, snapToIntegral: Bool = true) -> CIImage {
        let z = max(1.0, zoomFactor)
        guard z > 1.002 else { return image }
        let ext = image.extent
        guard ext.width > 2, ext.height > 2 else { return image }
        let newW = max(2.0, ext.width / z)
        let newH = max(2.0, ext.height / z)
        var cropRect = CGRect(
            x: ext.origin.x + (ext.width - newW) / 2.0,
            y: ext.origin.y + (ext.height - newH) / 2.0,
            width: newW,
            height: newH
        )
        if snapToIntegral {
            cropRect = cropRect.integral
        }
        let cropped = image.cropped(to: cropRect)
        return cropped.transformed(by: CGAffineTransform(
            translationX: -cropped.extent.origin.x,
            y: -cropped.extent.origin.y
        ))
    }

    nonisolated static func centerCrop(image: CIImage, portraitWidthToHeight: CGFloat, snapToIntegral: Bool = true) -> CIImage {
        let ext = image.extent
        guard ext.width > 0, ext.height > 0 else { return image }

        let isPortrait = ext.height >= ext.width
        let desiredAspect = isPortrait ? portraitWidthToHeight : (1.0 / portraitWidthToHeight)
        let currentAspect = ext.width / ext.height

        var cropRect = ext
        if abs(currentAspect - desiredAspect) > 0.005 {
            if currentAspect > desiredAspect {
                let newWidth = ext.height * desiredAspect
                cropRect.origin.x = ext.origin.x + (ext.width - newWidth) / 2.0
                cropRect.size.width = newWidth
            } else {
                let newHeight = ext.width / desiredAspect
                cropRect.origin.y = ext.origin.y + (ext.height - newHeight) / 2.0
                cropRect.size.height = newHeight
            }
        }
        return image.cropped(to: snapToIntegral ? cropRect.integral : cropRect)
    }
}

struct MetalCameraView: UIViewRepresentable {
    let renderer: MetalCameraRenderer
    var onPinchBegan: (() -> Void)? = nil
    var onPinchScaleChanged: ((CGFloat) -> Void)? = nil
    var onPinchEnded: (() -> Void)? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator(
            onPinchBegan: onPinchBegan,
            onPinchScaleChanged: onPinchScaleChanged,
            onPinchEnded: onPinchEnded
        )
    }

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: MTLCreateSystemDefaultDevice())
        view.delegate = renderer
        view.framebufferOnly = false
        view.isPaused = true
        view.enableSetNeedsDisplay = true
        view.contentMode = .scaleAspectFit
        view.backgroundColor = .black
        view.isMultipleTouchEnabled = true

        // 原生 UIKit UIPinchGestureRecognizer 直接綁定於 MTKView，避免與 SwiftUI 單指拖曳／點擊手勢競爭造成閃爍跳動
        let pinch = UIPinchGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePinch(_:)))
        pinch.cancelsTouchesInView = false
        view.addGestureRecognizer(pinch)

        renderer.mtkView = view
        renderer.previewLayer = view.layer
        renderer.onPreviewLayerReady?()
        return view
    }

    func updateUIView(_ uiView: MTKView, context: Context) {
        context.coordinator.onPinchBegan = onPinchBegan
        context.coordinator.onPinchScaleChanged = onPinchScaleChanged
        context.coordinator.onPinchEnded = onPinchEnded
    }

    @MainActor
    final class Coordinator: NSObject {
        var onPinchBegan: (() -> Void)?
        var onPinchScaleChanged: ((CGFloat) -> Void)?
        var onPinchEnded: (() -> Void)?

        init(
            onPinchBegan: (() -> Void)?,
            onPinchScaleChanged: ((CGFloat) -> Void)?,
            onPinchEnded: (() -> Void)?
        ) {
            self.onPinchBegan = onPinchBegan
            self.onPinchScaleChanged = onPinchScaleChanged
            self.onPinchEnded = onPinchEnded
        }

        @objc func handlePinch(_ recognizer: UIPinchGestureRecognizer) {
            switch recognizer.state {
            case .began:
                onPinchBegan?()
            case .changed:
                onPinchScaleChanged?(recognizer.scale)
            case .ended, .cancelled, .failed:
                onPinchEnded?()
            default:
                break
            }
        }
    }
}
