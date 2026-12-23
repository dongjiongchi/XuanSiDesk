using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Windows.ApplicationModel.DataTransfer;
using XuanSiDesk.CoreBridge;

namespace XuanSiDesk.App;

public sealed partial class MainWindow : Window
{
    private readonly XuanSiCoreClient _core;
    private bool _isHostListening;

    public MainWindow()
    {
        InitializeComponent();
        ExtendsContentIntoTitleBar = true;
        SetTitleBar(AppTitleBar);

        _core = new XuanSiCoreClient();
        DeviceIdText.Text = _core.FormattedDeviceId;

        var probed = WindowsDisplayProber.ProbePrimaryDisplay();
        var resolved = _core.ResolveBestVirtualDisplay(probed);
        if (resolved is not null)
        {
            DisplaySummaryText.Text =
                $"主控物理屏 {probed.PhysicalWidth}x{probed.PhysicalHeight} @{probed.MaxRefreshRate:F0}Hz " +
                $"→ 最佳虚拟屏 {resolved.PhysicalWidth}x{resolved.PhysicalHeight} @{resolved.RefreshRate:F0}Hz " +
                $"({resolved.NegotiatedCodec}, {(resolved.TenBitColor ? "10-bit" : "8-bit")})";
        }
    }

    private void OnCopyDeviceIdClick(object sender, RoutedEventArgs e)
    {
        var pkg = new DataPackage();
        pkg.SetText(_core.LocalDeviceId);
        Clipboard.SetContent(pkg);
    }

    private void OnToggleHostListenClick(object sender, RoutedEventArgs e)
    {
        _isHostListening = !_isHostListening;
        HostListenButton.Content = _isHostListening ? "停止被控监听" : "开启被控监听 (:21118)";
    }

    private void OnTargetInputChanged(object sender, TextChangedEventArgs e)
    {
        var text = TargetInputBox.Text.Trim();
        if (string.IsNullOrEmpty(text))
        {
            ConnectButton.IsEnabled = false;
            TargetHintText.Text = "自动识别 ID 打洞直连或 IP 零服务器直连";
            return;
        }

        var parsed = _core.ParseTarget(text);
        ConnectButton.IsEnabled = parsed.Ok;
        TargetHintText.Text = parsed.Ok
            ? $"{(parsed.Kind == "device_id" ? "ID 服务器打洞直连" : "IP 零服务器直连")}: {parsed.Value}"
            : $"格式无效: {parsed.Error}";
    }

    private void OnConnectClick(object sender, RoutedEventArgs e)
    {
        var parsed = _core.ParseTarget(TargetInputBox.Text);
        if (parsed.Ok)
        {
            TargetHintText.Text = $"正在建立 E2EE 会话 → {parsed.Value} ...";
        }
    }
}
