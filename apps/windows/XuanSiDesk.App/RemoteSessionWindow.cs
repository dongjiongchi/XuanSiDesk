using System.Runtime.InteropServices.WindowsRuntime;
using System.Text.Json;
using Microsoft.UI;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Windows.Graphics;
using Windows.Storage.Streams;
using XuanSiDesk.CoreBridge;

namespace XuanSiDesk.App;

/// <summary>
/// Live interactive Remote Desktop viewer window for Windows Controller.
/// Displays real-time E2EE video frames from Mac/Windows Host and forwards pointer events.
/// </summary>
public sealed class RemoteSessionWindow : Window
{
    private readonly LiveSessionClient _session = new();
    private readonly Image _frameImage;
    private readonly TextBlock _statusText;
    private readonly string _peerAddr;
    private int _frameCount;
    private bool _rendering;

    public RemoteSessionWindow(string peerAddr)
    {
        _peerAddr = peerAddr;
        Title = $"悬丝桌面远程会话 · {peerAddr}";
        AppWindow.Resize(new SizeInt32(1280, 800));

        var root = new Grid { Background = new SolidColorBrush(Colors.Black) };

        _frameImage = new Image
        {
            Stretch = Stretch.Uniform,
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Center
        };
        _frameImage.PointerMoved += OnPointerMoved;
        _frameImage.PointerPressed += OnPointerPressed;
        _frameImage.PointerReleased += OnPointerReleased;
        root.Children.Add(_frameImage);

        // Top Floating Control Bar
        var hudPanel = new Border
        {
            CornerRadius = new CornerRadius(20),
            Padding = new Thickness(16, 8, 16, 8),
            Margin = new Thickness(0, 14, 0, 0),
            HorizontalAlignment = HorizontalAlignment.Center,
            VerticalAlignment = VerticalAlignment.Top,
            Background = new SolidColorBrush(Windows.UI.Color.FromArgb(210, 24, 28, 36))
        };

        var hudRow = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 14 };
        _statusText = new TextBlock
        {
            Text = $"正在连接 {peerAddr} (E2EE 握手中...)",
            Foreground = new SolidColorBrush(Colors.White),
            VerticalAlignment = VerticalAlignment.Center
        };
        var closeBtn = new Button
        {
            Content = "断开会话",
            Background = new SolidColorBrush(Colors.Crimson),
            Foreground = new SolidColorBrush(Colors.White)
        };
        closeBtn.Click += (_, _) => Close();

        hudRow.Children.Add(_statusText);
        hudRow.Children.Add(closeBtn);
        hudPanel.Child = hudRow;
        root.Children.Add(hudPanel);

        Content = root;

        _session.StateChanged += state =>
        {
            DispatcherQueue.TryEnqueue(() =>
            {
                _statusText.Text = state == "connected"
                    ? $"🟢 E2EE 直连已建立 · {peerAddr} · 已收 {_frameCount} 帧"
                    : $"会话状态 ({peerAddr}): {state}";
            });
        };

        _session.VideoFrameReceived += (codec, _, _, bytes) =>
        {
            if (codec != 10 || _rendering) return;
            _rendering = true;
            DispatcherQueue.TryEnqueue(async () =>
            {
                try
                {
                    using var stream = new InMemoryRandomAccessStream();
                    await stream.WriteAsync(bytes.AsBuffer());
                    stream.Seek(0);
                    var bmp = new BitmapImage();
                    await bmp.SetSourceAsync(stream);
                    _frameImage.Source = bmp;
                    _frameCount++;
                    _statusText.Text = $"🟢 E2EE 直连 · {_peerAddr} · {_frameCount} 帧";
                }
                catch { }
                finally
                {
                    _rendering = false;
                }
            });
        };

        Closed += (_, _) => _session.Dispose();
        _session.ConnectDirect(peerAddr);
    }

    private (double x, double y) NormalizedCoords(PointerRoutedEventArgs e)
    {
        var pt = e.GetCurrentPoint(_frameImage).Position;
        var w = Math.Max(_frameImage.ActualWidth, 1);
        var h = Math.Max(_frameImage.ActualHeight, 1);
        return (Math.Clamp(pt.X / w, 0, 1), Math.Clamp(pt.Y / h, 0, 1));
    }

    private void SendMouse(string action, double x, double y, bool pressed)
    {
        var json = JsonSerializer.Serialize(new RemoteControlPayload
        {
            type = "mouse",
            action = action,
            x = x,
            y = y,
            pressed = pressed
        });
        _session.SendControlJson(json);
    }

    private void OnPointerMoved(object sender, PointerRoutedEventArgs e)
    {
        var (x, y) = NormalizedCoords(e);
        SendMouse("move", x, y, false);
    }

    private void OnPointerPressed(object sender, PointerRoutedEventArgs e)
    {
        var (x, y) = NormalizedCoords(e);
        var props = e.GetCurrentPoint(_frameImage).Properties;
        SendMouse(props.IsRightButtonPressed ? "right" : "left", x, y, true);
    }

    private void OnPointerReleased(object sender, PointerRoutedEventArgs e)
    {
        var (x, y) = NormalizedCoords(e);
        SendMouse("left", x, y, false);
    }
}
