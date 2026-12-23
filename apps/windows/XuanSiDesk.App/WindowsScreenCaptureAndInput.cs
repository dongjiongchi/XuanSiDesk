using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Runtime.InteropServices;
using System.Text.Json;

namespace XuanSiDesk.App;

public sealed class RemoteControlPayload
{
    public string? type { get; set; }
    public string? action { get; set; }
    public double? x { get; set; }
    public double? y { get; set; }
    public bool? pressed { get; set; }
    public ushort? keyCode { get; set; }
    public string? text { get; set; }
}

/// <summary>
/// Real Windows desktop screen capture (JPEG universal stream) and Win32 mouse/keyboard input injector.
/// </summary>
public sealed class WindowsScreenCaptureAndInput : IDisposable
{
    private const int SM_CXSCREEN = 0;
    private const int SM_CYSCREEN = 1;
    private const uint MOUSEEVENTF_LEFTDOWN = 0x0002;
    private const uint MOUSEEVENTF_LEFTUP = 0x0004;
    private const uint MOUSEEVENTF_RIGHTDOWN = 0x0008;
    private const uint MOUSEEVENTF_RIGHTUP = 0x0010;

    [DllImport("user32.dll")]
    private static extern int GetSystemMetrics(int nIndex);

    [DllImport("user32.dll")]
    private static extern bool SetCursorPos(int x, int y);

    [DllImport("user32.dll")]
    private static extern void mouse_event(uint dwFlags, int dx, int dy, uint dwData, nuint dwExtraInfo);

    private CancellationTokenSource? _cts;

    public void StartStreaming(Action<byte[], ulong> onJpegFrame)
    {
        Stop();
        _cts = new CancellationTokenSource();
        var token = _cts.Token;

        Task.Run(async () =>
        {
            var jpegEncoder = ImageCodecInfo.GetImageEncoders()
                .FirstOrDefault(c => c.FormatID == ImageFormat.Jpeg.Guid);
            var encParams = new EncoderParameters(1);
            encParams.Param[0] = new EncoderParameter(Encoder.Quality, 65L);

            while (!token.IsCancellationRequested)
            {
                try
                {
                    int screenW = Math.Max(GetSystemMetrics(SM_CXSCREEN), 640);
                    int screenH = Math.Max(GetSystemMetrics(SM_CYSCREEN), 480);

                    using var fullBmp = new Bitmap(screenW, screenH, PixelFormat.Format24bppRgb);
                    using (var g = Graphics.FromImage(fullBmp))
                    {
                        g.CopyFromScreen(0, 0, 0, 0, new Size(screenW, screenH), CopyPixelOperation.SourceCopy);
                    }

                    int targetW = Math.Min(screenW, 1280);
                    int targetH = (int)Math.Round(screenH * (targetW / (double)screenW));

                    using var scaledBmp = new Bitmap(targetW, targetH, PixelFormat.Format24bppRgb);
                    using (var sg = Graphics.FromImage(scaledBmp))
                    {
                        sg.InterpolationMode = InterpolationMode.Bilinear;
                        sg.DrawImage(fullBmp, 0, 0, targetW, targetH);
                    }

                    using var ms = new MemoryStream(64 * 1024);
                    if (jpegEncoder is not null)
                        scaledBmp.Save(ms, jpegEncoder, encParams);
                    else
                        scaledBmp.Save(ms, ImageFormat.Jpeg);

                    ulong tsUs = (ulong)(DateTimeOffset.UtcNow.ToUnixTimeMilliseconds() * 1000L);
                    onJpegFrame(ms.ToArray(), tsUs);
                }
                catch
                {
                    // Ignore transient UAC/secure-desktop frame errors
                }

                await Task.Delay(35, token);
            }
        }, token);
    }

    public static void InjectControlJson(string json)
    {
        try
        {
            var payload = JsonSerializer.Deserialize<RemoteControlPayload>(json);
            if (payload is null) return;

            if (payload.type == "mouse" && payload.x.HasValue && payload.y.HasValue)
            {
                int screenW = Math.Max(GetSystemMetrics(SM_CXSCREEN), 640);
                int screenH = Math.Max(GetSystemMetrics(SM_CYSCREEN), 480);
                int px = (int)Math.Clamp(payload.x.Value * screenW, 0, screenW - 1);
                int py = (int)Math.Clamp(payload.y.Value * screenH, 0, screenH - 1);
                SetCursorPos(px, py);

                var action = payload.action ?? "move";
                var pressed = payload.pressed ?? false;
                if (action == "left")
                    mouse_event(pressed ? MOUSEEVENTF_LEFTDOWN : MOUSEEVENTF_LEFTUP, px, py, 0, 0);
                else if (action == "right")
                    mouse_event(pressed ? MOUSEEVENTF_RIGHTDOWN : MOUSEEVENTF_RIGHTUP, px, py, 0, 0);
            }
        }
        catch { }
    }

    public void Stop()
    {
        _cts?.Cancel();
        _cts?.Dispose();
        _cts = null;
    }

    public void Dispose() => Stop();
}
