@preconcurrency import AVFoundation
import CoreImage
import ImageIO
import Vision

/// Turns a photo into a short film, so it can be cut, moved and exported like any other clip.
public enum Still {
    public static let length = 4.0
    /// Nothing moves, so ten frames a second are plenty.
    static let rate = 10

    /// Upright, and no larger than a frame needs.
    public static func picture(_ url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 1920, kCGImageSourceShouldCacheImmediately: true,
        ] as CFDictionary)
    }

    /// Writes the film and says how large it is.
    public static func film(_ picture: CGImage, to url: URL, length: Double = length, depth: PhotoDepth? = nil) async throws -> SourceInfo {
        // Very wide or tall pictures still need a size the encoder takes.
        func even(_ value: Int) -> Int { max(128, value / 2 * 2) }
        let width = even(picture.width), height = even(picture.height)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height,
            AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
            kCVPixelBufferIOSurfacePropertiesKey as String: [String: String](),
        ])
        writer.add(input)
        if let depth {
            // It travels in the film, as a comment: the one kind of note an mp4 keeps.
            let note = AVMutableMetadataItem()
            (note.identifier, note.value) = (.iTunesMetadataUserComment, depth.packed.base64EncodedString() as NSString)
            writer.metadata = [note]
        }
        guard writer.startWriting() else { throw MediaError.unreadable }
        writer.startSession(atSourceTime: .zero)
        var made: CVPixelBuffer?
        if let pool = adaptor.pixelBufferPool { CVPixelBufferPoolCreatePixelBuffer(nil, pool, &made) }
        guard let buffer = made else { writer.cancelWriting(); throw MediaError.unreadable }
        let whole = CGRect(x: 0, y: 0, width: width, height: height)
        let image = CIImage(cgImage: picture).transformed(by: CGAffineTransform(scaleX: Double(width) / Double(picture.width), y: Double(height) / Double(picture.height)))
        CIContext().render(image.composited(over: CIImage(color: .white).cropped(to: whole)), to: buffer, bounds: whole, colorSpace: CGColorSpace(name: CGColorSpace.itur_709))
        for frame in 0..<Int(length * Double(rate)) {
            while !input.isReadyForMoreMediaData {
                guard writer.status == .writing, !Task.isCancelled else { writer.cancelWriting(); throw Task.isCancelled ? CancellationError() : MediaError.unreadable }
                try? await Task.sleep(for: .milliseconds(4))
            }
            guard adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: CMTimeScale(rate))) else { break }
        }
        writer.endSession(atSourceTime: CMTime(seconds: length, preferredTimescale: 600))
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw MediaError.unreadable }
        return SourceInfo(duration: length, width: Double(width), height: Double(height), fps: 30)
    }

    /// The depth that came with the photo, as `PhotoDepth.packed` wrote it.
    static func depth(_ film: AVAsset) async throws -> Data? {
        try await AVMetadataItem.metadataItems(from: film.load(.metadata), filteredByIdentifier: .iTunesMetadataUserComment).first?.load(.stringValue).flatMap { Data(base64Encoded: $0) }
    }

    /// The middle of the faces, from the top left, so a crop keeps everyone in.
    public static func faces(_ picture: CGImage) -> CGPoint? {
        let look = VNDetectFaceRectanglesRequest()
        guard (try? VNImageRequestHandler(cgImage: picture).perform([look])) != nil, let boxes = look.results?.map(\.boundingBox), let first = boxes.first else { return nil }
        let all = boxes.dropFirst().reduce(first) { $0.union($1) }
        return CGPoint(x: all.midX, y: 1 - all.midY)
    }
}
