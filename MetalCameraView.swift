import SwiftUI
import MetalKit
import CoreImage

final class MetalCameraRenderer: NSObject, MTKViewDelegate {
    private let device: MTLDevice?
    private let commandQueue: MTLCommandQueue?
    private let ciContext: CIContext?
    private let colorSpace = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()

    private let frameLock = NSLock()
    private var latestImage: CIImage?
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

    func updateFrame(_ image: CIImage) {
        frameLock.lock()
        latestImage = image
        frameLock.unlock()

        DispatchQueue.main.async { [weak self] in
            self?.mtkView?.setNeedsDisplay()
        }
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        frameLock.lock()
        let image = latestImage
        frameLock.unlock()

        guard let image,
              let commandQueue,
              let ciContext,
              let drawable = view.currentDrawable,
              let commandBuffer = commandQueue.makeCommandBuffer() else { return }

        let drawableSize = view.drawableSize
        let imageExtent = image.extent

        // Aspect-Fill 置中裁切計算，確保畫面滿版不變形
        let scale = max(drawableSize.width / imageExtent.width, drawableSize.height / imageExtent.height)
        let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let tx = (drawableSize.width - scaled.extent.width) / 2.0 - scaled.extent.origin.x
        let ty = (drawableSize.height - scaled.extent.height) / 2.0 - scaled.extent.origin.y
        let finalImage = scaled.transformed(by: CGAffineTransform(translationX: tx, y: ty))

        ciContext.render(
            finalImage,
            to: drawable.texture,
            commandBuffer: commandBuffer,
            bounds: CGRect(origin: .zero, size: drawableSize),
            colorSpace: colorSpace
        )

        commandBuffer.present(drawable)
        commandBuffer.commit()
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
        view.contentMode = .scaleAspectFill
        view.backgroundColor = .black
        renderer.mtkView = view
        return view
    }

    func updateUIView(_ uiView: MTKView, context: Context) {}
}
