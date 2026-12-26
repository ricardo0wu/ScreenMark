using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
namespace ScreenMark.Studio;

internal sealed class PresentationWindow : Window
{
    readonly DispatcherTimer timer = new()
    {
        Interval = TimeSpan.FromMilliseconds(25)
    };
    readonly EffectSurface surface;
    readonly string effect;
    readonly StudioTestInput? input;
    HwndSource? nativeSource;
    bool suspended;
    string? lastShortcut;
    DateTime shortcutTime;
    bool previousClick;
    DateTime clickTime;
    Point click;
    readonly List<Point> trail = [];
    internal PresentationWindow(string effect, Preferences p, bool chinese, StudioTestInput? input = null)
    {
        this.input = input;
        this.effect = effect;
        Title = "ScreenMark " + effect;
        WindowStyle = WindowStyle.None;
        ResizeMode = ResizeMode.NoResize;
        AllowsTransparency = true;
        Background = Brushes.Transparent;
        Topmost = true;
        ShowInTaskbar = false;
        ShowActivated = effect == "draw";
        surface = new EffectSurface(effect, p);
        Content = surface;
        SourceInitialized += (_, _) =>
        {
            var hwnd = new WindowInteropHelper(this).Handle;
            Native.SetWindowLongPtr(hwnd, -20, new IntPtr(Native.GetWindowLongPtr(hwnd, -20).ToInt64() | 0x80L | (effect == "draw" ? 0L : 0x20L | 0x08000000L)));
            Native.SetWindowDisplayAffinity(hwnd, 0x11);
            nativeSource = HwndSource.FromHwnd(hwnd);
            nativeSource.AddHook(Message);
            Position();
        };
        timer.Tick += Tick;
        Loaded += (_, _) =>
        {
            Position();
            if (!suspended && nativeSource is { IsDisposed: false }) timer.Start();
        };
        Closed += (_, _) =>
        {
            timer.Stop();
            timer.Tick -= Tick;
            if (nativeSource is { IsDisposed: false }) nativeSource.RemoveHook(Message);
            nativeSource = null;
            surface.Bitmap = null;
            surface.Shortcut = null;
            lastShortcut = null;
            trail.Clear();
        };
        PreviewKeyDown += (_, e) =>
        {
            if (e.Key == System.Windows.Input.Key.Escape)
            {
                Close();
                e.Handled = true;
            }
        };
    }
    void Position()
    {
        // Display changes are dispatched asynchronously and can outlive this HWND.
        if (nativeSource is not { IsDisposed: false } source || source.Handle == IntPtr.Zero) return;
        if (input != null)
        {
            Width = input.Width;
            Height = input.Height;
            return;
        }
        DesktopPosition.Set(source.Handle, DesktopBounds.Read());
    }
    void Tick(object? sender, EventArgs args)
    {
        if (suspended || !IsVisible || nativeSource is not { IsDisposed: false } source) return;
        if (effect == "keystrokes")
        {
            string? label = input?.Shortcut;
            if (input == null)
            {
                foreach (int key in ShortcutPolicy.Allowed) if ((Native.GetAsyncKeyState(key) & 0x8000) != 0)
                {
                    label = ShortcutPolicy.Label(key, (Native.GetAsyncKeyState(0x11) & 0x8000) != 0, (Native.GetAsyncKeyState(0x12) & 0x8000) != 0, (Native.GetAsyncKeyState(0x10) & 0x8000) != 0);
                    break;
                }
            }
            if (label != null && label != lastShortcut)
            {
                surface.Shortcut = label;
                shortcutTime = DateTime.UtcNow;
            }
            lastShortcut = label;
            if ((DateTime.UtcNow - shortcutTime).TotalSeconds > 1.2) surface.Shortcut = null;
            surface.InvalidateVisual();
            return;
        }
        var physical = new Native.POINT();
        Point local;
        if (input != null) local = input.Pointer;
        else
        {
            Native.GetCursorPos(out physical);
            var point = physical;
            Native.ScreenToClient(source.Handle, ref point);
            var transform = PresentationSource.FromVisual(this)?.CompositionTarget?.TransformFromDevice ?? Matrix.Identity;
            local = transform.Transform(new Point(point.X, point.Y));
        }
        surface.Pointer = local;
        bool down = input == null && (Native.GetAsyncKeyState(1) & 0x8000) != 0;
        if (down && !previousClick)
        {
            clickTime = DateTime.UtcNow;
            click = local;
        }
        previousClick = down;
        surface.Click = click;
        surface.ClickAge = (DateTime.UtcNow - clickTime).TotalSeconds;
        if (effect == "laser")
        {
            trail.Add(local);
            if (trail.Count > 22) trail.RemoveAt(0);
            surface.Trail = trail.ToArray();
        }
        if (effect == "magnifier")
        {
            int size = (int)Math.Clamp(surface.Settings.LensSize / surface.Settings.Magnification, 16, 520);
            surface.Bitmap = input != null ? input.Frame : Capture(physical.X - size / 2, physical.Y - size / 2, size, size);
            if (input != null) input.FramesDrawn++;
        }
        surface.InvalidateVisual();
    }
    internal void UpdatePreferences(Preferences value) { surface.Settings = value; surface.InvalidateVisual(); }
    internal void SetSuspended(bool value)
    {
        suspended = value;
        if (value)
        {
            timer.Stop();
            surface.Bitmap = null;
            surface.Shortcut = null;
            lastShortcut = null;
            trail.Clear();
        }
        else if (IsLoaded) timer.Start();
    }
    internal BitmapSource TestTick()
    {
        if (input == null) throw new InvalidOperationException();
        Tick(null, EventArgs.Empty);
        surface.UpdateLayout();
        var bitmap = new RenderTargetBitmap(input.Width, input.Height, 96, 96, PixelFormats.Pbgra32);
        bitmap.Render(surface);
        return bitmap;
    }
    IntPtr Message(IntPtr hwnd, int message, IntPtr wParam, IntPtr lParam, ref bool handled)
    {
        if (message is 0x7E or 0x2E0) QueuePosition();
        return IntPtr.Zero;
    }
    internal DispatcherOperation QueuePosition() => Dispatcher.BeginInvoke(Position);
    internal static BitmapSource? Capture(int x, int y, int width, int height)
    {
        var screen = Native.GetDC(IntPtr.Zero);
        if (screen == IntPtr.Zero) return null;
        var dc = Native.CreateCompatibleDC(screen);
        var bitmap = Native.CreateCompatibleBitmap(screen, width, height);
        IntPtr old = IntPtr.Zero;
        try
        {
            if (dc == IntPtr.Zero || bitmap == IntPtr.Zero) return null;
            old = Native.SelectObject(dc, bitmap);
            if (!Native.BitBlt(dc, 0, 0, width, height, screen, x, y, 0x00CC0020 | 0x40000000)) return null;
            var result = Imaging.CreateBitmapSourceFromHBitmap(bitmap, IntPtr.Zero, Int32Rect.Empty, BitmapSizeOptions.FromEmptyOptions());
            result.Freeze();
            return result;
        }
        finally
        {
            if (old != IntPtr.Zero) Native.SelectObject(dc, old);
            if (bitmap != IntPtr.Zero) Native.DeleteObject(bitmap);
            if (dc != IntPtr.Zero) Native.DeleteDC(dc);
            Native.ReleaseDC(IntPtr.Zero, screen);
        }
    }
    sealed class EffectSurface(string effect, Preferences initial) : FrameworkElement
    {
        internal Preferences Settings = initial;
        internal string? Shortcut;
        internal Point Pointer, Click;
        internal double ClickAge;
        internal Point[] Trail = [];
        internal BitmapSource? Bitmap;
        protected override void OnRender(DrawingContext dc)
        {
            if (effect == "keystrokes" && Shortcut != null)
            {
                var text = new FormattedText(Shortcut, System.Globalization.CultureInfo.InvariantCulture, FlowDirection.LeftToRight, new Typeface("Segoe UI"), 30, Brushes.White, 1);
                double x = Math.Max(10, (ActualWidth - text.Width) / 2), y = Math.Max(10, ActualHeight - 100);
                dc.DrawRoundedRectangle(new SolidColorBrush(Color.FromArgb(210, 25, 28, 35)), null, new Rect(x - 16, y - 10, text.Width + 32, text.Height + 20), 10, 10);
                dc.DrawText(text, new Point(x, y));
            }
            if (effect == "spotlight")
            {
                var geometry = new CombinedGeometry(GeometryCombineMode.Exclude, new RectangleGeometry(new Rect(RenderSize)), new EllipseGeometry(Pointer, Settings.SpotlightRadius, Settings.SpotlightRadius));
                dc.DrawGeometry(new SolidColorBrush(Color.FromArgb(170, 0, 0, 0)), null, geometry);
            }
            if (effect == "highlight") dc.DrawEllipse(new SolidColorBrush(Color.FromArgb(100, 255, 220, 0)), new Pen(Brushes.Gold, 2), Pointer, Settings.CursorSize / 2, Settings.CursorSize / 2);
            if (effect == "laser")
            {
                for (int i = 1; i < Trail.Length; i++)
                {
                    dc.PushOpacity((double)i / Trail.Length);
                    dc.DrawLine(new Pen(Brushes.Red, 5), Trail[i - 1], Trail[i]);
                    dc.Pop();
                }
                dc.DrawEllipse(Brushes.White, new Pen(Brushes.Red, 3), Pointer, 5, 5);
            }
            if (effect == "magnifier" && Bitmap != null)
            {
                double size = Settings.LensSize;
                double x = Math.Clamp(Pointer.X + 30, 0, Math.Max(0, ActualWidth - size)), y = Math.Clamp(Pointer.Y + 30, 0, Math.Max(0, ActualHeight - size));
                var rect = new Rect(x, y, size, size);
                dc.PushClip(new EllipseGeometry(rect));
                dc.DrawImage(Bitmap, rect);
                dc.Pop();
                dc.DrawEllipse(null, new Pen(Brushes.DeepSkyBlue, 4), new Point(x + size / 2, y + size / 2), size / 2, size / 2);
            }
            if (ClickAge < .55)
            {
                dc.PushOpacity(1 - ClickAge / .55);
                dc.DrawEllipse(null, new Pen(Brushes.OrangeRed, 4), Click, 20 + ClickAge * 60, 20 + ClickAge * 60);
                dc.Pop();
            }
        }
    }
    static class Native
    {
        [StructLayout(LayoutKind.Sequential)]
        internal struct POINT
        {
            internal int X, Y;
        }
        [DllImport("user32.dll")] internal static extern bool GetCursorPos(out POINT p);
        [DllImport("user32.dll")] internal static extern bool ScreenToClient(IntPtr h, ref POINT p);
        [DllImport("user32.dll")] internal static extern short GetAsyncKeyState(int key);
        [DllImport("user32.dll", EntryPoint = "GetWindowLongPtrW")] internal static extern IntPtr GetWindowLongPtr(IntPtr h, int index);
        [DllImport("user32.dll", EntryPoint = "SetWindowLongPtrW")] internal static extern IntPtr SetWindowLongPtr(IntPtr h, int index, IntPtr value);
        [DllImport("user32.dll")] internal static extern bool SetWindowDisplayAffinity(IntPtr h, uint affinity);
        [DllImport("user32.dll")] internal static extern IntPtr GetDC(IntPtr h);
        [DllImport("user32.dll")] internal static extern int ReleaseDC(IntPtr h, IntPtr dc);
        [DllImport("gdi32.dll")] internal static extern IntPtr CreateCompatibleDC(IntPtr dc);
        [DllImport("gdi32.dll")] internal static extern IntPtr CreateCompatibleBitmap(IntPtr dc, int w, int h);
        [DllImport("gdi32.dll")] internal static extern IntPtr SelectObject(IntPtr dc, IntPtr obj);
        [DllImport("gdi32.dll")] internal static extern bool DeleteObject(IntPtr obj);
        [DllImport("gdi32.dll")] internal static extern bool DeleteDC(IntPtr dc);
        [DllImport("gdi32.dll")] internal static extern bool BitBlt(IntPtr target, int x, int y, int w, int h, IntPtr source, int sx, int sy, uint op);
    }
}
