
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
    private var pendingPackets: [(Data, UInt64)] = []
    private let decodeQueue = DispatchQueue(label: "com.alvrios.decoder", qos: .userInteractive)
    private var lastReportedError: String?
    var onFrame: ((CVPixelBuffer) -> Void)?
    var onError: ((String) -> Void)?

    func configure(codec codecID: Int32, config: Data) {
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
            self.lastReportedError = nil
            for nal in self.splitAnnexBNALUs(config) {
                self.storeParameterSet(nal)
            }
            if self.session == nil {
                self.reportError("Не удалось разобрать конфигурацию видеопотока ALVR")
            }
        }
    }

    @discardableResult
    func feedAnnexB(_ data: Data, ptsMs: UInt64) -> Bool {
        guard !data.isEmpty else { return false }
        decodeQueue.async { [weak self] in
            guard let self else { return }
            self.processPacket(data, ptsMs: ptsMs)
        }
        return true
    }

    private func processPacket(_ data: Data, ptsMs: UInt64) {
        if session == nil {
            pendingPackets.append((data, ptsMs))
            if pendingPackets.count > 10 {
                pendingPackets.removeFirst(pendingPackets.count - 10)
            }
            return
        }

        var accessUnit = Data()
        for nal in splitAnnexBNALUs(data) where !nal.isEmpty {
            if storeParameterSet(nal) {
                continue
            }

            var length = UInt32(nal.count).bigEndian
            accessUnit.append(Data(bytes: &length, count: 4))
            accessUnit.append(nal)
        }

        guard !accessUnit.isEmpty else { return }
        if session == nil {
            pendingPackets.append((data, ptsMs))
            if pendingPackets.count > 10 {
                pendingPackets.removeFirst(pendingPackets.count - 10)
            }
        } else {
            decodeAccessUnit(accessUnit, ptsMs: ptsMs)
        }
    }

    @discardableResult
    private func storeParameterSet(_ nal: Data) -> Bool {
        guard let firstByte = nal.first else { return false }
        var changed = false
        switch codec {
        case .h264:
            let nalType = firstByte & 0x1F
            if nalType == 7 {
                if sps != nal {
                    sps = nal
                    changed = true
                }
            } else if nalType == 8 {
                if pps != nal {
                    pps = nal
                    changed = true
                }
            } else {
                return false
            }
        case .hevc:
            guard nal.count >= 2 else { return false }
            let nalType = (firstByte >> 1) & 0x3F
            if nalType == 32 {
                if vps != nal {
                    vps = nal
                    changed = true
                }
            } else if nalType == 33 {
                if sps != nal {
                    sps = nal
                    changed = true
                }
            } else if nalType == 34 {
                if pps != nal {
                    pps = nal
                    changed = true
                }
            } else {
                return false
            }
        }
        if changed {
            tryRebuildFormat()
        }
        return true
    }

    private func reportError(_ message: String) {
        guard lastReportedError != message else { return }
        lastReportedError = message
        onError?(message)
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
        guard status == noErr, let fmt = desc else {
            reportError("Неподдерживаемая конфигурация видеопотока: \(status)")
            return
        }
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
            reportError("Не удалось создать видеодекодер: \(sessionStatus)")
            return
        }

        let queuedPackets = pendingPackets
        pendingPackets.removeAll(keepingCapacity: true)
        for (packet, ptsMs) in queuedPackets {
            processPacket(packet, ptsMs: ptsMs)
        }
    }

    private func decodeAccessUnit(_ accessUnit: Data, ptsMs: UInt64) {
        guard let session, let formatDescription else { return }

        var blockBuffer: CMBlockBuffer?
        let blockStatus = CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: accessUnit.count,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: accessUnit.count,
            flags: 0,
            blockBufferOut: &blockBuffer
        )
        guard blockStatus == noErr, let blockBuffer else {
            reportError("Не удалось создать буфер видеокадра: \(blockStatus)")
            return
        }

        var copyStatus: OSStatus = noErr
        accessUnit.withUnsafeBytes { raw in
            guard let ptr = raw.baseAddress else { return }
            copyStatus = CMBlockBufferReplaceDataBytes(
                with: ptr,
                blockBuffer: blockBuffer,
                offsetIntoDestination: 0,
                dataLength: accessUnit.count
            )
        }
        guard copyStatus == noErr else {
            reportError("Не удалось скопировать видеокадр: \(copyStatus)")
            return
        }

        var sampleBuffer: CMSampleBuffer?
        let pts = CMTime(value: Int64(ptsMs), timescale: 1000)
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: pts, decodeTimeStamp: .invalid)
        var sampleSize = accessUnit.count

        let sampleStatus = CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault,
            dataBuffer: blockBuffer,
            formatDescription: formatDescription,
            sampleCount: 1,
            sampleTimingEntryCount: 1,
            sampleTimingArray: &timing,
            sampleSizeEntryCount: 1,
            sampleSizeArray: &sampleSize,
            sampleBufferOut: &sampleBuffer
        )
        guard sampleStatus == noErr, let sampleBuffer else {
            reportError("Не удалось собрать sample buffer: \(sampleStatus)")
            return
        }

        let decodeStatus = VTDecompressionSessionDecodeFrame(
            session,
            sampleBuffer: sampleBuffer,
            flags: [._EnableAsynchronousDecompression, ._1xRealTimePlayback],
            frameRefcon: nil,
            infoFlagsOut: nil
        )
        if decodeStatus != noErr {
            reportError("Ошибка декодирования кадра: \(decodeStatus)")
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
