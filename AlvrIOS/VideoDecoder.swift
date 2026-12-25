
import Foundation
import VideoToolbox
import CoreMedia

final class VideoDecoder {
    private enum Codec {
        case h264
        case hevc
    }

    private var session: VTDecompressionSession?
    private var formatDescription: CMVideoFormatDescription?
    private var codec: Codec = .h264
    private var vps: Data?
    private var sps: Data?
    private var pps: Data?
    private var pendingNALs: [(Data, UInt64)] = []
    private let decodeQueue = DispatchQueue(label: "com.alvrios.decoder", qos: .userInteractive)
    var onFrame: ((CVPixelBuffer) -> Void)?
    var onError: ((String) -> Void)?

    func configure(codec codecID: Int32) {
        decodeQueue.async { [weak self] in
            guard let self else { return }
            if let session = self.session {
                VTDecompressionSessionInvalidate(session)
            }
            self.session = nil
            self.formatDescription = nil
            self.codec = codecID == 1 ? .hevc : .h264
            self.vps = nil
            self.sps = nil
            self.pps = nil
            let queuedNALs = self.pendingNALs
            self.pendingNALs.removeAll(keepingCapacity: true)
            for (nal, ptsMs) in queuedNALs {
                self.processNALs([nal], ptsMs: ptsMs)
            }
        }
    }

    @discardableResult
    func feedAnnexB(_ data: Data, ptsMs: UInt64) -> Bool {
        guard !data.isEmpty else { return false }
        decodeQueue.async { [weak self] in
            guard let self else { return }
            let nals = self.splitAnnexBNALUs(data)
            self.processNALs(nals, ptsMs: ptsMs)
        }
        return true
    }

    private func processNALs(_ nals: [Data], ptsMs: UInt64) {
        for nal in nals where !nal.isEmpty {
            guard let firstByte = nal.first else { continue }
            let nalType: UInt8
            switch codec {
            case .h264:
                nalType = firstByte & 0x1F
                if nalType == 7 {
                    sps = nal
                    tryRebuildFormat()
                    continue
                }
                if nalType == 8 {
                    pps = nal
                    tryRebuildFormat()
                    continue
                }
            case .hevc:
                guard nal.count >= 2 else { continue }
                nalType = (firstByte >> 1) & 0x3F
                if nalType == 32 {
                    vps = nal
                    tryRebuildFormat()
                    continue
                }
                if nalType == 33 {
                    sps = nal
                    tryRebuildFormat()
                    continue
                }
                if nalType == 34 {
                    pps = nal
                    tryRebuildFormat()
                    continue
                }
            }

            if session == nil {
                pendingNALs.append((nal, ptsMs))
                if pendingNALs.count > 60 {
                    pendingNALs.removeFirst(pendingNALs.count - 60)
                }
            } else {
                decodeNAL(nal, ptsMs: ptsMs)
            }
        }
    }

    private func tryRebuildFormat() {
        let sets: [Data]
        switch codec {
        case .h264:
            guard let sps, let pps else { return }
            sets = [sps, pps]
        case .hevc:
            guard let vps, let sps, let pps else { return }
            sets = [vps, sps, pps]
        }
        let parameterSetData = sets.map { $0 as NSData }
        let pointers = parameterSetData.map { $0.bytes.assumingMemoryBound(to: UInt8.self) }
        let sizes = sets.map { $0.count }

        var desc: CMVideoFormatDescription?
        let status: OSStatus
        switch codec {
        case .h264:
            status = CMVideoFormatDescriptionCreateFromH264ParameterSets(
                allocator: kCFAllocatorDefault,
                parameterSetCount: sets.count,
                parameterSetPointers: pointers,
                parameterSetSizes: sizes,
                nalUnitHeaderLength: 4,
                formatDescriptionOut: &desc
            )
        case .hevc:
            status = CMVideoFormatDescriptionCreateFromHEVCParameterSets(
                allocator: kCFAllocatorDefault,
                parameterSetCount: sets.count,
                parameterSetPointers: pointers,
                parameterSetSizes: sizes,
                nalUnitHeaderLength: 4,
                extensions: nil,
                formatDescriptionOut: &desc
            )
        }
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

        let sessionStatus = VTDecompressionSessionCreate(
            allocator: kCFAllocatorDefault,
            formatDescription: fmt,
            decoderSpecification: nil,
            imageBufferAttributes: attrs as CFDictionary,
            outputCallback: &callback,
            decompressionSessionOut: &session
        )
        guard sessionStatus == noErr else {
            onError?("Не удалось создать видеодекодер: \(sessionStatus)")
            return
        }

        let queuedNALs = pendingNALs
        pendingNALs.removeAll(keepingCapacity: true)
        for (nal, ptsMs) in queuedNALs {
            decodeNAL(nal, ptsMs: ptsMs)
        }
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
        if result.isEmpty, !bytes.isEmpty {
            result.append(data)
        }
        return result
    }
}
