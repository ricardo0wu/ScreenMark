using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Imaging;
namespace ScreenMark.Studio;

internal readonly record struct DesktopBounds(int X, int Y, int Width, int Height)
{
    [DllImport("user32.dll")] static extern int GetSystemMetrics(int index);
    internal static DesktopBounds Read() => new(GetSystemMetrics(76), GetSystemMetrics(77), GetSystemMetrics(78), GetSystemMetrics(79));
}
internal static class CanvasBitmap
{
    internal static BitmapSource Create(int width, int height, string background, string pattern)
    {
        width = Math.Clamp(width, 1, 16384);
        height = Math.Clamp(height, 1, 16384);
        var visual = new DrawingVisual();
        using (var dc = visual.RenderOpen())
        {
            dc.DrawRectangle(DocumentRenderer.Brush(background), null, new Rect(0, 0, width, height));
            var pen = new Pen(new SolidColorBrush(Color.FromArgb(70, 128, 128, 128)), 1);
            if (pattern == "grid")
            {
                for (int x = 0; x < width; x += 24) dc.DrawLine(pen, new Point(x, 0), new Point(x, height));
                for (int y = 0; y < height; y += 24) dc.DrawLine(pen, new Point(0, y), new Point(width, y));
            }
            if (pattern == "dots") for (int x = 12; x < width; x += 24) for (int y = 12; y < height; y += 24) dc.DrawEllipse(pen.Brush, null, new Point(x, y), 1, 1);
        }
        var result = new RenderTargetBitmap(width, height, 96, 96, PixelFormats.Pbgra32);
        result.Render(visual);
        result.Freeze();
        return result;
    }
}
// Only available through the internal friend-test constructor. Every sampling path branches here first.
internal sealed class StudioTestInput
{
    internal int Width = 320, Height = 200;
    internal Point Pointer = new(80, 70);
    internal required BitmapSource Frame;
    internal string? Shortcut;
    internal int FramesDrawn;
}
internal static class DesktopPosition
{
    [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr h, IntPtr after, int x, int y, int width, int height, uint flags);
    // WPF owns visibility. A pending DPI change must not show an overlay hidden for capture.
    internal static void Set(IntPtr handle, DesktopBounds b) => SetWindowPos(handle, new IntPtr(-1), b.X, b.Y, b.Width, b.Height, 0x10);

    [StructLayout(LayoutKind.Sequential)] struct Rect
    {
        public int Left, Top, Right, Bottom;
        public readonly System.Drawing.Rectangle Bounds => System.Drawing.Rectangle.FromLTRB(Left, Top, Right, Bottom);
    }
    [StructLayout(LayoutKind.Sequential)] struct MonitorInfo { public int Size; public Rect Monitor, Work; public int Flags; }
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr window, out Rect rect);
    [DllImport("user32.dll")] static extern IntPtr MonitorFromWindow(IntPtr window, uint flags);
    [DllImport("user32.dll")] static extern bool GetMonitorInfoW(IntPtr monitor, ref MonitorInfo info);

    internal static void PlaceRecovery(Window window)
    {
        if (!window.IsVisible || PresentationSource.FromVisual(window) is not HwndSource { IsDisposed: false } source ||
            !GetWindowRect(source.Handle, out var current)) return;
        var info = new MonitorInfo { Size = Marshal.SizeOf<MonitorInfo>() };
        if (!GetMonitorInfoW(MonitorFromWindow(source.Handle, 2), ref info)) return;

        // The host's floating toolbar is the app's borderless, auto-sized topmost tool window.
        var toolbar = Application.Current?.Windows.OfType<Window>().FirstOrDefault(w =>
            w.IsVisible && w.Topmost && !w.ShowInTaskbar && w.WindowStyle == WindowStyle.None &&
            w.SizeToContent == SizeToContent.WidthAndHeight);
        System.Drawing.Rectangle? avoid = null;
        if (toolbar != null && PresentationSource.FromVisual(toolbar) is HwndSource { IsDisposed: false } bar &&
            GetWindowRect(bar.Handle, out var rect)) avoid = rect.Bounds;
        var point = PresentationCommands.RecoveryLocation(current.Bounds, info.Work.Bounds, avoid);
        if (point != current.Bounds.Location)
            // NOSIZE | NOZORDER | NOACTIVATE | NOOWNERZORDER
            SetWindowPos(source.Handle, IntPtr.Zero, point.X, point.Y, 0, 0, 0x215);
    }
}
