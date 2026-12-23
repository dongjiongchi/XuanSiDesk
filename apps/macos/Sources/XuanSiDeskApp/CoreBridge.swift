import CXuanSiCore
import Foundation

struct ParsedTargetResult: Codable, Equatable, Sendable {
    let ok: Bool
    let kind: String?
    let value: String?
    let error: String?
}

struct DisplayCapabilityInputDTO: Codable, Sendable {
    let physical_width: UInt32
    let physical_height: UInt32
    let logical_width: UInt32
    let logical_height: UInt32
    let scale_factor: Float
    let max_refresh_rate: Double
    let ppi: UInt32
    let physical_width_mm: Double
    let physical_height_mm: Double
    let color_space: String
    let hdr_supported: Bool
    let is_hidpi: Bool
    let supports_av1: Bool
    let supports_hevc: Bool
}

struct ResolvedVirtualDisplayDTO: Codable, Equatable, Sendable {
    let active: Bool
    let logical_width: UInt32
    let logical_height: UInt32
    let physical_width: UInt32
    let physical_height: UInt32
    let refresh_rate: Double
    let hi_dpi: Bool
    let color_space: String
    let negotiated_codec: String
    let ten_bit_color: Bool
}

/// Safe Swift bridge to the Rust `xuansi-core` shared engine.
final class XuanSiCoreBridge: @unchecked Sendable {
    private let handle: OpaquePointer

    init() {
        self.handle = xuansi_engine_new()
    }

    deinit {
        xuansi_engine_free(handle)
    }

    var abiVersion: UInt32 {
        xuansi_core_abi_version()
    }

    var localDeviceID: String {
        guard let ptr = xuansi_engine_device_id(handle) else { return "000000000" }
        defer { xuansi_string_free(ptr) }
        return String(cString: ptr)
    }

    var formattedDeviceID: String {
        let raw = localDeviceID
        guard raw.count == 9 else { return raw }
        let i1 = raw.index(raw.startIndex, offsetBy: 3)
        let i2 = raw.index(raw.startIndex, offsetBy: 6)
        return "\(raw[..<i1]) \(raw[i1..<i2]) \(raw[i2...])"
    }

    func parseTarget(_ rawInput: String) -> ParsedTargetResult {
        let jsonStr: String = rawInput.withCString { cStr in
            guard let ptr = xuansi_parse_target_json(cStr) else {
                return #"{"ok":false,"error":"bridge error"}"#
            }
            defer { xuansi_string_free(ptr) }
            return String(cString: ptr)
        }
        if let data = jsonStr.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(ParsedTargetResult.self, from: data) {
            return decoded
        }
        return ParsedTargetResult(ok: false, kind: nil, value: nil, error: "decode failed")
    }

    func resolveBestVirtualDisplay(for input: DisplayCapabilityInputDTO) -> ResolvedVirtualDisplayDTO? {
        guard let encoded = try? JSONEncoder().encode(input),
              let jsonInput = String(data: encoded, encoding: .utf8) else {
            return nil
        }
        let jsonOut: String = jsonInput.withCString { cStr in
            guard let ptr = xuansi_resolve_virtual_display_json(cStr) else {
                return ""
            }
            defer { xuansi_string_free(ptr) }
            return String(cString: ptr)
        }
        guard let data = jsonOut.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(ResolvedVirtualDisplayDTO.self, from: data)
    }
}
