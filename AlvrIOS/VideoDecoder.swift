
import Foundation
import VideoToolbox
import CoreMedia

final class VideoDecoder {
    private var session: VTDecompressionSession?
    private var formatDescription: CMVideoFormatDescription?
    private var sps: Data?
    private var pps: Data?
    private let decodeQueue = DispatchQueue(label: "com.alvrios.decoder", qos: .userInteractive)
    var onFrame: ((CVPixelBuffer) -> Void)?

    func feedAnnexB(_ data: Data, ptsMs: UInt64) {
        decodeQueue.async { [weak self] in
            guard let self else { return }
            let nals = self.splitAnnexBNALUs(data)
            for nal in nals where !nal.isEmpty {
                let nalType = nal[0] & 0x1F
                if nalType == 7 {
                    self.sps = nal
                    self.tryRebuildFormat()
                } else if nalType == 8 {
                    self.pps = nal
                    self.tryRebuildFormat()
                } else {
                    self.decodeNAL(nal, ptsMs: ptsMs)
                }
            }
        }
    }

    private func tryRebuildFormat() {
        guard let sps, let pps else { return }
        let sets = [sps, pps]
        let pointers = sets.map { ($0 as NSData).bytes.assumingMemoryBound(to: UInt8.self) }
        let sizes = sets.map { $0.count }

        var desc: CMVideoFormatDescription?
        let status = CMVideoFormatDescriptionCreateFromH264ParameterSets(
            allocator: kCFAllocatorDefault,
            parameterSetCount: 2,
            parameterSetPointers: pointers,
            parameterSetSizes: sizes,
            nalUnitHeaderLength: 4,
            formatDescriptionOut: &desc
        )
        guard status == noErr, let fmt = desc else { return }
        formatDescription = fmt

        if let old = session {
            VTDecompressionSessionInvalidate(old)
            session = nil
        }

        let attrs: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarFullRange,
            kCVPixelBufferMetalCompatibilityKey: true
        ]

        var callback = VTDecompressionOutputCallbackRecord(
            decompressionOutputCallback: { refCon, _, status, _, pixelBuffer, _, _ in
                guard status == noErr, let pixelBuffer, let refCon else { return }
                let decoder = Unmanaged<VideoDecoder>.fromOpaque(refCon).takeUnretainedValue()
                decoder.onFrame?(pixelBuffer)
            },
            decompressionOutputRefCon: Unmanaged.passUnretained(self).toOpaque()
        )

        VTDecompressionSessionCreate(
            allocator: kCFAllocatorDefault,
            formatDescription: fmt,
            decoderSpecification: nil,
            imageBufferAttributes: attrs as CFDictionary,
            outputCallback: &callback,
            decompressionSessionOut: &session
        )
    }

    private func decodeNAL(_ nal: Data, ptsMs: UInt64) {
        guard let session, let formatDescription else { return }

        var avcc = Data(capacity: nal.count + 4)
        var length = UInt32(nal.count).bigEndian
        avcc.append(Data(bytes: &length, count: 4))
        avcc.append(nal)

        var blockBuffer: CMBlockBuffer?
        avcc.withUnsafeBytes { raw in
            guard let ptr = raw.baseAddress else { return }
            CMBlockBufferCreateWithMemoryBlock(
                allocator: kCFAllocatorDefault,
                memoryBlock: nil,
                blockLength: avcc.count,
                blockAllocator: kCFAllocatorDefault,
                customBlockSource: nil,
                offsetToData: 0,
                dataLength: avcc.count,
                flags: 0,
                blockBufferOut: &blockBuffer
            )
            if let bb = blockBuffer {
                CMBlockBufferReplaceDataBytes(
                    with: ptr,
                    blockBuffer: bb,
                    offsetIntoDestination: 0,
                    dataLength: avcc.count
                )
            }
        }
        guard let blockBuffer else { return }

        var sampleBuffer: CMSampleBuffer?
        let pts = CMTime(value: Int64(ptsMs), timescale: 1000)
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: pts, decodeTimeStamp: .invalid)

        CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault,
            dataBuffer: blockBuffer,
            formatDescription: formatDescription,
            sampleCount: 1,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleSizeEntryCount: 0,
            sampleSizeArray: nil,
            sampleBufferOut: &sampleBuffer
        )

        if let sampleBuffer {
            VTDecompressionSessionDecodeFrame(
                session,
                sampleBuffer: sampleBuffer,
                flags: [._EnableAsynchronousDecompression, ._1xRealTimePlayback],
                frameRefcon: nil,
                infoFlagsOut: nil
            )
        }
    }

    private func splitAnnexBNALUs(_ data: Data) -> [Data] {
        var result: [Data] = []
        let bytes = [UInt8](data)
        var i = 0
        var start: Int?

        while i < bytes.count {
            let is4 = i + 3 < bytes.count && bytes[i] == 0 && bytes[i+1] == 0 && bytes[i+2] == 0 && bytes[i+3] == 1
            let is3 = i + 2 < bytes.count && bytes[i] == 0 && bytes[i+1] == 0 && bytes[i+2] == 1
            if is4 || is3 {
                if let s = start, i > s {
                    result.append(Data(bytes[s..<i]))
                }
                i += is4 ? 4 : 3
                start = i
            } else {
                i += 1
            }
        }
        if let s = start, bytes.count > s {
            result.append(Data(bytes[s..<bytes.count]))
        }
        return result
    }
}
