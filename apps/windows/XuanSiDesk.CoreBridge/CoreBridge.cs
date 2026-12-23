using System.Runtime.InteropServices;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace XuanSiDesk.CoreBridge;

public sealed record ParsedTargetResult(
    [property: JsonPropertyName("ok")] bool Ok,
    [property: JsonPropertyName("kind")] string? Kind,
    [property: JsonPropertyName("value")] string? Value,
    [property: JsonPropertyName("error")] string? Error
);

public sealed record DisplayCapabilityInputDto(
    [property: JsonPropertyName("physical_width")] uint PhysicalWidth,
    [property: JsonPropertyName("physical_height")] uint PhysicalHeight,
    [property: JsonPropertyName("logical_width")] uint LogicalWidth,
    [property: JsonPropertyName("logical_height")] uint LogicalHeight,
    [property: JsonPropertyName("scale_factor")] float ScaleFactor,
    [property: JsonPropertyName("max_refresh_rate")] double MaxRefreshRate,
    [property: JsonPropertyName("ppi")] uint Ppi,
    [property: JsonPropertyName("physical_width_mm")] double PhysicalWidthMm,
    [property: JsonPropertyName("physical_height_mm")] double PhysicalHeightMm,
    [property: JsonPropertyName("color_space")] string ColorSpace,
    [property: JsonPropertyName("hdr_supported")] bool HdrSupported,
    [property: JsonPropertyName("is_hidpi")] bool IsHidpi,
    [property: JsonPropertyName("supports_av1")] bool SupportsAv1,
    [property: JsonPropertyName("supports_hevc")] bool SupportsHevc
);

public sealed record ResolvedVirtualDisplayDto(
    [property: JsonPropertyName("active")] bool Active,
    [property: JsonPropertyName("logical_width")] uint LogicalWidth,
    [property: JsonPropertyName("logical_height")] uint LogicalHeight,
    [property: JsonPropertyName("physical_width")] uint PhysicalWidth,
    [property: JsonPropertyName("physical_height")] uint PhysicalHeight,
    [property: JsonPropertyName("refresh_rate")] double RefreshRate,
    [property: JsonPropertyName("hi_dpi")] bool HiDpi,
    [property: JsonPropertyName("color_space")] string ColorSpace,
    [property: JsonPropertyName("negotiated_codec")] string NegotiatedCodec,
    [property: JsonPropertyName("ten_bit_color")] bool TenBitColor
);

internal static partial class NativeMethods
{
    private const string LibName = "xuansi_core";

    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    internal delegate void VideoFrameCallback(
        IntPtr userData,
        byte codec,
        [MarshalAs(UnmanagedType.I1)] bool isKeyframe,
        ulong timestampUs,
        IntPtr data,
        nuint len
    );

    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    internal delegate void ControlJsonCallback(IntPtr userData, IntPtr jsonUtf8);

    [UnmanagedFunctionPointer(CallingConvention.Cdecl)]
    internal delegate void StateCallback(IntPtr userData, IntPtr stateUtf8);

    [DllImport(LibName, CallingConvention = CallingConvention.Cdecl)]
    internal static extern uint xuansi_core_abi_version();

    [DllImport(LibName, CallingConvention = CallingConvention.Cdecl)]
    internal static extern IntPtr xuansi_engine_new();

    [DllImport(LibName, CallingConvention = CallingConvention.Cdecl)]
    internal static extern void xuansi_engine_free(IntPtr handle);

    [DllImport(LibName, CallingConvention = CallingConvention.Cdecl)]
    internal static extern IntPtr xuansi_engine_device_id(IntPtr handle);

    [DllImport(LibName, CallingConvention = CallingConvention.Cdecl)]
    internal static extern IntPtr xuansi_parse_target_json([MarshalAs(UnmanagedType.LPUTF8Str)] string rawInput);

    [DllImport(LibName, CallingConvention = CallingConvention.Cdecl)]
    internal static extern IntPtr xuansi_resolve_virtual_display_json([MarshalAs(UnmanagedType.LPUTF8Str)] string profileJson);

    [DllImport(LibName, CallingConvention = CallingConvention.Cdecl)]
    internal static extern void xuansi_string_free(IntPtr ptr);

    [DllImport(LibName, CallingConvention = CallingConvention.Cdecl)]
    internal static extern IntPtr xuansi_host_listen_direct(
        [MarshalAs(UnmanagedType.LPUTF8Str)] string bindAddr,
        IntPtr userData,
        VideoFrameCallback? onVideo,
        ControlJsonCallback? onControl,
        StateCallback? onState
    );

    [DllImport(LibName, CallingConvention = CallingConvention.Cdecl)]
    internal static extern IntPtr xuansi_controller_connect_direct(
        [MarshalAs(UnmanagedType.LPUTF8Str)] string peerAddr,
        IntPtr userData,
        VideoFrameCallback? onVideo,
        ControlJsonCallback? onControl,
        StateCallback? onState
    );

    [DllImport(LibName, CallingConvention = CallingConvention.Cdecl)]
    [return: MarshalAs(UnmanagedType.I1)]
    internal static extern bool xuansi_session_send_control_json(
        IntPtr session,
        [MarshalAs(UnmanagedType.LPUTF8Str)] string jsonUtf8
    );

    [DllImport(LibName, CallingConvention = CallingConvention.Cdecl)]
    internal static extern void xuansi_session_close(IntPtr session);
}

/// <summary>
/// Safe managed C# wrapper around the Rust xuansi-core native engine.
/// </summary>
public sealed class XuanSiCoreClient : IDisposable
{
    private IntPtr _handle;
    private bool _disposed;

    public XuanSiCoreClient()
    {
        _handle = NativeMethods.xuansi_engine_new();
    }

    public uint AbiVersion => NativeMethods.xuansi_core_abi_version();

    public string LocalDeviceId => ReadAndFree(NativeMethods.xuansi_engine_device_id(_handle));

    public string FormattedDeviceId
    {
        get
        {
            var raw = LocalDeviceId;
            return raw.Length == 9 ? $"{raw[..3]} {raw[3..6]} {raw[6..]}" : raw;
        }
    }

    public ParsedTargetResult ParseTarget(string rawInput)
    {
        var json = ReadAndFree(NativeMethods.xuansi_parse_target_json(rawInput));
        return JsonSerializer.Deserialize<ParsedTargetResult>(json)
            ?? new ParsedTargetResult(false, null, null, "decode failed");
    }

    public ResolvedVirtualDisplayDto? ResolveBestVirtualDisplay(DisplayCapabilityInputDto input)
    {
        var reqJson = JsonSerializer.Serialize(input);
        var respJson = ReadAndFree(NativeMethods.xuansi_resolve_virtual_display_json(reqJson));
        return JsonSerializer.Deserialize<ResolvedVirtualDisplayDto>(respJson);
    }

    private static string ReadAndFree(IntPtr ptr)
    {
        if (ptr == IntPtr.Zero) return string.Empty;
        try
        {
            return Marshal.PtrToStringUTF8(ptr) ?? string.Empty;
        }
        finally
        {
            NativeMethods.xuansi_string_free(ptr);
        }
    }

    public void Dispose()
    {
        if (!_disposed && _handle != IntPtr.Zero)
        {
            NativeMethods.xuansi_engine_free(_handle);
            _handle = IntPtr.Zero;
            _disposed = true;
        }
        GC.SuppressFinalize(this);
    }
}
