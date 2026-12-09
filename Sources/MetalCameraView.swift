import SwiftUI
import MetalKit
import CoreImage

final class MetalCameraRenderer: NSObject, MTKViewDelegate, @unchecked Sendable {
    private let device: MTLDevice?
    private let commandQueue: MTLCommandQueue?
    private let ciContext: CIContext?
    private let colorSpace = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()

    private nonisolated let frameLock = NSLock()
    nonisolated(unsafe) private var latestImage: CIImage?
    nonisolated(unsafe) private var targetPortraitRatio: CGFloat = 3.0 / 4.0
    nonisolated(unsafe) private var currentZoomFactor: CGFloat = 1.0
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

    nonisolated func setZoomFactor(_ zoom: CGFloat) {
        frameLock.lock()
        currentZoomFactor = max(1.0, zoom)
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

    nonisolated func updateFrame(_ image: CIImage) {
        frameLock.lock()
        latestImage = image
        frameLock.unlock()

        Task { @MainActor [weak self] in
            self?.mtkView?.setNeedsDisplay()
        }
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        frameLock.lock()
        let rawImage = latestImage
        let ratio = targetPortraitRatio
        let zoom = currentZoomFactor
        let mode = displayMode
        frameLock.unlock()

        guard let rawImage,
              let commandQueue,
              let ciContext,
              let drawable = view.currentDrawable,
              let commandBuffer = commandQueue.makeCommandBuffer() else { return }

        let drawableSize = view.drawableSize
        guard drawableSize.width > 1, drawableSize.height > 1 else { return }

        let zoomedImage = Self.centerZoomCrop(image: rawImage, zoomFactor: zoom)
        let blackBG = CIImage(color: CIColor.black).cropped(to: CGRect(origin: .zero, size: drawableSize))
        let composited: CIImage

        switch mode {
        case .cropFit:
            let cropped = Self.centerCrop(image: zoomedImage, portraitWidthToHeight: ratio)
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

    nonisolated static func centerZoomCrop(image: CIImage, zoomFactor: CGFloat) -> CIImage {
        let z = max(1.0, zoomFactor)
        guard z > 1.005 else { return image }
        let ext = image.extent
        guard ext.width > 2, ext.height > 2 else { return image }
        let newW = max(2.0, ext.width / z)
        let newH = max(2.0, ext.height / z)
        let cropRect = CGRect(
            x: ext.origin.x + (ext.width - newW) / 2.0,
            y: ext.origin.y + (ext.height - newH) / 2.0,
            width: newW,
            height: newH
        ).integral
        let cropped = image.cropped(to: cropRect)
        return cropped.transformed(by: CGAffineTransform(
            translationX: -cropped.extent.origin.x,
            y: -cropped.extent.origin.y
        ))
    }

    nonisolated static func centerCrop(image: CIImage, portraitWidthToHeight: CGFloat) -> CIImage {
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
        return image.cropped(to: cropRect.integral)
    }
}

struct MetalCameraView: UIViewRepresentable {
    let renderer: MetalCameraRenderer

    func makeUIView(context: Context) -> MTKView {
        let view = MTKView(frame: .zero, device: MTLCreateSystemDefaultDevice())
        view.delegate = renderer
        view.framebufferOnly = false
        view.isPaused = true
        view.enableSetNeedsDisplay = true
        view.contentMode = .scaleAspectFit
        view.backgroundColor = .black
        renderer.mtkView = view
        renderer.previewLayer = view.layer
        renderer.onPreviewLayerReady?()
        return view
    }

    func updateUIView(_ uiView: MTKView, context: Context) {}
}
