import Foundation
import AVFoundation
import CoreImage
import CoreLocation

/// Metal 硬體加速即時 LUT 影片寫入器（僅於 videoQueue 單一序列佇列上呼叫，確保執行緒安全）
final class LUTVideoWriter {
    let outputURL: URL
    private let writer: AVAssetWriter
    private let videoInput: AVAssetWriterInput
    private let pixelBufferAdaptor: AVAssetWriterInputPixelBufferAdaptor
    private let audioInput: AVAssetWriterInput?
    private let renderContext: CIContext
    private let colorSpace = CGColorSpace(name: CGColorSpace.displayP3) ?? CGColorSpaceCreateDeviceRGB()

    private let width: Int
    private let height: Int
    private var hasStartedSession = false
    private var isFinishing = false

    init?(
        width: Int,
        height: Int,
        codec: VideoCodecOption,
        fps: Int,
        includeAudio: Bool,
        location: CLLocation?,
        ciContext: CIContext
    ) {
        self.width = width
        self.height = height
        self.renderContext = ciContext

        let tempDir = FileManager.default.temporaryDirectory
        let filename = "ZSC_VID_\(Int(Date().timeIntervalSince1970 * 1000)).mov"
        let url = tempDir.appendingPathComponent(filename)
        try? FileManager.default.removeItem(at: url)
        self.outputURL = url

        guard let assetWriter = try? AVAssetWriter(outputURL: url, fileType: .mov) else {
            return nil
        }
        self.writer = assetWriter

        // 寫入 GPS ISO-6709 影片位置中繼資料
        if let loc = location {
            let item = AVMutableMetadataItem()
            item.keySpace = .quickTimeMetadata
            item.key = AVMetadataKey.quickTimeMetadataKeyLocationISO6709 as NSString
            item.identifier = .quickTimeMetadataLocationISO6709
            let lat = loc.coordinate.latitude
            let lon = loc.coordinate.longitude
            item.value = String(format: "%+08.4f%+09.4f/", lat, lon) as NSString
            assetWriter.metadata = [item]
        }

        let avCodec: AVVideoCodecType = (codec == .hevc) ? .hevc : .h264
        let is4K = max(width, height) >= 3000
        let targetBitrate = is4K ? 36_000_000 : 16_000_000

        let videoSettings: [String: Any] = [
            AVVideoCodecKey: avCodec,
            AVVideoWidthKey: width,
            AVVideoHeightKey: height,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: targetBitrate,
                AVVideoExpectedSourceFrameRateKey: fps
            ]
        ]

        let vInput = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
        vInput.expectsMediaDataInRealTime = true
        guard assetWriter.canAdd(vInput) else { return nil }
        assetWriter.add(vInput)
        self.videoInput = vInput

        let sourceAttrs: [String: Any] = [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: width,
            kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferMetalCompatibilityKey as String: true
        ]
        self.pixelBufferAdaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: vInput,
            sourcePixelBufferAttributes: sourceAttrs
        )

        if includeAudio {
            let audioSettings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 44_100,
                AVNumberOfChannelsKey: 1,
                AVEncoderBitRateKey: 128_000
            ]
            let aInput = AVAssetWriterInput(mediaType: .audio, outputSettings: audioSettings)
            aInput.expectsMediaDataInRealTime = true
            if assetWriter.canAdd(aInput) {
                assetWriter.add(aInput)
                self.audioInput = aInput
            } else {
                self.audioInput = nil
            }
        } else {
            self.audioInput = nil
        }

        guard assetWriter.startWriting() else { return nil }
    }

    func appendVideoImage(_ image: CIImage, presentationTime: CMTime) {
        guard !isFinishing, writer.status == .writing else { return }

        if !hasStartedSession {
            writer.startSession(atSourceTime: presentationTime)
            hasStartedSession = true
        }

        guard videoInput.isReadyForMoreMediaData,
              let pool = pixelBufferAdaptor.pixelBufferPool else { return }

        var outputPixelBuffer: CVPixelBuffer?
        let status = CVPixelBufferPoolCreatePixelBuffer(nil, pool, &outputPixelBuffer)
        guard status == kCVReturnSuccess, let dstBuffer = outputPixelBuffer else { return }

        // 若來源畫面起點偏移，對齊至 (0, 0) 再渲染進緩衝區
        let ext = image.extent
        let aligned: CIImage
        if ext.origin.x != 0 || ext.origin.y != 0 {
            aligned = image.transformed(by: CGAffineTransform(translationX: -ext.origin.x, y: -ext.origin.y))
        } else {
            aligned = image
        }

        let targetBounds = CGRect(x: 0, y: 0, width: width, height: height)
        renderContext.render(aligned, to: dstBuffer, bounds: targetBounds, colorSpace: colorSpace)
        pixelBufferAdaptor.append(dstBuffer, withPresentationTime: presentationTime)
    }

    func appendAudioSampleBuffer(_ sampleBuffer: CMSampleBuffer) {
        guard !isFinishing,
              hasStartedSession,
              writer.status == .writing,
              let audioInput,
              audioInput.isReadyForMoreMediaData else { return }
        audioInput.append(sampleBuffer)
    }

    func finish(completion: @escaping @Sendable (URL?) -> Void) {
        guard !isFinishing else { return }
        isFinishing = true

        guard hasStartedSession, writer.status == .writing else {
            writer.cancelWriting()
            try? FileManager.default.removeItem(at: outputURL)
            completion(nil)
            return
        }

        videoInput.markAsFinished()
        audioInput?.markAsFinished()
        let finalURL = outputURL
        let writerRef = writer
        writerRef.finishWriting {
            if writerRef.status == .completed {
                completion(finalURL)
            } else {
                try? FileManager.default.removeItem(at: finalURL)
                completion(nil)
            }
        }
    }
}
