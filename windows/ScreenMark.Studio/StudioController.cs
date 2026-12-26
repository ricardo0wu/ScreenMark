using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;
namespace ScreenMark.Studio;

public sealed class StudioController : IDisposable
{
    readonly bool chinese;
    readonly System.Windows.Threading.Dispatcher dispatcher;
    readonly List<Window> windows = [];
    readonly Dictionary<string, Window> effects = [];
    Preferences preferences;
    bool disposed;
    readonly CaptureGate capture;
    readonly StudioTestInput? testInput;
    readonly string settingsPath = DataPaths.StudioSettings;
    public StudioController(bool chinese) : this(chinese, null)
    {
    }
    internal StudioController(bool chinese, StudioTestInput? input)
    {
        testInput = input;
        capture = new CaptureGate(HideEffects);
        this.chinese = chinese;
        dispatcher = System.Windows.Threading.Dispatcher.CurrentDispatcher;
        if (Thread.CurrentThread.GetApartmentState() != ApartmentState.STA) throw new InvalidOperationException("STA dispatcher required");
        try
        {
            if (input != null)
            {
                preferences = new();
                return;
            }
            preferences = System.Text.Json.JsonSerializer.Deserialize<Preferences>(System.IO.File.ReadAllText(settingsPath))?.Validate() ?? new();
            _ = DocumentRenderer.Brush(preferences.Color);
            _ = DocumentRenderer.Brush(preferences.Background);
        }
        catch
        {
            preferences = new();
        }
    }
    string T(string en, string zh) => chinese ? zh : en;
    void Check()
    {
        ObjectDisposedException.ThrowIf(disposed, this);
        dispatcher.VerifyAccess();
    }
    void Track(Window w)
    {
        windows.Add(w);
        w.Closed += (_, _) => windows.Remove(w);
        if (capture.Suspended && effects.ContainsValue(w))
        {
            if (w is PresentationWindow p) p.SetSuspended(true);
            return;
        }
        w.Show();
    }
    public void Edit(BitmapSource source, Action<BitmapSource, string> finished)
    {
        Check();
        ArgumentNullException.ThrowIfNull(source);
        ArgumentNullException.ThrowIfNull(finished);
        Track(new EditorWindow(source, finished, chinese, () => preferences, testMode: testInput != null, persistPreferences: SavePreferences));
    }
    void SavePreferences(Preferences value)
    {
        value = value.Validate();
        if (testInput == null) { System.IO.Directory.CreateDirectory(System.IO.Path.GetDirectoryName(settingsPath)!); AtomicFiles.Write(settingsPath, stream => System.Text.Json.JsonSerializer.Serialize(stream, value)); }
        preferences = value;
    }
    public Func<BitmapSource, string, bool>? BoardOutput { get; set; }
    public void EditWithResult(BitmapSource source, Func<BitmapSource, string, bool> finished)
    {
        Check(); ArgumentNullException.ThrowIfNull(source); ArgumentNullException.ThrowIfNull(finished);
        Track(new EditorWindow(source, finished, chinese, () => preferences, testMode: testInput != null, persistPreferences: SavePreferences));
    }
    public void Toggle(string effect)
    {
        Check();
        if (effects.TryGetValue(effect, out var busyWindow) && busyWindow is EditorWindow { IsOutputBusy: true }) return;
        if (effects.Remove(effect, out var old))
        {
            old.Close();
            return;
        }
        Window w;
        if (effect is "whiteboard" or "draw")
        {
            var source = CanvasBitmap.Create(testInput?.Width ?? DesktopBounds.Read().Width, testInput?.Height ?? DesktopBounds.Read().Height, effect == "draw" ? "Transparent" : "Black", "none");
            w = new EditorWindow(source, (bitmap, action) => true, chinese, () => preferences, true, effect == "draw", testInput != null, () => BoardOutput, SavePreferences)
            {
                Title = effect == "draw" ? T("ScreenMark Desktop Drawing", "ScreenMark 桌面标注") : T("ScreenMark Whiteboard", "ScreenMark 白板")
            };
        }
        else if (effect == "guide")
        {
            w = new Window
            {
                Title = T("ScreenMark shortcuts", "ScreenMark 快捷键"),
                Width = 570,
                Height = 420,
                Topmost = true,
                Content = new TextBlock
                {
                    Margin = new Thickness(24),
                    FontSize = 18,
                    TextWrapping = TextWrapping.Wrap,
                    Text = T("V Select · F Pen · H Highlight\nL Line · A Arrow · R Rectangle · C Ellipse\nM Mosaic · B Blur · N Number · T Text · E Erase\nDrag selection to move; Shift+drag to resize\nDelete removes selection · Ctrl+Z/Y undo/redo\nEnter commits text · Shift+Enter newline\nEscape closes the focused editor or top effect", "V 选择 · F 画笔 · H 荧光笔\nL 直线 · A 箭头 · R 矩形 · C 椭圆\nM 马赛克 · B 模糊 · N 编号 · T 文字 · E 橡皮\n拖动选择以移动；Shift+拖动缩放\nDelete 删除 · Ctrl+Z/Y 撤销重做\nEnter 提交文字 · Shift+Enter 换行\nEsc 关闭当前编辑器或顶层效果")
                }
            };
            w.PreviewKeyDown += (_, e) =>
            {
                if (e.Key == System.Windows.Input.Key.Escape)
                {
                    w.Close();
                    e.Handled = true;
                }
            };
        }
        else if (new[] { "highlight", "laser", "spotlight", "magnifier", "keystrokes" }
.Contains(effect)) w = new PresentationWindow(effect, preferences, chinese, testInput);
        else throw new ArgumentException("Unknown effect", nameof(effect));
        effects[effect] = w;
        w.Closed += (_, _) =>
        {
            if (effects.TryGetValue(effect, out var current) && ReferenceEquals(current, w)) effects.Remove(effect);
        };
        Track(w);
    }
    public IDisposable SuspendForCapture()
    {
        Check();
        var lease = capture.Enter();
        return new DispatcherLease(dispatcher, lease);
    }
    void HideEffects(bool hide)
    {
        if (disposed) return;
        foreach (var w in effects.Values.ToArray())
        {
            if (w is PresentationWindow p) p.SetSuspended(hide);
            if (hide) w.Hide();
            else
            {
                w.ShowActivated = false;
                w.Show();
            }
        }
    }
    sealed class DispatcherLease(System.Windows.Threading.Dispatcher dispatcher, IDisposable lease) : IDisposable
    {
        IDisposable? current = lease;
        public void Dispose()
        {
            var value = Interlocked.Exchange(ref current, null);
            if (value == null) return;
            if (dispatcher.CheckAccess()) value.Dispose();
            else if (!dispatcher.HasShutdownStarted) dispatcher.Invoke(value.Dispose);
        }
    }
    public bool TryExecutePresentationCommand(string command)
    {
        Check();
        if (System.Windows.Input.Keyboard.FocusedElement is System.Windows.Controls.Primitives.TextBoxBase or PasswordBox) return false;
        var editor = effects.GetValueOrDefault("draw") as EditorWindow ?? effects.GetValueOrDefault("whiteboard") as EditorWindow;
        if (command is "toggleControls" or "togglePassthrough") return editor?.ExecutePresentationCommand(command) ?? false;
        if (command is not ("sizeUp" or "sizeDown")) return false;
        string? target = new[] { "magnifier", "spotlight", "highlight", "draw", "whiteboard" }.FirstOrDefault(effects.ContainsKey);
        if (target == null) return false;
        preferences = PresentationCommands.Resize(preferences, target, command == "sizeUp");
        foreach (var window in effects.Values) { if (window is PresentationWindow p) p.UpdatePreferences(preferences); if (window is EditorWindow e) e.SetStrokeWidth(preferences.Width); }
        if (testInput == null) try { System.IO.Directory.CreateDirectory(System.IO.Path.GetDirectoryName(settingsPath)!); AtomicFiles.Write(settingsPath, stream => System.Text.Json.JsonSerializer.Serialize(stream, preferences)); } catch (Exception ex) { MessageBox.Show(T("Could not save preferences: ", "无法保存偏好：") + ex.Message); }
        return true;
    }
    public bool IsActive(string effect)
    {
        Check();
        return effects.ContainsKey(effect);
    }
    public bool DismissTop()
    {
        Check();
        if (windows.Any(w => w.IsActive && w is not PresentationWindow && !ReferenceEquals(w, effects.GetValueOrDefault("guide")))) return false;
        var key = EffectOrder.Top(effects.Keys);
        if (key == null) return false;
        var w = effects[key];
        if (w is EditorWindow { IsOutputBusy: true }) return false;
        effects.Remove(key);
        w.Close();
        return true;
    }
    public void Configure()
    {
        Check();
        var w = new Window
        {
            Title = T("ScreenMark preferences", "ScreenMark 偏好设置"),
            Width = 460,
            Height = 600
        };
        var panel = new StackPanel
        {
            Margin = new Thickness(20)
        };
        w.Content = new ScrollViewer
        {
            Content = panel
        };
        w.PreviewKeyDown += (_, e) =>
        {
            if (e.Key == System.Windows.Input.Key.Escape)
            {
                w.Close();
                e.Handled = true;
            }
        };
        var fields = new Dictionary<string, TextBox>();
        void Field(string key, string label, string value)
        {
            panel.Children.Add(new TextBlock
            {
                Text = label,
                Margin = new Thickness(0, 8, 0, 2)
            });
            var box = new TextBox
            {
                Text = value
            };
            fields[key] = box;
            panel.Children.Add(box);
        }
        Field("highlightWidth", T("Highlighter width (8–64)", "荧光笔宽（8–64）"), preferences.HighlighterWidth.ToString());
        Field("textSize", T("Text size (14–72)", "文字字号（14–72）"), preferences.TextFontSize.ToString());
        Field("lens", T("Lens diameter (120–520)", "镜片直径（120–520）"), preferences.LensSize.ToString());
        Field("cursor", T("Cursor diameter (24–180)", "光圈直径（24–180）"), preferences.CursorSize.ToString());
        Field("width", T("Pen width (1–64)", "笔宽（1–64）"), preferences.Width.ToString());
        Field("color", T("Pen color (#AARRGGBB)", "画笔颜色（#AARRGGBB）"), preferences.Color);
        Field("padding", T("Beautify padding", "美化留白"), preferences.Padding.ToString());
        Field("radius", T("Corner radius", "圆角"), preferences.Radius.ToString());
        Field("shadow", T("Shadow opacity (0–1)", "阴影透明度（0–1）"), preferences.Shadow.ToString());
        Field("background", T("Background color", "背景颜色"), preferences.Background);
        Field("magnification", T("Magnification (1–8)", "放大倍率（1–8）"), preferences.Magnification.ToString());
        Field("spotlight", T("Spotlight radius", "聚光灯半径"), preferences.SpotlightRadius.ToString());
        var showControls = new CheckBox { Content = T("Show drawing controls by default", "默认显示标注工具"), IsChecked = preferences.ShowControls, Margin = new Thickness(0, 10, 0, 0) }; panel.Children.Add(showControls);
        var heldShift = new CheckBox { Content = T("Hold Shift for temporary passthrough (active drawing only)", "按住 Shift 临时穿透（仅激活绘制窗口）"), IsChecked = preferences.PassthroughModifier == "shift" }; panel.Children.Add(heldShift);
        var save = new Button
        {
            Content = T("Save preferences", "保存偏好"),
            Margin = new Thickness(0, 18, 0, 0)
        };
        panel.Children.Add(save);
        save.Click += (_, _) =>
        {
            try
            {
                double D(string key) => double.Parse(fields[key].Text);
                _ = DocumentRenderer.Brush(fields["color"].Text);
                _ = DocumentRenderer.Brush(fields["background"].Text);
                var value = new Preferences(D("width"), fields["color"].Text, D("padding"), D("radius"), D("shadow"), fields["background"].Text, D("magnification"), D("spotlight"), D("lens"), D("cursor"), showControls.IsChecked == true, D("highlightWidth"), D("textSize"), heldShift.IsChecked == true ? "shift" : "disabled").Validate();
                System.IO.Directory.CreateDirectory(System.IO.Path.GetDirectoryName(settingsPath)!);
                AtomicFiles.Write(settingsPath, s => System.Text.Json.JsonSerializer.Serialize(s, value));
                preferences = value;
                w.Close();
            }
            catch (Exception ex)
            {
                MessageBox.Show(w, ex.Message, T("Could not save preferences", "无法保存偏好"));
            }
        };
        Track(w);
    }
    public void Dispose()
    {
        if (disposed) return;
        Check();
        if (windows.OfType<EditorWindow>().Any(w => w.IsOutputBusy)) { dispatcher.BeginInvoke(Dispose); return; }
        disposed = true;
        var errors = new List<Exception>();
        foreach (var w in windows.ToArray()) try
            {
                w.Close();
            }
            catch (Exception ex)
            {
                errors.Add(ex);
            }
        effects.Clear();
        if (errors.Count > 0) throw new AggregateException(errors);
    }
}
