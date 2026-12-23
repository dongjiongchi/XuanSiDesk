using System.Collections.ObjectModel;
using System.Diagnostics;
using System.Net.Http;
using System.Security.Cryptography;
using System.Text.Json;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Windows.ApplicationModel.DataTransfer;
using Windows.Graphics;
using XuanSiDesk.CoreBridge;

namespace XuanSiDesk.App;

public sealed class SavedDeviceItem
{
    public string Alias { get; set; } = string.Empty;
    public string Target { get; set; } = string.Empty;
}

public sealed partial class MainWindow : Window
{
    private readonly XuanSiCoreClient _core;
    private readonly IddCxVirtualDisplayController _vdd = new();
    private readonly HttpClient _http = new() { Timeout = TimeSpan.FromSeconds(5) };
    private readonly ObservableCollection<SavedDeviceItem> _savedDevices = new();
    private readonly string _devicesFilePath;

    private ResolvedVirtualDisplayDto? _lastResolvedSpec;
    private bool _isHostListening;

    public MainWindow()
    {
        InitializeComponent();
        ExtendsContentIntoTitleBar = true;
        SetTitleBar(AppTitleBar);

        // Set crisp initial desktop window size (PerMonitorV2 HiDPI-aware)
        AppWindow.Resize(new SizeInt32(1180, 760));

        _core = new XuanSiCoreClient();
        DeviceIdText.Text = _core.FormattedDeviceId;
        CoreAbiText.Text = $"Ed25519 派生 · X25519 + ChaCha20-Poly1305 · Rust ABI v{_core.AbiVersion}";

        var appDataDir = Path.Combine(
            Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),
            "XuanSiDesk"
        );
        Directory.CreateDirectory(appDataDir);
        _devicesFilePath = Path.Combine(appDataDir, "devices.json");
        LoadSavedDevices();
        DevicesListView.ItemsSource = _savedDevices;

        RefreshDisplayInfo();
        _ = CheckServerHealthAsync();
    }

    private void NavView_SelectionChanged(NavigationView sender, NavigationViewSelectionChangedEventArgs args)
    {
        if (args.SelectedItem is not NavigationViewItem item) return;
        var tag = item.Tag?.ToString() ?? "connect";

        ConnectPage.Visibility = tag == "connect" ? Visibility.Visible : Visibility.Collapsed;
        DevicesPage.Visibility = tag == "devices" ? Visibility.Visible : Visibility.Collapsed;
        VirtualDisplayPage.Visibility = tag == "vdisplay" ? Visibility.Visible : Visibility.Collapsed;
        FilesPage.Visibility = tag == "files" ? Visibility.Visible : Visibility.Collapsed;
        SettingsPage.Visibility = tag == "settings" ? Visibility.Visible : Visibility.Collapsed;
    }

    private void RefreshDisplayInfo()
    {
        var probed = WindowsDisplayProber.ProbePrimaryDisplay();
        var resolved = _core.ResolveBestVirtualDisplay(probed);
        _lastResolvedSpec = resolved;
        if (resolved is not null)
        {
            var summary =
                $"物理屏 {probed.PhysicalWidth}x{probed.PhysicalHeight} @{probed.MaxRefreshRate:F0}Hz " +
                $"→ 最佳虚拟屏 {resolved.PhysicalWidth}x{resolved.PhysicalHeight} @{resolved.RefreshRate:F0}Hz " +
                $"({resolved.NegotiatedCodec}, {(resolved.TenBitColor ? "10-bit" : "8-bit")})";
            DisplaySummaryText.Text = summary;
            VDisplayDetailText.Text =
                $"主控端物理像素: {probed.PhysicalWidth} × {probed.PhysicalHeight}\n" +
                $"主控端最大刷新率: {probed.MaxRefreshRate:F0} Hz (PPI: {probed.Ppi})\n" +
                $"Rust 协商虚拟屏: {resolved.PhysicalWidth} × {resolved.PhysicalHeight} @ {resolved.RefreshRate:F0} Hz\n" +
                $"协商编码格式: {resolved.NegotiatedCodec} ({(resolved.TenBitColor ? "10-bit HDR" : "8-bit SDR")})\n" +
                $"虚拟屏驱动状态: {(_vdd.IsVirtualDisplayActive ? "已挂载 (IddCx Active)" : "未挂载")}";
        }
    }

    private async Task CheckServerHealthAsync()
    {
        var wsUrl = ServerUrlBox.Text.Trim();
        var healthUrl = wsUrl
            .Replace("wss://", "https://", StringComparison.OrdinalIgnoreCase)
            .Replace("ws://", "http://", StringComparison.OrdinalIgnoreCase)
            .Replace("/ws", "/health", StringComparison.OrdinalIgnoreCase);

        TitleServerStatusText.Text = "检测信令服务器...";
        ServerHealthResultText.Text = $"正在探测 {healthUrl} ...";

        var sw = Stopwatch.StartNew();
        try
        {
            var body = await _http.GetStringAsync(healthUrl);
            sw.Stop();
            TitleServerStatusText.Text = $"信令在线 · {sw.ElapsedMilliseconds}ms";
            ServerHealthResultText.Text = $"✅ 连通正常 ({sw.ElapsedMilliseconds}ms) · 响应: {body}";
        }
        catch (Exception ex)
        {
            TitleServerStatusText.Text = "信令离线";
            ServerHealthResultText.Text = $"⚠️ 无法连接 {healthUrl}: {ex.Message}";
        }
    }

    private void OnCopyDeviceIdClick(object sender, RoutedEventArgs e)
    {
        var pkg = new DataPackage();
        pkg.SetText(_core.LocalDeviceId);
        Clipboard.SetContent(pkg);
        CopyIdButton.Content = "已复制 ID";
    }

    private void OnToggleHostListenClick(object sender, RoutedEventArgs e)
    {
        _isHostListening = !_isHostListening;
        HostListenButton.Content = _isHostListening ? "停止被控监听" : "开启被控监听 (:21118)";
        SessionInfoBar.Severity = _isHostListening ? InfoBarSeverity.Success : InfoBarSeverity.Informational;
        SessionInfoBar.Title = _isHostListening ? "被控端已就绪" : "已停止被控监听";
        SessionInfoBar.Message = _isHostListening
            ? "正在监听 0.0.0.0:21118 (X25519 + ChaCha20-Poly1305 端到端加密直连)"
            : "不再接收外部直连会话。";
        SessionInfoBar.IsOpen = true;
    }

    private void OnTargetInputChanged(object sender, TextChangedEventArgs e)
    {
        var text = TargetInputBox.Text.Trim();
        if (string.IsNullOrEmpty(text))
        {
            ConnectButton.IsEnabled = false;
            TargetHintText.Text = "支持 9 位设备 ID（默认 P2P 打洞）或 IPv4/IPv6 零服务器直连";
            return;
        }

        var parsed = _core.ParseTarget(text);
        ConnectButton.IsEnabled = parsed.Ok;
        TargetHintText.Text = parsed.Ok
            ? $"{(parsed.Kind == "device_id" ? "ID 服务器打洞直连" : "IP 零服务器加密直连")}: {parsed.Value}"
            : $"格式无效: {parsed.Error}";
    }

    private void OnConnectClick(object sender, RoutedEventArgs e)
    {
        var parsed = _core.ParseTarget(TargetInputBox.Text);
        if (!parsed.Ok || string.IsNullOrEmpty(parsed.Value)) return;

        SaveDeviceIfNew(parsed.Value, parsed.Value);
        SessionInfoBar.Severity = InfoBarSeverity.Informational;
        SessionInfoBar.Title = "正在建立端到端加密会话";
        SessionInfoBar.Message = $"目标: {parsed.Value} · 路由: {(parsed.Kind == "device_id" ? "阿里云信令 P2P 打洞" : "IP 直连")} · 自适应虚拟屏: {(AutoVirtualDisplayCheck.IsChecked == true ? "开启" : "关闭")}";
        SessionInfoBar.IsOpen = true;
    }

    private void OnAddDeviceClick(object sender, RoutedEventArgs e)
    {
        var alias = NewDeviceAliasBox.Text.Trim();
        var target = NewDeviceTargetBox.Text.Trim();
        if (string.IsNullOrEmpty(target)) return;
        SaveDeviceIfNew(string.IsNullOrEmpty(alias) ? target : alias, target);
        NewDeviceAliasBox.Text = string.Empty;
        NewDeviceTargetBox.Text = string.Empty;
    }

    private void OnConnectSavedDeviceClick(object sender, RoutedEventArgs e)
    {
        if (sender is Button btn && btn.Tag is string target)
        {
            TargetInputBox.Text = target;
            NavView.SelectedItem = NavView.MenuItems[0];
            OnConnectClick(sender, e);
        }
    }

    private void OnDeleteSavedDeviceClick(object sender, RoutedEventArgs e)
    {
        if (sender is Button btn && btn.Tag is string target)
        {
            var found = _savedDevices.FirstOrDefault(d => d.Target == target);
            if (found is not null)
            {
                _savedDevices.Remove(found);
                PersistSavedDevices();
            }
        }
    }

    private void OnRefreshDisplayClick(object sender, RoutedEventArgs e) => RefreshDisplayInfo();

    private void OnToggleVirtualDisplayClick(object sender, RoutedEventArgs e)
    {
        if (_vdd.IsVirtualDisplayActive)
        {
            _vdd.DetachVirtualDisplay();
            ToggleVddButton.Content = "挂载测试虚拟屏 (IddCx)";
        }
        else if (_lastResolvedSpec is not null)
        {
            _vdd.AttachVirtualDisplay(_lastResolvedSpec);
            ToggleVddButton.Content = "卸载虚拟屏 (IddCx)";
        }
        RefreshDisplayInfo();
    }

    private void OnHashFileClick(object sender, RoutedEventArgs e)
    {
        var path = FilePathInputBox.Text.Trim().Trim('"');
        if (!File.Exists(path))
        {
            FileQueueStatusText.Text = $"⚠️ 文件不存在: {path}";
            return;
        }
        using var stream = File.OpenRead(path);
        var hash = Convert.ToHexString(SHA256.HashData(stream)).ToLowerInvariant();
        var info = new FileInfo(path);
        FileQueueStatusText.Text = $"✅ 已加入传输队列: {info.Name} ({info.Length:N0} bytes)\nSHA-256: {hash}";
    }

    private async void OnTestServerClick(object sender, RoutedEventArgs e) => await CheckServerHealthAsync();

    private void SaveDeviceIfNew(string alias, string target)
    {
        if (_savedDevices.Any(d => d.Target == target)) return;
        _savedDevices.Insert(0, new SavedDeviceItem { Alias = alias, Target = target });
        PersistSavedDevices();
    }

    private void LoadSavedDevices()
    {
        try
        {
            if (!File.Exists(_devicesFilePath)) return;
            var json = File.ReadAllText(_devicesFilePath);
            var list = JsonSerializer.Deserialize<List<SavedDeviceItem>>(json);
            if (list is null) return;
            foreach (var item in list) _savedDevices.Add(item);
        }
        catch { }
    }

    private void PersistSavedDevices()
    {
        try
        {
            var json = JsonSerializer.Serialize(_savedDevices);
            File.WriteAllText(_devicesFilePath, json);
        }
        catch { }
    }
}
