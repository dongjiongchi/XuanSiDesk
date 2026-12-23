using System.Runtime.InteropServices;
using XuanSiDesk.CoreBridge;

namespace XuanSiDesk.App;

/// <summary>
/// Probes the Windows controller's active monitor hardware parameters via Win32 EnumDisplaySettingsEx
/// and prepares DisplayCapabilityInputDto for the Rust virtual display matcher.
/// </summary>
public static class WindowsDisplayProber
{
    private const int ENUM_CURRENT_SETTINGS = -1;

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct DEVMODEW
    {
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)]
        public string dmDeviceName;
        public ushort dmSpecVersion;
        public ushort dmDriverVersion;
        public ushort dmSize;
        public ushort dmDriverExtra;
        public uint dmFields;
        public int dmPositionX;
        public int dmPositionY;
        public uint dmDisplayOrientation;
        public uint dmDisplayFixedOutput;
        public short dmColor;
        public short dmDuplex;
        public short dmYResolution;
        public short dmTTOption;
        public short dmCollate;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)]
        public string dmFormName;
        public ushort dmLogPixels;
        public uint dmBitsPerPel;
        public uint dmPelsWidth;
        public uint dmPelsHeight;
        public uint dmDisplayFlags;
        public uint dmDisplayFrequency;
    }

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern bool EnumDisplaySettingsExW(
        string? lpszDeviceName,
        int iModeNum,
        ref DEVMODEW lpDevMode,
        uint dwFlags
    );

    public static DisplayCapabilityInputDto ProbePrimaryDisplay()
    {
        var mode = new DEVMODEW { dmSize = (ushort)Marshal.SizeOf<DEVMODEW>() };
        uint width = 1920;
        uint height = 1080;
        double refresh = 60.0;

        if (EnumDisplaySettingsExW(null, ENUM_CURRENT_SETTINGS, ref mode, 0))
        {
            if (mode.dmPelsWidth > 0) width = mode.dmPelsWidth;
            if (mode.dmPelsHeight > 0) height = mode.dmPelsHeight;
            if (mode.dmDisplayFrequency >= 24) refresh = Math.Min(mode.dmDisplayFrequency, 144.0);
        }

        return new DisplayCapabilityInputDto(
            PhysicalWidth: width,
            PhysicalHeight: height,
            LogicalWidth: width,
            LogicalHeight: height,
            ScaleFactor: width >= 3840 ? 2.0f : 1.0f,
            MaxRefreshRate: refresh,
            Ppi: width >= 3840 ? 163u : 96u,
            PhysicalWidthMm: 597.0,
            PhysicalHeightMm: 336.0,
            ColorSpace: "sRGB",
            HdrSupported: true,
            IsHidpi: width >= 3840,
            SupportsAv1: true,
            SupportsHevc: true
        );
    }
}
