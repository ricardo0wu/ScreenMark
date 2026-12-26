using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Threading;
using ScreenMark.Core;
namespace ScreenMark.App;

sealed class MainToolbar : Window
{
    [DllImport("user32.dll")] static extern bool SetWindowDisplayAffinity(nint hwnd, uint affinity);
    [DllImport("user32.dll")] static extern bool SetWindowPos(nint hwnd, nint after, int x, int y, int width, int height, uint flags);
    readonly DispatcherTimer timer = new() { Interval = TimeSpan.FromMilliseconds(200) };
    readonly Settings settings;
    readonly Func<bool> busy;
    readonly Func<string, bool> active;
    readonly Action save;
    readonly WrapPanel row = new() { Orientation = Orientation.Horizontal, Margin = new Thickness(6) };
    readonly Dictionary<string, Button> buttons = new();
    bool resume, allowClose, closed, dragging, orderQueued;
    Window? drawing, recovery;
    WrapPanel? drawingTools;
    Point? restorePosition;
    bool movedDuringDrawing;
    HwndSource? drawingSource;
    int suspended;
    public bool CaptureExcluded { get; private set; }

    public MainToolbar(Settings settings, IReadOnlyDictionary<string, Action> commands, Func<string, bool> active,
        Func<bool> busy, Action save, Func<string, bool>? execute = null, Func<bool>? dismiss = null)
    {
        this.settings = settings; this.busy = busy; this.active = active; this.save = save;
        Title = "ScreenMark"; WindowStyle = WindowStyle.None; AllowsTransparency = true;
        Background = Brushes.Transparent; Topmost = true; ShowInTaskbar = false; ShowActivated = false;
        ResizeMode = ResizeMode.NoResize; SizeToContent = SizeToContent.WidthAndHeight;
        var anchor = settings.ToolbarX is double x && settings.ToolbarY is double y
            ? new System.Drawing.Point((int)x, (int)y) : System.Windows.Forms.Cursor.Position;
        var initialArea = System.Windows.Forms.Screen.FromPoint(anchor).WorkingArea;
        Left = settings.ToolbarX ?? initialArea.Left; Top = settings.ToolbarY ?? initialArea.Top;
        var grip = new TextBlock { Text = "⠿", Foreground = Brushes.Gray, FontSize = 22, Margin = new Thickness(4), Cursor = Cursors.SizeAll, ToolTip = Ui.T("拖动工具条", "Drag toolbar") };
        grip.MouseLeftButtonDown += (_, _) =>
        {
            dragging = true;
            try { DragMove(); }
            catch (InvalidOperationException) { }
            finally
            {
                dragging = false;
                if (!closed)
                {
                    ClampCurrentPosition();
                    var position = PointToScreen(new Point());
                    restorePosition = null;
                    movedDuringDrawing = drawing != null;
                    settings.ToolbarX = position.X; settings.ToolbarY = position.Y;
                    SaveSafely();
                }
            }
        };
        row.Children.Add(grip);
        row.Children.Add(new TextBlock { Text = Ui.T("工具", "Tools"), Foreground = Brushes.LightGray, FontSize = 11, VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, 0, 6, 0) });
        foreach (var pair in new[] { ("draw", "✎"), ("highlight", "◉"), ("laser", "•"), ("spotlight", "◐"), ("magnifier", "⌕"), ("whiteboard", "▣"), ("capture", "▧"), ("fullScreen", "▤"), ("recordRegion", "●"), ("clothesline", "⌁"), ("sizeDown", "−"), ("sizeUp", "+"), ("toggleControls", "☰"), ("togglePassthrough", "↗"), ("guide", "?"), ("keystrokes", "⌨"), ("preferences", "⚙") })
        {
            var key = pair.Item1;
            if (!commands.ContainsKey(key)) continue;
            var button = Ui.Icon(pair.Item2, Hint(key), () => commands[key]());
            buttons[key] = button; row.Children.Add(button);
        }
        row.Children.Add(Ui.Icon("×", Ui.T("隐藏工具条", "Hide toolbar"), () => { settings.ToolbarVisible = false; Hide(); SaveSafely(); }));
        Content = new Border { Background = new SolidColorBrush(Color.FromArgb(235, 28, 33, 43)), CornerRadius = new CornerRadius(14), BorderBrush = new SolidColorBrush(Color.FromArgb(65, 255, 255, 255)), BorderThickness = new Thickness(1), Child = row };
        SourceInitialized += (_, _) => CaptureExcluded = SetWindowDisplayAffinity(new WindowInteropHelper(this).Handle, 0x11);
        Loaded += (_, _) =>
        {
            var area = settings.ToolbarX is double px && settings.ToolbarY is double py
                ? System.Windows.Forms.Screen.FromPoint(new System.Drawing.Point((int)px, (int)py)).WorkingArea
                : initialArea;
            FitWidth(area, VisualTreeHelper.GetDpi(this).DpiScaleX);
            UpdateLayout();
            if (settings.ToolbarX is double left && settings.ToolbarY is double top) Position(area, left, top);
            else ParkAtBottom(area);
            RefreshDrawingOrder();
        };
        DpiChanged += (_, e) =>
        {
            FitWidth(System.Windows.Forms.Screen.FromHandle(new WindowInteropHelper(this).Handle).WorkingArea, e.NewDpi.DpiScaleX);
            if (!dragging) Dispatcher.BeginInvoke(() => { if (!closed && !dragging) ClampCurrentPosition(); }, DispatcherPriority.Loaded);
        };
        Closing += (_, e) => { if (allowClose) return; e.Cancel = true; settings.ToolbarVisible = false; Hide(); SaveSafely(); };
        PreviewKeyDown += (_, e) =>
        {
            if (e.Key == Key.Escape && Keyboard.Modifiers == ModifierKeys.None) { e.Handled = dismiss?.Invoke() ?? false; return; }
            var command = PresentationCommand(e.Key, e.SystemKey, Keyboard.Modifiers);
            if (command != null) e.Handled = execute?.Invoke(command) ?? false;
        };
        IsVisibleChanged += (_, _) => { if (IsVisible) RefreshDrawingOrder(); };
        UpdateState(); timer.Tick += (_, _) => UpdateState(); timer.Start();
        Closed += (_, _) => { closed = true; timer.Stop(); UntrackDrawing(); };
    }
    internal static string? PresentationCommand(Key key, Key systemKey, ModifierKeys modifiers)
    {
        if (modifiers != ModifierKeys.Control) return null;
        return (key == Key.System ? systemKey : key) switch
        {
            Key.F10 => "toggleControls",
            Key.F11 => "togglePassthrough",
            Key.OemPlus or Key.Add => "sizeUp",
            Key.OemMinus or Key.Subtract => "sizeDown",
            _ => null
        };
    }
    string Hint(string key) => Ui.Hint(key) + (settings.Shortcuts.TryGetValue(key, out var binding) ? " · " + binding : "");
    void SaveSafely() { try { save(); } catch (Exception error) { System.Windows.MessageBox.Show(error.Message, "ScreenMark"); } }
    void FitWidth(System.Drawing.Rectangle area, double scale) => row.MaxWidth = Math.Max(160, area.Width / scale - 20);
    void Position(System.Drawing.Rectangle area, double x, double y)
    {
        var dpi = VisualTreeHelper.GetDpi(this);
        SetWindowPos(new WindowInteropHelper(this).Handle, 0,
            (int)Math.Clamp(x, area.Left, Math.Max(area.Left, area.Right - ActualWidth * dpi.DpiScaleX)),
            (int)Math.Clamp(y, area.Top, Math.Max(area.Top, area.Bottom - ActualHeight * dpi.DpiScaleY)), 0, 0, 0x15);
    }
    void ParkAtBottom(System.Drawing.Rectangle area)
    {
        var dpi = VisualTreeHelper.GetDpi(this);
        Position(area, area.Left + (area.Width - ActualWidth * dpi.DpiScaleX) / 2,
            area.Bottom - ActualHeight * dpi.DpiScaleY - 16);
    }
    void AvoidDrawingTools()
    {
        if (dragging || movedDuringDrawing || drawingTools is not { IsVisible: true } tools ||
            PresentationSource.FromVisual(tools) == null || tools.ActualHeight <= 0) return;
        var bounds = new Rect(tools.PointToScreen(new Point()), tools.PointToScreen(new Point(tools.ActualWidth, tools.ActualHeight)));
        var origin = PointToScreen(new Point());
        if (!bounds.IntersectsWith(new Rect(origin, PointToScreen(new Point(ActualWidth, ActualHeight))))) return;
        // Only displace the live HWND. The saved position must survive both capture and process exit.
        restorePosition ??= origin;
        ParkAtBottom(System.Windows.Forms.Screen.FromHandle(new WindowInteropHelper(this).Handle).WorkingArea);
    }
    void ClampCurrentPosition()
    {
        if (closed || !IsVisible) return;
        var area = System.Windows.Forms.Screen.FromHandle(new WindowInteropHelper(this).Handle).WorkingArea;
        FitWidth(area, VisualTreeHelper.GetDpi(this).DpiScaleX); UpdateLayout();
        var position = PointToScreen(new Point()); Position(area, position.X, position.Y);
    }
    void UpdateState()
    {
        if (closed) return;
        foreach (var pair in buttons)
        {
            pair.Value.ToolTip = Hint(pair.Key);
            pair.Value.Background = active(pair.Key) ? new SolidColorBrush(Color.FromRgb(45, 111, 151)) : Brushes.Transparent;
            pair.Value.IsEnabled = !busy() || pair.Key != "recordRegion";
        }
        if (busy()) { if (IsVisible) { resume = true; Hide(); } }
        else if (resume && suspended == 0) { resume = false; if (settings.ToolbarVisible) Show(); }
    }

    internal void TrackDrawing(Window canvas)
    {
        UntrackDrawing();
        drawing = canvas;
        if (canvas.Content is Panel panel)
            foreach (UIElement child in panel.Children)
                if (child is WrapPanel { VerticalAlignment: VerticalAlignment.Top } tools)
                {
                    drawingTools = tools;
                    tools.SizeChanged += DrawingChanged;
                    tools.IsVisibleChanged += RecoveryVisibilityChanged;
                    break;
                }
        canvas.SourceInitialized += DrawingReady;
        canvas.Activated += DrawingChanged;
        canvas.Closed += DrawingClosed;
        canvas.AddHandler(Keyboard.PreviewKeyDownEvent, new KeyEventHandler(DrawingKey), true);
        if (new WindowInteropHelper(canvas).Handle != 0) DrawingReady(canvas, EventArgs.Empty);
    }
    void DrawingReady(object? sender, EventArgs e)
    {
        drawingSource = (HwndSource?)PresentationSource.FromVisual(drawing!);
        drawingSource?.AddHook(DrawingMessage);
        RefreshDrawingOrder();
    }
    void DrawingChanged(object? sender, EventArgs e) => RefreshDrawingOrder();
    void DrawingClosed(object? sender, EventArgs e) => UntrackDrawing();
    void DrawingKey(object sender, KeyEventArgs e)
    {
        if (PresentationCommand(e.Key, e.SystemKey, Keyboard.Modifiers) != null) RefreshDrawingOrder();
    }
    nint DrawingMessage(nint hwnd, int message, nint wParam, nint lParam, ref bool handled)
    {
        // The canvas can move above the toolbar without changing keyboard focus.
        if (message == 0x0047 || message == 0x0018) RefreshDrawingOrder(); // WM_WINDOWPOSCHANGED, WM_SHOWWINDOW
        return 0;
    }
    void RecoveryVisibilityChanged(object sender, DependencyPropertyChangedEventArgs e) => RefreshDrawingOrder();
    void TrackRecovery(Window? next)
    {
        if (recovery == next) return;
        if (recovery != null)
        {
            recovery.Activated -= DrawingChanged;
            recovery.IsVisibleChanged -= RecoveryVisibilityChanged;
        }
        recovery = next;
        if (recovery != null)
        {
            recovery.Activated += DrawingChanged;
            recovery.IsVisibleChanged += RecoveryVisibilityChanged;
        }
    }
    void UntrackDrawing()
    {
        if (drawing == null) return;
        TrackRecovery(null);
        if (drawingTools != null)
        {
            drawingTools.SizeChanged -= DrawingChanged;
            drawingTools.IsVisibleChanged -= RecoveryVisibilityChanged;
            drawingTools = null;
        }
        if (!closed && !dragging && restorePosition is Point origin)
            Position(System.Windows.Forms.Screen.FromPoint(new System.Drawing.Point((int)origin.X, (int)origin.Y)).WorkingArea, origin.X, origin.Y);
        restorePosition = null;
        movedDuringDrawing = false;
        drawing.SourceInitialized -= DrawingReady;
        drawing.Activated -= DrawingChanged;
        drawing.Closed -= DrawingClosed;
        drawing.RemoveHandler(Keyboard.PreviewKeyDownEvent, new KeyEventHandler(DrawingKey));
        if (drawingSource is { IsDisposed: false }) drawingSource.RemoveHook(DrawingMessage);
        drawingSource = null;
        drawing = null;
    }
    internal void RefreshDrawingOrder()
    {
        if (closed || drawing == null || orderQueued) return;
        orderQueued = true;
        Dispatcher.BeginInvoke(() =>
        {
            try
            {
                if (closed || !IsVisible || !settings.ToolbarVisible || suspended != 0 || busy() || drawing?.IsVisible != true) return;
                AvoidDrawingTools();
                foreach (Window child in drawing.OwnedWindows)
                    if (child.Topmost && !child.ShowInTaskbar) { TrackRecovery(child); break; }
                // HWND_TOPMOST with SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE. Never show a hidden toolbar.
                SetWindowPos(new WindowInteropHelper(this).Handle, new IntPtr(-1), 0, 0, 0, 0, 0x13);
            }
            finally { orderQueued = false; }
        }, DispatcherPriority.Background);
    }
    public void ApplyVisibility(bool visible) { settings.ToolbarVisible = visible; if (closed) return; if (!visible) Hide(); else if (suspended > 0 || busy()) resume = true; else Show(); }
    public void CloseForExit() { if (closed) return; allowClose = true; Close(); }
    public IDisposable Suspend()
    {
        if (closed) return new Lease(() => { });
        bool visible = IsVisible; suspended++; Hide();
        return new Lease(() => { suspended--; if (visible) resume = true; if (!closed && resume && suspended == 0 && !busy() && settings.ToolbarVisible) { resume = false; Show(); } });
    }
    sealed class Lease(Action action) : IDisposable
    {
        Action? current = action;
        public void Dispose() { var invoke = current; current = null; invoke?.Invoke(); }
    }
}
