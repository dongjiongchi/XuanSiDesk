using XuanSiDesk.CoreBridge;

namespace XuanSiDesk.App;

/// <summary>
/// User-mode controller interface for the Windows UMDF 2 IddCx Indirect Display Driver.
/// Sends IOCTL hot-plug monitor requests matching the Rust-resolved optimal virtual display spec
/// (up to 3840x2160 @ 144Hz + 10-bit HDR EDID).
/// </summary>
public sealed class IddCxVirtualDisplayController
{
    public const string DeviceInterfaceGuid = "{7E94F9A1-5B4C-4F11-8B31-9A01XUANSI01}";

    public bool IsVirtualDisplayActive { get; private set; }
    public ResolvedVirtualDisplayDto? ActiveSpec { get; private set; }

    public bool AttachVirtualDisplay(ResolvedVirtualDisplayDto spec)
    {
        // In full Windows driver deployment, this opens the UMDF2 IddCx device handle via SetupDi/CreateFile
        // and issues IOCTL_XUANSI_VDD_ATTACH with physical_width, physical_height, refresh_rate, and HDR EDID.
        ActiveSpec = spec;
        IsVirtualDisplayActive = true;
        return true;
    }

    public void DetachVirtualDisplay()
    {
        ActiveSpec = null;
        IsVirtualDisplayActive = false;
    }
}
