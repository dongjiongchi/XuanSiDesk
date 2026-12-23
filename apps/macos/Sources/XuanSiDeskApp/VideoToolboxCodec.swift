import CoreMedia
import CoreVideo
import Foundation
import VideoToolbox

/// Zero-copy low-latency VideoToolbox Hardware Encoder (HEVC / H.264, RealTime, No B-Frames).
final class HardwareVideoEncoder: @unchecked Sendable {
    private var session: VTCompressionSession?
    private let codecType: CMVideoCodecType
    private let onEncodedFrame: @Sendable (Data, Bool, UInt64) -> Void
    private var forceNextKeyframe = true

    init(
        width: Int32,
        height: Int32,
        fps: Double,
        bitrateKbps: Int32 = 25_000,
        useHEVC: Bool = true,
        onEncodedFrame: @escaping @Sendable (Data, Bool, UInt64) -> Void
    ) {
        self.codecType = useHEVC ? kCMVideoCodecType_HEVC : kCMVideoCodecType_H264
        self.onEncodedFrame = onEncodedFrame

        let refcon = Unmanaged.passUnretained(self).toOpaque()
        var createdSession: VTCompressionSession?
        let status = VTCompressionSessionCreate(
            allocator: kCFAllocatorDefault,
            width: width,
            height: height,
            codecType: codecType,
            encoderSpecification: nil,
            imageBufferAttributes: nil,
            compressedDataAllocator: nil,
            outputCallback: HardwareVideoEncoder.compressionCallback,
            refcon: refcon,
            compressionSessionOut: &createdSession
        )

        guard status == noErr, let vt = createdSession else { return }
        VTSessionSetProperty(vt, key: kVTCompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        VTSessionSetProperty(vt, key: kVTCompressionPropertyKey_AllowFrameReordering, value: kCFBooleanFalse)
        VTSessionSetProperty(vt, key: kVTCompressionPropertyKey_ExpectedFrameRate, value: NSNumber(value: fps))
        VTSessionSetProperty(vt, key: kVTCompressionPropertyKey_AverageBitRate, value: NSNumber(value: bitrateKbps * 1000))
        VTSessionSetProperty(vt, key: kVTCompressionPropertyKey_MaxKeyFrameInterval, value: NSNumber(value: Int(fps * 2)))
        VTCompressionSessionPrepareToEncodeFrames(vt)
        self.session = vt
    }

    deinit {
        if let vt = session {
            VTCompressionSessionInvalidate(vt)
        }
    }

    func requestKeyframe() {
        forceNextKeyframe = true
    }

    func encode(pixelBuffer: CVPixelBuffer, timestampUs: UInt64) {
        guard let vt = session else { return }
        let pts = CMTime(value: CMTimeValue(timestampUs), timescale: 1_000_000)
        var frameProps: CFDictionary?
        if forceNextKeyframe {
            forceNextKeyframe = false
            frameProps = [kVTEncodeFrameOptionKey_ForceKeyFrame: true] as CFDictionary
        }
        VTCompressionSessionEncodeFrame(
            vt,
            imageBuffer: pixelBuffer,
            presentationTimeStamp: pts,
            duration: .invalid,
            frameProperties: frameProps,
            sourceFrameRefcon: nil,
            infoFlagsOut: nil
        )
    }

    private static let compressionCallback: VTCompressionOutputCallback = { refcon, _, status, _, sampleBuffer in
        guard status == noErr,
              let refcon,
              let sampleBuffer,
              CMSampleBufferDataIsReady(sampleBuffer) else {
            return
        }

        let encoder = Unmanaged<HardwareVideoEncoder>.fromOpaque(refcon).takeUnretainedValue()
        let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[CFString: Any]]
        let isNotSync = (attachments?.first?[kCMSampleAttachmentKey_NotSync] as? Bool) ?? false
        let isKeyframe = !isNotSync

        var annexB = Data()
        let startCode: [UInt8] = [0x00, 0x00, 0x00, 0x01]

        // Prepend parameter sets (VPS/SPS/PPS for HEVC, SPS/PPS for H.264) on every keyframe
        if isKeyframe, let formatDesc = CMSampleBufferGetFormatDescription(sampleBuffer) {
            if encoder.codecType == kCMVideoCodecType_HEVC {
                var paramCount = 0
                CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(
                    formatDesc,
                    parameterSetIndex: 0,
                    parameterSetPointerOut: nil,
                    parameterSetSizeOut: nil,
                    parameterSetCountOut: &paramCount,
                    nalUnitHeaderLengthOut: nil
                )
                for idx in 0..<paramCount {
                    var ptr: UnsafePointer<UInt8>?
                    var size = 0
                    if CMVideoFormatDescriptionGetHEVCParameterSetAtIndex(
                        formatDesc,
                        parameterSetIndex: idx,
                        parameterSetPointerOut: &ptr,
                        parameterSetSizeOut: &size,
                        parameterSetCountOut: nil,
                        nalUnitHeaderLengthOut: nil
                    ) == noErr, let ptr {
                        annexB.append(contentsOf: startCode)
                        annexB.append(ptr, count: size)
                    }
                }
            } else {
                var paramCount = 0
                CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
                    formatDesc,
                    parameterSetIndex: 0,
                    parameterSetPointerOut: nil,
                    parameterSetSizeOut: nil,
                    parameterSetCountOut: &paramCount,
                    nalUnitHeaderLengthOut: nil
                )
                for idx in 0..<paramCount {
                    var ptr: UnsafePointer<UInt8>?
                    var size = 0
                    if CMVideoFormatDescriptionGetH264ParameterSetAtIndex(
                        formatDesc,
                        parameterSetIndex: idx,
                        parameterSetPointerOut: &ptr,
                        parameterSetSizeOut: &size,
                        parameterSetCountOut: nil,
                        nalUnitHeaderLengthOut: nil
                    ) == noErr, let ptr {
                        annexB.append(contentsOf: startCode)
                        annexB.append(ptr, count: size)
                    }
                }
            }
        }

        guard let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { return }
        var totalLength = 0
        var dataPointer: UnsafeMutablePointer<Int8>?
        guard CMBlockBufferGetDataPointer(
            blockBuffer,
            atOffset: 0,
            lengthAtOffsetOut: nil,
            totalLengthOut: &totalLength,
            dataPointerOut: &dataPointer
        ) == kCMBlockBufferNoErr, let basePtr = dataPointer else {
            return
        }

        // Convert AVCC/HVCC 4-byte length-prefixed NALUs into Annex-B stream
        var offset = 0
        while offset + 4 <= totalLength {
            var naluLen: UInt32 = 0
            memcpy(&naluLen, basePtr.advanced(by: offset), 4)
            naluLen = CFSwapInt32BigToHost(naluLen)
            offset += 4
            guard offset + Int(naluLen) <= totalLength else { break }
            annexB.append(contentsOf: startCode)
            basePtr.advanced(by: offset).withMemoryRebound(to: UInt8.self, capacity: Int(naluLen)) { u8Ptr in
                annexB.append(u8Ptr, count: Int(naluLen))
            }
            offset += Int(naluLen)
        }

        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        let tsUs = UInt64(max(CMTimeGetSeconds(pts), 0) * 1_000_000.0)
        encoder.onEncodedFrame(annexB, isKeyframe, tsUs)
    }
}

/// Zero-copy VideoToolbox Hardware Decoder outputting IOSurface-backed BGRA CVPixelBuffers for Metal.
final class HardwareVideoDecoder: @unchecked Sendable {
    private var session: VTDecompressionSession?
    private var formatDesc: CMVideoFormatDescription?
    private let onDecodedPixelBuffer: @Sendable (CVPixelBuffer) -> Void

    init(onDecodedPixelBuffer: @escaping @Sendable (CVPixelBuffer) -> Void) {
        self.onDecodedPixelBuffer = onDecodedPixelBuffer
    }

    deinit {
        if let vt = session {
            VTDecompressionSessionInvalidate(vt)
        }
    }

    func decodeAnnexB(data: Data, isHEVC: Bool) {
        let nalus = splitAnnexBNALUs(data)
        guard !nalus.isEmpty else { return }

        var paramSets: [Data] = []
        var sliceNALUs: [Data] = []

        for nalu in nalus where !nalu.isEmpty {
            if isHEVC {
                let naluType = (nalu[0] >> 1) & 0x3F
                if naluType == 32 || naluType == 33 || naluType == 34 {
                    paramSets.append(nalu)
                } else {
                    sliceNALUs.append(nalu)
                }
            } else {
                let naluType = nalu[0] & 0x1F
                if naluType == 7 || naluType == 8 {
                    paramSets.append(nalu)
                } else {
                    sliceNALUs.append(nalu)
                }
            }
        }

        if !paramSets.isEmpty {
            configureFormatDescription(parameterSets: paramSets, isHEVC: isHEVC)
        }

        guard let vt = session, let formatDesc, !sliceNALUs.isEmpty else { return }

        var lengthPrefixed = Data()
        for nalu in sliceNALUs {
            var bigLen = CFSwapInt32HostToBig(UInt32(nalu.count))
            lengthPrefixed.append(Data(bytes: &bigLen, count: 4))
            lengthPrefixed.append(nalu)
        }

        let byteCount = lengthPrefixed.count
        var blockBuffer: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault,
            memoryBlock: nil,
            blockLength: byteCount,
            blockAllocator: kCFAllocatorDefault,
            customBlockSource: nil,
            offsetToData: 0,
            dataLength: byteCount,
            flags: 0,
            blockBufferOut: &blockBuffer
        ) == kCMBlockBufferNoErr, let blockBuffer else {
            return
        }

        _ = lengthPrefixed.withUnsafeBytes { rawBuf in
            CMBlockBufferReplaceDataBytes(
                with: rawBuf.baseAddress!,
                blockBuffer: blockBuffer,
                offsetIntoDestination: 0,
                dataLength: byteCount
            )
        }

        var sampleBuffer: CMSampleBuffer?
        var sampleSize = byteCount
        guard CMSampleBufferCreateReady(
            allocator: kCFAllocatorDefault,
            dataBuffer: blockBuffer,
            formatDescription: formatDesc,
            sampleCount: 1,
            sampleTimingEntryCount: 0,
            sampleTimingArray: nil,
            sampleSizeEntryCount: 1,
            sampleSizeArray: &sampleSize,
            sampleBufferOut: &sampleBuffer
        ) == noErr, let sampleBuffer else {
            return
        }

        let flags: VTDecodeFrameFlags = [._EnableAsynchronousDecompression]
        var infoFlags = VTDecodeInfoFlags()
        VTDecompressionSessionDecodeFrame(
            vt,
            sampleBuffer: sampleBuffer,
            flags: flags,
            frameRefcon: nil,
            infoFlagsOut: &infoFlags
        )
    }

    private func configureFormatDescription(parameterSets: [Data], isHEVC: Bool) {
        let count = parameterSets.count
        var sizes = parameterSets.map { $0.count }
        var pointers: [UnsafePointer<UInt8>] = []
        pointers.reserveCapacity(count)

        // Pin all parameter set buffers during format description creation
        let buffers: [UnsafeMutablePointer<UInt8>] = parameterSets.map { data in
            let buf = UnsafeMutablePointer<UInt8>.allocate(capacity: data.count)
            data.copyBytes(to: buf, count: data.count)
            pointers.append(UnsafePointer(buf))
            return buf
        }
        defer { buffers.forEach { $0.deallocate() } }

        var newDesc: CMVideoFormatDescription?
        let status: OSStatus
        if isHEVC {
            status = CMVideoFormatDescriptionCreateFromHEVCParameterSets(
                allocator: kCFAllocatorDefault,
                parameterSetCount: count,
                parameterSetPointers: pointers,
                parameterSetSizes: &sizes,
                nalUnitHeaderLength: 4,
                extensions: nil,
                formatDescriptionOut: &newDesc
            )
        } else {
            status = CMVideoFormatDescriptionCreateFromH264ParameterSets(
                allocator: kCFAllocatorDefault,
                parameterSetCount: count,
                parameterSetPointers: pointers,
                parameterSetSizes: &sizes,
                nalUnitHeaderLength: 4,
                formatDescriptionOut: &newDesc
            )
        }

        guard status == noErr, let desc = newDesc else { return }
        if let existing = formatDesc, CMFormatDescriptionEqual(existing, otherFormatDescription: desc) {
            return
        }

        self.formatDesc = desc
        if let old = session {
            VTDecompressionSessionInvalidate(old)
            session = nil
        }

        let destAttrs: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
            kCVPixelBufferMetalCompatibilityKey: true,
            kCVPixelBufferIOSurfacePropertiesKey: [:]
        ]
        var callbackRecord = VTDecompressionOutputCallbackRecord(
            decompressionOutputCallback: HardwareVideoDecoder.decompressionCallback,
            decompressionOutputRefCon: Unmanaged.passUnretained(self).toOpaque()
        )
        var created: VTDecompressionSession?
        if VTDecompressionSessionCreate(
            allocator: kCFAllocatorDefault,
            formatDescription: desc,
            decoderSpecification: nil,
            imageBufferAttributes: destAttrs as CFDictionary,
            outputCallback: &callbackRecord,
            decompressionSessionOut: &created
        ) == noErr {
            self.session = created
        }
    }

    private static let decompressionCallback: VTDecompressionOutputCallback = { refcon, _, status, _, imageBuffer, _, _ in
        guard status == noErr, let refcon, let imageBuffer else { return }
        let decoder = Unmanaged<HardwareVideoDecoder>.fromOpaque(refcon).takeUnretainedValue()
        decoder.onDecodedPixelBuffer(imageBuffer)
    }

    private func splitAnnexBNALUs(_ data: Data) -> [Data] {
        let bytes = [UInt8](data)
        var starts: [Int] = []
        var i = 0
        while i + 3 < bytes.count {
            if bytes[i] == 0 && bytes[i + 1] == 0 && bytes[i + 2] == 0 && bytes[i + 3] == 1 {
                starts.append(i + 4)
                i += 4
            } else {
                i += 1
            }
        }
        var nalus: [Data] = []
        for idx in 0..<starts.count {
            let start = starts[idx]
            let end = (idx + 1 < starts.count) ? (starts[idx + 1] - 4) : bytes.count
            if end > start {
                nalus.append(Data(bytes[start..<end]))
            }
        }
        return nalus
    }
}
