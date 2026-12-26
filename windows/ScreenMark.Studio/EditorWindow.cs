using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using Microsoft.Win32;
namespace ScreenMark.Studio;

internal sealed class EditorWindow : Window
{
    readonly bool standalone;
    readonly Dictionary<string, Button> toolButtons = [];
    Slider strokeSlider = null!;
    WrapPanel controls = null!; Window? recovery; bool passthrough;
    internal bool ControlsVisible => controls.Visibility == Visibility.Visible;
    internal bool Passthrough => passthrough;
    readonly Border stylePreview = new() { Width = 36, Height = 22, Margin = new Thickness(3), BorderBrush = Brushes.Gray, BorderThickness = new Thickness(1) };
    bool legacyCallback; readonly HeldPassthrough heldState = new(); bool temporaryPass;
    System.Windows.Threading.DispatcherTimer? pendingMouseUp;
    readonly Action<Preferences>? persistPreferences;
    readonly bool desktop;
    readonly bool testMode;
    BitmapSource source;
    readonly Func<BitmapSource, string, bool> finished;
    readonly Func<Func<BitmapSource, string, bool>?>? boardOutput;
    readonly OutputAttempt output = new();
    readonly TextBlock outputStatus = new() { Foreground = Brushes.OrangeRed, TextWrapping = TextWrapping.Wrap };
    readonly bool chinese;
    readonly Func<Preferences> preferences;
    History<Document> history = new(new Document([]));
    readonly List<History<Document>> pages = [];
    int pageIndex;
    readonly Image image = new();
    readonly Canvas surface = new();
    readonly TextBox text = new()
    {
        MinWidth = 180,
        FontSize = 22,
        AcceptsReturn = true,
        Visibility = Visibility.Collapsed
    };
    readonly List<PixelPoint> points = [];
    string tool = "F", color;
    double width;
    int selected = -1;
    PixelPoint start;
    Mark? original;
    bool dragging, beautify;
    double zoom = 1;
    string T(string en, string zh) => chinese ? zh : en;
    internal EditorWindow(BitmapSource source, Action<BitmapSource, string> finished, bool chinese, Func<Preferences> preferences, bool whiteboard = false, bool desktop = false, bool testMode = false, Action<Preferences>? persistPreferences = null)
        : this(source, (bitmap, action) => { finished(bitmap, action); return true; }, chinese, preferences, whiteboard, desktop, testMode, null, persistPreferences) { legacyCallback = true; }
    internal EditorWindow(BitmapSource source, Func<BitmapSource, string, bool> finished, bool chinese, Func<Preferences> preferences, bool whiteboard = false, bool desktop = false, bool testMode = false, Func<Func<BitmapSource, string, bool>?>? boardOutput = null, Action<Preferences>? persistPreferences = null)
    {
        this.persistPreferences = persistPreferences;
        this.desktop = desktop;
        this.testMode = testMode;
        standalone = whiteboard;
        pages.Add(history);
        this.source = source;
        this.finished = finished;
        this.boardOutput = boardOutput;
        this.chinese = chinese;
        this.preferences = preferences;
        color = preferences().Color;
        width = preferences().Width;
        Title = T("ScreenMark Studio", "ScreenMark 标注");
        Width = 1150;
        Height = 800;
        Background = DocumentRenderer.Brush("#FF191C23");
        var root = new DockPanel();
        var bar = new WrapPanel
        {
            Margin = new Thickness(6)
        };
        controls = bar;
        DockPanel.SetDock(outputStatus, Dock.Bottom);
        root.Children.Add(outputStatus);
        DockPanel.SetDock(bar, Dock.Top);
        root.Children.Add(bar);
        Button Button(string label, Action action)
        {
            var b = new Button
            {
                Content = label,
                Margin = new Thickness(2),
                Padding = new Thickness(7, 5, 7, 5)
            };
            b.Click += (_, _) => action();
            bar.Children.Add(b);
            return b;
        }
        foreach (var (key, en, zh) in new[] { ("V", "Select", "选择"), ("F", "Pen", "画笔"), ("H", "Highlight", "荧光笔"), ("L", "Line", "直线"), ("A", "Arrow", "箭头"), ("R", "Rectangle", "矩形"), ("C", "Ellipse", "椭圆"), ("M", "Mosaic", "马赛克"), ("B", "Blur", "模糊"), ("N", "Number", "编号"), ("T", "Text", "文字"), ("E", "Erase", "橡皮") })
        {
            var k = key;
            var toolButton = Button($"{T(en, zh)} {key}", () =>
            {
                CommitText(); SelectTool(k);
            });
            toolButton.Content = $"{key switch { "V" => "↖", "F" => "✎", "H" => "▰", "L" => "╱", "A" => "↗", "R" => "□", "C" => "○", "M" => "▦", "B" => "◌", "N" => "①", "T" => "T", _ => "⌫" }} {T(en, zh)} {key}";
            toolButton.ToolTip = $"{T(en, zh)} ({key})"; toolButtons[k] = toolButton;
        }
        SelectTool(tool);
        if (whiteboard)
        {
            void Page(int delta)
            {
                CommitText();
                int next = pageIndex + delta;
                if (next < 0 || next >= pages.Count) return;
                pageIndex = next;
                history = pages[pageIndex];
                selected = -1;
                Refresh();
                Title = T("Whiteboard page ", "白板页面 ") + (pageIndex + 1) + " / " + pages.Count;
            }
            Button(T("Previous page", "上一页"), () => Page(-1));
            Button(T("Next page", "下一页"), () => Page(1));
            Button(T("New page", "新增页面"), () =>
            {
                CommitText(); pages.Insert(pageIndex + 1, new History<Document>(new Document([]))); Page(1);
            });
        }
        if (whiteboard && !desktop)
        {
            var background = new ComboBox
            {
                Width = 95,
                ItemsSource = new[] { T("Black", "黑色"), T("White", "白色"), T("Green", "绿色"), T("Cream", "米色") },
                SelectedIndex = 0,
                ToolTip = T("Background", "背景")
            };
            var pattern = new ComboBox
            {
                Width = 80,
                ItemsSource = new[] { T("None", "无"), T("Dots", "点阵"), T("Grid", "网格") },
                SelectedIndex = 0,
                ToolTip = T("Pattern", "纹理")
            };
            void Rebuild()
            {
                CommitText();
                this.source = CanvasBitmap.Create(this.source.PixelWidth, this.source.PixelHeight, new[] { "Black", "White", "#FF16332A", "#FFFFF3D6" }[background.SelectedIndex], new[] { "none", "dots", "grid" }[pattern.SelectedIndex]);
                Refresh();
            }
            background.SelectionChanged += (_, _) => Rebuild();
            pattern.SelectionChanged += (_, _) => Rebuild();
            bar.Children.Add(background);
            bar.Children.Add(pattern);
            var dimensions = new TextBox
            {
                Width = 110,
                Text = $"{this.source.PixelWidth}×{this.source.PixelHeight}",
                ToolTip = T("Canvas pixels W×H", "画布像素 宽×高")
            };
            bar.Children.Add(dimensions);
            Button(T("Resize canvas", "调整画布"), () =>
            {
                var parts = dimensions.Text.ToLowerInvariant().Replace('×', 'x').Split('x'); if (parts.Length == 2 && int.TryParse(parts[0], out var w) && int.TryParse(parts[1], out var h) && w > 0 && h > 0 && w <= 16384 && h <= 16384)
                {
                    this.source = CanvasBitmap.Create(w, h, new[] { "Black", "White", "#FF16332A", "#FFFFF3D6" }[background.SelectedIndex], new[] { "none", "dots", "grid" }[pattern.SelectedIndex]); Refresh();
                }
                else MessageBox.Show(T("Enter width×height (1–16384)", "请输入宽×高（1–16384）"));
            });
        }
        stylePreview.Background = DocumentRenderer.Brush(color); stylePreview.ToolTip = T("Stroke preview", "笔触预览"); bar.Children.Add(stylePreview);
        var colors = new ComboBox
        {
            Width = 95,
            Margin = new Thickness(3),
            ItemsSource = new[] { "#FFFF4500", "#FFFFD700", "#FF32CD32", "#FF00BFFF", "#FFFFFFFF", "#FF000000" },
            SelectedItem = color
        };
        colors.SelectionChanged += (_, _) =>
        {
            if (colors.SelectedItem is string c) { color = c; SaveDrawingPreferences(); }
        };
        bar.Children.Add(colors);
        Button(T("Gradient", "渐变"), () => { color = StrokeStyles.Next(color); SaveDrawingPreferences(); });
        var widths = new Slider
        {
            Minimum = 1,
            Maximum = 40,
            Value = width,
            Width = 85,
            ToolTip = T("Stroke width", "笔宽")
        };
        strokeSlider = widths;
        widths.ValueChanged += (_, _) => { width = widths.Value; SaveDrawingPreferences(); };
        bar.Children.Add(widths);
        Button(T("Undo", "撤销"), () =>
        {
            CommitText(); history.Undo(); Refresh();
        });
        Button(T("Redo", "重做"), () =>
        {
            CommitText(); history.Redo(); Refresh();
        });
        Button(T("Delete", "删除"), Delete);
        Button(T("Clear", "清空"), () =>
        {
            history.Set(new Document([])); Refresh();
        });
        Button("−", () => SetZoom(zoom / 1.25));
        Button("+", () => SetZoom(zoom * 1.25));
        Button(T("Quick Beautify", "快速美化"), () =>
        {
            CommitText(); beautify = !beautify; Refresh();
        });
        foreach (var (key, en, zh) in new[] { ("apply", "Apply", "应用"), ("copy", "Copy", "复制"), ("save", "Save", "保存"), ("pin", "Pin", "贴图"), ("hang", "Hang", "悬挂"), ("cancel", "Cancel", "取消") })
        {
            var k = key;
            Button(T(en, zh), () => Finish(k));
        }
        surface.Width = source.PixelWidth;
        surface.Height = source.PixelHeight;
        surface.Background = Brushes.Transparent;
        image.Width = surface.Width;
        image.Height = surface.Height;
        surface.Children.Add(image);
        surface.Children.Add(text);
        if (desktop)
        {
            WindowStyle = WindowStyle.None;
            AllowsTransparency = true;
            // A layered HWND passes zero-alpha pixels straight to the window underneath.
            // Tint only the window, never the transparent document used for output.
            Background = new SolidColorBrush(Color.FromArgb(1, 0, 0, 0));
            Topmost = true;
            ShowInTaskbar = false;
            // The desktop canvas has one direct parent. Never first attach it
            // to a ScrollViewer: removing that viewer does not detach its Content.
            root.Children.Remove(bar);
            root.Children.Remove(outputStatus);
            var grid = new Grid();
            grid.Children.Add(surface);
            bar.Background = new SolidColorBrush(Color.FromArgb(235, 240, 240, 245));
            bar.VerticalAlignment = VerticalAlignment.Top;
            grid.Children.Add(bar);
            outputStatus.VerticalAlignment = VerticalAlignment.Bottom;
            grid.Children.Add(outputStatus);
            Content = grid;
            if (!testMode)
            {
                SourceInitialized += (_, _) => AttachDesktop();
                Closed += (_, _) => DetachDesktop();
            }
        }
        else
        {
            root.Children.Add(new ScrollViewer
            {
                Content = surface,
                HorizontalScrollBarVisibility = ScrollBarVisibility.Auto,
                VerticalScrollBarVisibility = ScrollBarVisibility.Auto
            });
            Content = root;
        }
        surface.LostMouseCapture += (_, _) =>
        {
            if (dragging)
            {
                dragging = false;
                Refresh();
            }
        };
        surface.MouseLeftButtonDown += Down;
        surface.MouseMove += Move;
        surface.MouseLeftButtonUp += Up;
        text.PreviewKeyDown += (_, e) =>
        {
            if (e.Key == Key.Escape)
            {
                text.Visibility = Visibility.Collapsed;
                e.Handled = true;
            }
            else if (e.Key == Key.Enter && Keyboard.Modifiers != ModifierKeys.Shift)
            {
                CommitText();
                e.Handled = true;
            }
        };
        PreviewKeyDown += (_, e) =>
        {
            if (Keyboard.FocusedElement is System.Windows.Controls.Primitives.TextBoxBase) return;
            if (e.Key == Key.Escape)
            {
                Finish("cancel");
                e.Handled = true;
                return;
            }
            if (Keyboard.Modifiers == ModifierKeys.Control)
            {
                if (e.Key == Key.Z)
                {
                    history.Undo();
                    Refresh();
                    e.Handled = true;
                }
                if (e.Key == Key.Y)
                {
                    history.Redo();
                    Refresh();
                    e.Handled = true;
                }
                return;
            }
            if (e.Key == Key.Delete)
            {
                Delete();
                e.Handled = true;
            }
            var key = e.Key.ToString();
            if (new[] { "V", "F", "H", "L", "A", "R", "C", "M", "B", "N", "T", "E" }
           .Contains(key))
            {
                SelectTool(key);
                e.Handled = true;
            }
        };
        Loaded += (_, _) => { if (standalone && !preferences().ShowControls && ControlsVisible) ExecutePresentationCommand("toggleControls"); };
        IsVisibleChanged += (_, _) => { if (!IsVisible) recovery?.Hide(); else if (recovery != null && (!ControlsVisible || passthrough)) recovery.Show(); };
        Closed += (_, _) => { pendingMouseUp?.Stop(); temporaryPass = false; passthrough = false; controls.Visibility = Visibility.Visible; recovery?.Close(); recovery = null; };
        PreviewKeyDown += (_, e) =>
        {
            if (Keyboard.FocusedElement is System.Windows.Controls.Primitives.TextBoxBase || Keyboard.Modifiers != ModifierKeys.Control) return;
            var key = e.Key == Key.System ? e.SystemKey : e.Key;
            if (key is Key.OemPlus or Key.Add) { SetStrokeWidth(Math.Min(28, width + 1)); e.Handled = true; }
            if (key is Key.OemMinus or Key.Subtract) { SetStrokeWidth(Math.Max(1.5, width - 1)); e.Handled = true; }
            if (key == Key.F10) e.Handled = ExecutePresentationCommand("toggleControls");
            if (key == Key.F11) e.Handled = ExecutePresentationCommand("togglePassthrough");
        };
        PreviewKeyDown += (_, _) => UpdateHeldModifier(); PreviewKeyUp += (_, _) => UpdateHeldModifier();
        Deactivated += (_, _) => EndTemporaryPass();
        Closing += (_, e) => { if (output.Busy) e.Cancel = true; };
        Closed += (_, _) =>
        {
            if (output.Done) return;
            try { output.Run("cancel", () => Notify(source, "cancel")); }
            catch (Exception ex) { outputStatus.Text = ex.Message; }
        };
        Refresh();
    }
    DesktopBounds? previousBounds;
    System.Windows.Interop.HwndSource? desktopSource;
    void AttachDesktop()
    {
        desktopSource = (System.Windows.Interop.HwndSource)PresentationSource.FromVisual(this);
        desktopSource.AddHook(DesktopMessage);
        CaptureExclude(desktopSource.Handle, 0x11);
        ResizeDesktop();
        Loaded += DesktopLoaded;
    }
    [System.Runtime.InteropServices.DllImport("user32.dll", EntryPoint = "SetWindowDisplayAffinity")] static extern bool CaptureExclude(IntPtr handle, uint affinity);
    void DesktopLoaded(object sender, RoutedEventArgs e) => ResizeDesktop();
    void DetachDesktop()
    {
        Loaded -= DesktopLoaded;
        if (desktopSource is { IsDisposed: false }) desktopSource.RemoveHook(DesktopMessage);
        desktopSource = null;
    }
    IntPtr DesktopMessage(IntPtr hwnd, int message, IntPtr wParam, IntPtr lParam, ref bool handled)
    {
        if (message is 0x7E or 0x2E0) Dispatcher.BeginInvoke(ResizeDesktop);
        return IntPtr.Zero;
    }
    void ResizeDesktop()
    {
        if (desktopSource is not { IsDisposed: false, CompositionTarget: { } target } || desktopSource.Handle == IntPtr.Zero) return;
        var bounds = DesktopBounds.Read();
        if (previousBounds is
            {
            }
        old && (old.X != bounds.X || old.Y != bounds.Y))
        {
            foreach (var page in pages) page.Set(new Document(page.Current.Marks.Select(m => m.Transform(old.X - bounds.X, old.Y - bounds.Y)).ToArray()));
        }
        previousBounds = bounds;
        var scale = target.TransformFromDevice;
        surface.LayoutTransform = new ScaleTransform(scale.M11, scale.M22);
        DesktopPosition.Set(desktopSource.Handle, bounds);
        if (source.PixelWidth != bounds.Width || source.PixelHeight != bounds.Height)
        {
            source = CanvasBitmap.Create(bounds.Width, bounds.Height, "Transparent", "none");
            Refresh();
        }
    }
    void SetZoom(double value)
    {
        zoom = Math.Clamp(value, .1, 4);
        surface.LayoutTransform = new ScaleTransform(zoom, zoom);
    }
    PixelPoint Position(MouseEventArgs e)
    {
        var p = e.GetPosition(surface);
        return new(Math.Clamp(p.X, 0, source.PixelWidth), Math.Clamp(p.Y, 0, source.PixelHeight));
    }
    void Down(object sender, MouseButtonEventArgs e)
    {
        if (text.IsMouseOver) return;
        CommitText();
        if (beautify)
        {
            beautify = false;
            Refresh();
        }
        start = Position(e);
        selected = Array.FindLastIndex(history.Current.Marks, m => m.Hit(start));
        if (desktop && !testMode && tool is "M" or "B")
        {
            var bounds = DesktopBounds.Read();
            source = PresentationWindow.Capture(bounds.X, bounds.Y, bounds.Width, bounds.Height) ?? source;
        }
        if (tool == "E")
        {
            Delete();
            return;
        }
        if (tool == "T")
        {
            if (selected >= 0 && history.Current.Marks[selected].Tool == "T")
            {
                var mark = history.Current.Marks[selected];
                start = mark.Points[0];
                text.Text = mark.Text;
            }
            else
            {
                selected = -1;
                text.Text = "";
            }
            Canvas.SetLeft(text, start.X);
            Canvas.SetTop(text, start.Y);
            text.FontSize = preferences().TextFontSize; text.Foreground = DocumentRenderer.Brush(color);
            text.Visibility = Visibility.Visible;
            e.Handled = true;
            text.Focus();
            if (!text.IsKeyboardFocusWithin)
                Dispatcher.BeginInvoke(() => { if (IsActive && text.IsVisible) text.Focus(); });
            return;
        }
        if (tool == "N")
        {
            history.Set(history.Current.Add(new Mark(tool, [start], color, width, (history.Current.Marks.Count(m => m.Tool == "N") + 1).ToString())));
            Refresh();
            return;
        }
        original = selected >= 0 ? history.Current.Marks[selected] : null;
        points.Clear();
        points.Add(start);
        dragging = true;
        surface.CaptureMouse();
        e.Handled = true;
    }
    void Move(object sender, MouseEventArgs e)
    {
        if (!dragging) return;
        var p = Position(e);
        if (tool == "V" && original != null)
        {
            var mark = ResizeOrMove(p);
            Refresh(history.Current.Replace(selected, mark));
        }
        else if (tool != "V")
        {
            if (tool is "F" or "H") points.Add(p);
            else
            {
                if (points.Count == 1) points.Add(p);
                else points[^1] = p;
            }
            Refresh(history.Current.Add(new Mark(tool, points.ToArray(), color, tool == "H" ? preferences().HighlighterWidth : width)));
        }
    }
    Mark ResizeOrMove(PixelPoint p) => Keyboard.Modifiers == ModifierKeys.Shift ? original!.Transform(0, 0, Math.Max(.1, 1 + (p.X - start.X) / 100), Math.Max(.1, 1 + (p.Y - start.Y) / 100)) : original!.Transform(p.X - start.X, p.Y - start.Y);
    void Up(object sender, MouseButtonEventArgs e)
    {
        if (!dragging) return;
        dragging = false;
        surface.ReleaseMouseCapture();
        if (tool == "V")
        {
            if (original != null) history.Set(history.Current.Replace(selected, ResizeOrMove(Position(e))));
        }
        else history.Set(history.Current.Add(new Mark(tool, points.ToArray(), color, tool == "H" ? preferences().HighlighterWidth : width)));
        Refresh();
    }
    void Delete()
    {
        CommitText();
        if (selected >= 0 && selected < history.Current.Marks.Length)
        {
            history.Set(history.Current.Remove(selected));
            selected = -1;
            Refresh();
        }
    }
    void CommitText()
    {
        if (text.Visibility != Visibility.Visible) return;
        text.Visibility = Visibility.Collapsed;
        if (!string.IsNullOrWhiteSpace(text.Text))
        {
            var mark = new Mark("T", [start], color, width, text.Text, preferences().TextFontSize);
            history.Set(selected >= 0 ? history.Current.Replace(selected, mark) : history.Current.Add(mark));
        }
        Refresh();
    }
    BitmapSource Render() => DocumentRenderer.Render(source, history.Current, desktop);
    void Refresh(Document? preview = null)
    {
        var bitmap = DocumentRenderer.Render(source, preview ?? history.Current, desktop);
        if (beautify) bitmap = DocumentRenderer.Beautify(bitmap, preferences());
        surface.Width = bitmap.PixelWidth;
        surface.Height = bitmap.PixelHeight;
        image.Width = bitmap.PixelWidth;
        image.Height = bitmap.PixelHeight;
        image.Source = bitmap;
    }
    void SaveDrawingPreferences()
    {
        stylePreview.Background = DocumentRenderer.Brush(color);
        try { persistPreferences?.Invoke(preferences() with { Color = color, Width = width }); } catch (Exception ex) { outputStatus.Text = T("Could not save preferences: ", "无法保存偏好：") + ex.Message; }
    }
    void UpdateHeldModifier() { if (testMode) return; SetTemporaryPass(heldState.Update(IsActive, text.IsKeyboardFocusWithin, preferences().PassthroughModifier == "shift" && Keyboard.Modifiers == ModifierKeys.Shift)); }
    [System.Runtime.InteropServices.DllImport("user32.dll")] static extern short GetAsyncKeyState(int key);
    static bool MouseButtonDown() => GetAsyncKeyState(1) < 0 || GetAsyncKeyState(2) < 0 || GetAsyncKeyState(4) < 0;
    [StructLayout(LayoutKind.Sequential)]
    struct GuiThreadInfo
    {
        public int Size, Flags;
        public IntPtr Active, Focus, Capture, MenuOwner, MoveSize, Caret;
        public int Left, Top, Right, Bottom;
    }
    [DllImport("user32.dll")] static extern bool GetGUIThreadInfo(uint thread, ref GuiThreadInfo info);
    static bool ForegroundHasCapture()
    {
        var info = new GuiThreadInfo { Size = Marshal.SizeOf<GuiThreadInfo>() };
        return GetGUIThreadInfo(0, ref info) && info.Capture != IntPtr.Zero;
    }
    void EndTemporaryPass()
    {
        if (!temporaryPass) return;
        if (!heldState.KeepPassingClick(passthrough, !testMode && MouseButtonDown(), false, Environment.TickCount64))
        {
            SetTemporaryPass(false);
            return;
        }
        // The receiving control checks the window under the pointer again on mouse-up.
        // Do not cover it midway through the click that deactivated this window.
        if (pendingMouseUp == null)
        {
            pendingMouseUp = new() { Interval = TimeSpan.FromMilliseconds(30) };
            pendingMouseUp.Tick += (_, _) =>
            {
                var down = MouseButtonDown();
                var captured = !down && !passthrough && ForegroundHasCapture();
                if (!heldState.KeepPassingClick(passthrough, down, captured, Environment.TickCount64)) SetTemporaryPass(false);
            };
        }
        pendingMouseUp.Start();
    }
    internal void TestHeldModifier(bool focused, bool textInput, bool held) { if (!testMode) throw new InvalidOperationException(); SetTemporaryPass(heldState.Update(focused, textInput, held)); }
    void SetTemporaryPass(bool value)
    {
        pendingMouseUp?.Stop();
        if (!desktop || temporaryPass == value) return; temporaryPass = value;
        if (!testMode) { var handle = new System.Windows.Interop.WindowInteropHelper(this).Handle; long style = GetStyle(handle, -20).ToInt64(); SetStyle(handle, -20, new IntPtr((passthrough || temporaryPass) ? style | 0x20 : style & ~0x20)); }
    }
    internal bool TemporaryPass => temporaryPass;
    void SelectTool(string value) { tool = value; foreach (var pair in toolButtons) pair.Value.Background = pair.Key == value ? Brushes.LightSkyBlue : SystemColors.ControlBrush; }
    internal bool ExecutePresentationCommand(string command)
    {
        if (output.Busy || text.IsKeyboardFocusWithin) return false;
        if (command == "toggleControls") controls.Visibility = ControlsVisible ? Visibility.Collapsed : Visibility.Visible;
        else if (command == "togglePassthrough" && desktop)
        {
            passthrough = !passthrough;
            if (!testMode) { var handle = new System.Windows.Interop.WindowInteropHelper(this).Handle; long style = GetStyle(handle, -20).ToInt64(); SetStyle(handle, -20, new IntPtr((passthrough || temporaryPass) ? style | 0x20 : style & ~0x20)); }
        }
        else return false;
        if (!ControlsVisible || passthrough)
        {
            if (recovery == null)
            {
                var panel = new StackPanel { Orientation = Orientation.Horizontal };
                recovery = new Window { Owner = this, Title = T("Drawing controls", "标注控制"), Width = 290, Height = 85, Topmost = true, ShowActivated = false, ShowInTaskbar = false, Content = panel };
                recovery.IsVisibleChanged += (sender, _) =>
                {
                    // The host may restore or reposition its toolbar later in this dispatcher turn.
                    if (sender is Window { IsVisible: true } window)
                        Dispatcher.InvokeAsync(() => DesktopPosition.PlaceRecovery(window), System.Windows.Threading.DispatcherPriority.ContextIdle);
                };
                void Add(string label, Action action) { var button = new Button { Content = label, Margin = new Thickness(4) }; button.Click += (_, _) => action(); panel.Children.Add(button); }
                Add(T("Restore input", "恢复绘制"), () => { if (passthrough) ExecutePresentationCommand("togglePassthrough"); });
                Add(T("Tools", "工具"), () => { if (!ControlsVisible) ExecutePresentationCommand("toggleControls"); });
                Add(T("Exit", "退出"), () => Finish("cancel"));
                recovery.Closing += (_, e) => { if (IsVisible && (!ControlsVisible || passthrough)) e.Cancel = true; };
            }
            recovery.Show();
        }
        else recovery?.Hide();
        return true;
    }
    internal void SetStrokeWidth(double value) { width = value; strokeSlider.Value = value; }
    [System.Runtime.InteropServices.DllImport("user32.dll", EntryPoint = "GetWindowLongPtrW")] static extern IntPtr GetStyle(IntPtr handle, int index);
    [System.Runtime.InteropServices.DllImport("user32.dll", EntryPoint = "SetWindowLongPtrW")] static extern IntPtr SetStyle(IntPtr handle, int index, IntPtr value);
    bool Notify(BitmapSource bitmap, string action)
    {
        var host = boardOutput?.Invoke();
        if (host != null) return host(bitmap, action);
        return finished(bitmap, action);
    }
    internal bool IsOutputBusy => output.Busy;
    internal Document TestDocument => history.Current;
    internal void AddTestMark(Mark mark)
    {
        if (!testMode) throw new InvalidOperationException("Test input required");
        history.Set(history.Current.Add(mark)); Refresh();
    }
    internal bool TestUndo()
    {
        if (!testMode) throw new InvalidOperationException("Test input required");
        bool result = history.Undo(); Refresh(); return result;
    }
    void Finish(string action)
    {
        if (output.Busy || output.Done) return;
        bool notified = false;
        try
        {
            CommitText();
            IsEnabled = false;
            bool close = output.Run(action, () =>
            {
                var result = action == "cancel" ? source : Render();
                if (beautify && action != "cancel") result = DocumentRenderer.Beautify(result, preferences());
                var host = boardOutput?.Invoke();
                if (host != null) return host(result, action);
                if (standalone)
                {
                    if (action is "pin" or "hang") throw new InvalidOperationException(T("Connect a host to pin or hang this board.", "请连接宿主后贴图或挂起白板。"));
                    if (action is "copy" or "save")
                    {
                        if (testMode) throw new InvalidOperationException("Real output is disabled in isolated tests.");
                        if (action == "copy") Clipboard.SetImage(result);
                        else
                        {
                            var dialog = new SaveFileDialog { Filter = "PNG|*.png", DefaultExt = ".png", AddExtension = true };
                            if (dialog.ShowDialog(this) != true) return false;
                            var encoder = new PngBitmapEncoder(); encoder.Frames.Add(BitmapFrame.Create(result));
                            AtomicFiles.Write(dialog.FileName, stream => encoder.Save(stream));
                        }
                    }
                }
                notified = true;
                return finished(result, action);
            });
            if (close) Close();
            else outputStatus.Text = T("Output cancelled or failed. Your edits are preserved; try again.", "输出已取消或失败，标注已保留，可再次尝试。");
        }
        catch (Exception ex)
        {
            outputStatus.Text = T("Output failed: ", "输出失败：") + ex.Message;
            if (legacyCallback && notified) output.Run("cancel", () => true);
            if (output.Done) Close();
        }
        finally { IsEnabled = true; }
    }
}
