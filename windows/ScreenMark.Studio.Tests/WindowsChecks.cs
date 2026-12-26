#if WINDOWS_TESTS
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using ScreenMark.Studio;
internal static class WindowsChecks
{
    internal static void Run()
    {
        var testSource = BitmapSource.Create(16, 16, 96, 96, PixelFormats.Bgr32, null, Enumerable.Repeat((byte)255, 16 * 16 * 4).ToArray(), 16 * 4);
        var redacted = DocumentRenderer.Render(testSource, new Document([new Mark("M", [new(0, 0), new(16, 16)], "#FFFF0000", 4), new Mark("R", [new(2, 2), new(12, 12)], "#FFFF0000", 2)]));
        if (redacted.PixelWidth != 16 || redacted.PixelHeight != 16) throw new Exception("native pixel dimensions");
        var bytes = new byte[16 * 16 * 4];
        redacted.CopyPixels(bytes, 64, 0);
        if (bytes[(2 * 16 + 5) * 4 + 2] < 200 || bytes[(2 * 16 + 5) * 4] > 100) throw new Exception("shape rasterization");
        var beautified = DocumentRenderer.Beautify(redacted, new Preferences(Padding: 10));
        if (beautified.PixelWidth != 36 || beautified.PixelHeight != 36) throw new Exception("beautify output size");
        var gradient = DocumentRenderer.Beautify(redacted, new Preferences(Padding: 10, Shadow: 0, Background: "#FFFF0000|#FF0000FF"));
        var corners = new byte[36 * 36 * 4];
        gradient.CopyPixels(corners, 36 * 4, 0);
        if (corners[2] < 230 || corners[0] > 25 || corners[^4] < 230 || corners[^2] > 25)
            throw new Exception("beautify lost the configured gradient endpoints");
        Console.WriteLine("PASS Windows renderer colors native dimensions and beautify size");
        var app = new Application
        {
            ShutdownMode = ShutdownMode.OnExplicitShutdown
        };
        using var studio = new StudioController(false, new StudioTestInput
        {
            Frame = testSource
        });
        var source = BitmapSource.Create(80, 60, 96, 96, PixelFormats.Bgr32, null, new byte[80 * 60 * 4], 80 * 4);
        int calls = 0;
        studio.Edit(source, (bitmap, action) =>
        {
            if (bitmap.PixelWidth != 80 || bitmap.PixelHeight != 60 || action != "apply") throw new Exception("render contract"); calls++;
        });
        var editor = app.Windows.Cast<Window>().Single();
        editor.UpdateLayout();
        var button = Find<Button>(editor).First(b => Equals(b.Content, "Apply"));
        button.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
        button.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
        if (calls != 1) throw new Exception("callback exactly once");
        foreach (var output in new[] { "copy", "save", "pin", "hang", "cancel" })
        {
            int count = 0;
            string? actionSeen = null;
            studio.Edit(source, (bitmap, action) =>
            {
                count++; actionSeen = action;
            });
            var outputWindow = app.Windows.Cast<Window>().Single();
            outputWindow.UpdateLayout();
            var label = new Dictionary<string, string>{
{
"copy","Copy"},{
"save","Save"},{
"pin","Pin"},{
"hang","Hang"},{
"cancel","Cancel"}
}
            [output];
            Find<Button>(outputWindow).Single(b => Equals(b.Content, label)).RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
            if (count != 1 || actionSeen != output) throw new Exception("host output contract " + output);
            Console.WriteLine("PASS host-only output callback " + output);
        }
        int retries = 0;
        studio.EditWithResult(source, (bitmap, action) => { retries++; if (retries == 1) return false; if (retries == 2) throw new System.IO.IOException("host write failed"); return true; });
        var retryEditor = app.Windows.OfType<EditorWindow>().Single(); retryEditor.AddTestMark(new Mark("R", [new(2, 2), new(20, 20)], "#FFFF0000", 2)); retryEditor.UpdateLayout();
        var saveRetry = Find<Button>(retryEditor).Single(b => Equals(b.Content, "Save"));
        saveRetry.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
        if (!retryEditor.IsVisible || retryEditor.TestDocument.Marks.Length != 1) throw new Exception("cancelled save lost edits");
        saveRetry.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
        if (!retryEditor.IsVisible || !retryEditor.TestUndo() || retryEditor.TestDocument.Marks.Length != 0) throw new Exception("failed save lost undo stack");
        saveRetry.RaiseEvent(new RoutedEventArgs(Button.ClickEvent)); saveRetry.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
        if (retries != 3 || retryEditor.IsVisible) throw new Exception("retry success or duplicate output");
        foreach (var boardKey in new[] { "whiteboard", "draw" }) foreach (var action in new[] { "pin", "hang", "save", "copy" })
        {
            int hostCalls = 0; EditorWindow? boardEditor = null;
            studio.BoardOutput = (bitmap, outputAction) => { hostCalls++; if (outputAction != action) throw new Exception("wrong board action"); boardEditor!.Close(); var nested = Find<Button>(boardEditor).Single(b => Equals(b.Content, "Copy")); nested.RaiseEvent(new RoutedEventArgs(Button.ClickEvent)); return hostCalls > 1; };
            studio.Toggle(boardKey); boardEditor = app.Windows.OfType<EditorWindow>().Single(); boardEditor.UpdateLayout();
            var label = new Dictionary<string, string> { { "pin", "Pin" }, { "hang", "Hang" }, { "save", "Save" }, { "copy", "Copy" } }[action]; var outputButton = Find<Button>(boardEditor).Single(b => Equals(b.Content, label));
            outputButton.RaiseEvent(new RoutedEventArgs(Button.ClickEvent)); if (!boardEditor.IsVisible || hostCalls != 1) throw new Exception("board host rejection or reentrancy");
            outputButton.RaiseEvent(new RoutedEventArgs(Button.ClickEvent)); outputButton.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
            if (boardEditor.IsVisible || hostCalls != 2 || studio.IsActive(boardKey)) throw new Exception("board host success lifecycle");
        }
        studio.BoardOutput = null;
        int standaloneCalls = 0;
        var standaloneBoard = new EditorWindow(source, (_, _) => { standaloneCalls++; }, false, () => new Preferences(), true, false, true);
        standaloneBoard.Show(); standaloneBoard.UpdateLayout();
        foreach (var label in new[] { "Pin", "Hang" }) Find<Button>(standaloneBoard).Single(b => Equals(b.Content, label)).RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
        if (!standaloneBoard.IsVisible || standaloneCalls != 0) throw new Exception("standalone pin or hang pretended success");
        standaloneBoard.Close(); if (standaloneCalls != 1) throw new Exception("standalone cancellation");
        int cancellations = 0; studio.EditWithResult(source, (_, action) => { if (action == "cancel") cancellations++; return false; }); var cancelled = app.Windows.OfType<EditorWindow>().Single(); cancelled.Close(); if (cancellations != 1) throw new Exception("close cancellation count");
        Console.WriteLine("PASS host output routing retries reentrancy close protection and undo retention");
        for (int cycle = 0; cycle < 12; cycle++)
        {
            foreach (var key in new[] { "whiteboard", "draw" })
            {
                studio.Toggle(key);
                var current = app.Windows.OfType<EditorWindow>().Single();
                current.UpdateLayout();
                ValidateTree(current);
                current.AddTestMark(new Mark("L", [new(1, 1), new(30, 20)], "#FFFF0000", 3));
                int exports = 0;
                studio.BoardOutput = (bitmap, action) =>
                {
                    if (action != "apply" || bitmap.PixelWidth != 320 || bitmap.PixelHeight != 200) throw new Exception("cycle output contract");
                    exports++; return true;
                };
                Find<Button>(current).Single(b => Equals(b.Content, "Apply")).RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
                if (exports != 1 || studio.IsActive(key) || app.Windows.OfType<EditorWindow>().Any()) throw new Exception("cycle window retained");
            }
            studio.Toggle("whiteboard"); studio.Toggle("draw");
            var simultaneous = app.Windows.OfType<EditorWindow>().ToArray();
            if (simultaneous.Length != 2 || simultaneous.Any(w => !w.IsVisible)) throw new Exception("simultaneous board visibility");
            foreach (var window in simultaneous) { ValidateTree(window); window.Hide(); }
            // Hidden windows have no keyboard focus; exercise the host Esc path.
            studio.BoardOutput = (_, action) => action == "cancel";
            if (!studio.DismissTop() || studio.IsActive("draw") || !studio.IsActive("whiteboard")) throw new Exception("draw layer close");
            if (!studio.DismissTop() || studio.IsActive("whiteboard") || app.Windows.OfType<EditorWindow>().Any()) throw new Exception("board layer close");
            studio.BoardOutput = null;
        }
        Console.WriteLine("PASS repeated board/draw construction, unique parent trees, edit/output and layered cleanup");
        var failures = new List<Exception>();
        void CheckCase(string name, Action run)
        {
            var before = app.Windows.Cast<Window>().ToHashSet();
            try { run(); Console.WriteLine("PASS case=" + name); }
            catch (Exception ex) { Console.WriteLine($"FAIL case={name} type={ex.GetType().Name} detail={ex.Message}"); failures.Add(new Exception(name, ex)); }
            finally { foreach (var window in app.Windows.Cast<Window>().Where(w => !before.Contains(w)).ToArray()) window.Close(); }
        }
        CheckCase("gradient and independent text rendering", () =>
        {
            var transparent = CanvasBitmap.Create(100, 60, "Transparent", "none"); var doc = new Document([new Mark("L", [new(5, 30), new(95, 30)], StrokeStyles.Gradients[0], 10)]);
            var rendered = DocumentRenderer.Render(transparent, doc); var pixels = new byte[100 * 60 * 4]; rendered.CopyPixels(pixels, 400, 0);
            if (pixels[(30 * 100 + 10) * 4 + 1] == pixels[(30 * 100 + 90) * 4 + 1]) throw new Exception("gradient endpoints are identical");
            studio.Toggle("draw"); var drawing = app.Windows.OfType<EditorWindow>().Single(); drawing.TestHeldModifier(true, false, true); if (!drawing.TemporaryPass) throw new Exception("held pass not applied"); drawing.TestHeldModifier(false, false, true); if (drawing.TemporaryPass) throw new Exception("held pass survives focus loss"); drawing.TestHeldModifier(true, false, true); drawing.TestHeldModifier(true, false, false); if (drawing.TemporaryPass) throw new Exception("held pass survives release"); studio.Toggle("draw");
        });
        CheckCase("desktop input surface and text commit", () =>
        {
            studio.Toggle("draw");
            var drawing = app.Windows.OfType<EditorWindow>().Single();
            drawing.UpdateLayout();
            if (drawing.Background is not SolidColorBrush { Color.A: 1 })
                throw new Exception("desktop window must receive mouse input even over blank pixels");
            var image = (BitmapSource)Find<Image>(drawing).Single().Source;
            var pixel = new byte[4];
            image.CopyPixels(new Int32Rect(0, 0, 1, 1), pixel, 4, 0);
            if (pixel[3] != 0) throw new Exception("desktop hit surface leaked into the document");
            var text = Find<TextBox>(drawing).Single();
            text.Visibility = Visibility.Visible;
            text.Text = "first\nsecond";
            var enter = new KeyEventArgs(Keyboard.PrimaryDevice, PresentationSource.FromVisual(drawing), 0, Key.Enter)
                { RoutedEvent = Keyboard.PreviewKeyDownEvent };
            text.RaiseEvent(enter);
            if (!enter.Handled || text.IsVisible || drawing.TestDocument.Marks.Single().Text != "first\nsecond")
                throw new Exception("Enter must commit the complete text before TextBox inserts another newline");
            studio.Toggle("draw");
        });
        CheckCase("presentation commands", () =>
        {
            if (studio.TryExecutePresentationCommand("sizeUp")) throw new Exception("size consumed without effect");
            studio.Toggle("magnifier"); var lens = app.Windows.OfType<PresentationWindow>().Single(); lens.UpdateLayout(); var before = lens.TestTick();
            if (!studio.TryExecutePresentationCommand("sizeUp")) throw new Exception("lens size not consumed"); var after = lens.TestTick();
            var first = new byte[before.PixelWidth * before.PixelHeight * 4]; var second = new byte[first.Length]; before.CopyPixels(first, before.PixelWidth * 4, 0); after.CopyPixels(second, after.PixelWidth * 4, 0);
            if (first.SequenceEqual(second)) throw new Exception("lens size did not change controlled raster"); studio.Toggle("magnifier");
            studio.Toggle("draw"); var drawing = app.Windows.OfType<EditorWindow>().Single(); drawing.UpdateLayout();
            var arguments = Environment.GetCommandLineArgs(); int renderIndex = Array.IndexOf(arguments, "--render-dir");
            if (renderIndex >= 0 && renderIndex + 1 < arguments.Length) { var dir = arguments[renderIndex + 1]; System.IO.Directory.CreateDirectory(dir); var frame = new RenderTargetBitmap((int)drawing.ActualWidth, (int)drawing.ActualHeight, 96, 96, PixelFormats.Pbgra32); frame.Render(drawing); var encoder = new PngBitmapEncoder(); encoder.Frames.Add(BitmapFrame.Create(frame)); AtomicFiles.Write(System.IO.Path.Combine(dir, "studio-owned-drawing.png"), stream => encoder.Save(stream)); }
            drawing.AddTestMark(new Mark("L", [new(1, 1), new(30, 30)], "#FFFF0000", 3));
            if (!studio.TryExecutePresentationCommand("toggleControls") || drawing.ControlsVisible) throw new Exception("controls not hidden");
            if (!studio.TryExecutePresentationCommand("togglePassthrough") || !drawing.Passthrough) throw new Exception("passthrough not enabled");
            if (!studio.TryExecutePresentationCommand("togglePassthrough") || drawing.Passthrough) throw new Exception("passthrough not restored");
            if (!studio.TryExecutePresentationCommand("toggleControls") || !drawing.ControlsVisible || drawing.TestDocument.Marks.Length != 1) throw new Exception("controls or content not restored");
            if (!studio.TryExecutePresentationCommand("sizeUp")) throw new Exception("drawing size not consumed");
            studio.Toggle("draw"); if (app.Windows.Cast<Window>().Any()) throw new Exception("command recovery window leaked");
        });
        CheckCase("dynamic whiteboard", () =>
        {
            int boardCallbacks = 0; string? actualAction = null; int actualWidth = 0, actualHeight = 0;
            var board = new EditorWindow(source, (bitmap, action) => { boardCallbacks++; actualAction = action; actualWidth = bitmap.PixelWidth; actualHeight = bitmap.PixelHeight; return true; }, false, () => new Preferences(), true, false, true);
            board.Show(); board.UpdateLayout();
            var dimensions = Find<TextBox>(board).Single(box => Equals(box.ToolTip, "Canvas pixels W×H")); dimensions.Text = "96×72";
            Find<Button>(board).Single(b => Equals(b.Content, "Resize canvas")).RaiseEvent(new RoutedEventArgs(Button.ClickEvent)); board.UpdateLayout();
            // Exercise a second resize and a background event: all handlers must update the rendered field.
            dimensions.Text = "120×90"; Find<Button>(board).Single(b => Equals(b.Content, "Resize canvas")).RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
            var background = Find<ComboBox>(board).Single(box => Equals(box.ToolTip, "Background")); background.SelectedIndex = 1;
            dimensions.Text = "96×72"; Find<Button>(board).Single(b => Equals(b.Content, "Resize canvas")).RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
            Find<Button>(board).Single(b => Equals(b.Content, "Apply")).RaiseEvent(new RoutedEventArgs(Button.ClickEvent));
            if (boardCallbacks != 1 || actualAction != "apply" || actualWidth != 96 || actualHeight != 72 || board.IsVisible)
                throw new Exception($"expected callbacks=1 action=apply size=96x72 closed=true; actual callbacks={boardCallbacks} action={actualAction ?? "none"} size={actualWidth}x{actualHeight} closed={!board.IsVisible}");
        });
        foreach (var key in EffectOrder.Keys)
        {
            CheckCase("toggle " + key, () =>
            {
                studio.Toggle(key);
                if (!studio.IsActive(key)) throw new Exception("toggle on " + key);
                foreach (Window window in app.Windows)
                {
                    window.UpdateLayout();
                    if (window is PresentationWindow presentation) presentation.TestTick();
                }
                studio.Toggle(key);
                if (studio.IsActive(key)) throw new Exception("toggle off " + key);
                Console.WriteLine("PASS Windows toggle " + key);
            });
        }
        CheckCase("queued display change after overlay closure", () =>
        {
            var input = new StudioTestInput { Frame = testSource };
            var overlay = new PresentationWindow("highlight", new Preferences(), false, input);
            overlay.Show();
            input.Width += 10;
            overlay.QueuePosition().Wait(TimeSpan.FromSeconds(1));
            if (overlay.Width != input.Width) throw new Exception("live overlay did not reposition");
            var pending = overlay.QueuePosition();
            overlay.Close();
            var closedWidth = overlay.Width;
            input.Width += 10;
            if (pending.Wait(TimeSpan.FromSeconds(1)) != System.Windows.Threading.DispatcherOperationStatus.Completed ||
                overlay.Width != closedWidth)
                throw new Exception("queued display change touched a closed overlay");
        });
        CheckCase("injected magnifier and suspension", () =>
        {
            var injected = new StudioTestInput
            {
                Frame = testSource,
                Shortcut = "Ctrl+F1"
            };
            using (var isolated = new StudioController(false, injected))
            {
                isolated.Toggle("magnifier");
                var lens = app.Windows.OfType<PresentationWindow>().Single();
                lens.UpdateLayout();
                var controlled = lens.TestTick();
                var controlledPixels = new byte[controlled.PixelWidth * controlled.PixelHeight * 4];
                controlled.CopyPixels(controlledPixels, controlled.PixelWidth * 4, 0);
                if (!controlledPixels.Any(value => value != 0)) throw new Exception("controlled magnifier raster is empty");
                if (injected.FramesDrawn < 1) throw new Exception("controlled magnifier draw");
                using (var suspend = isolated.SuspendForCapture())
                {
                    using (var nested = isolated.SuspendForCapture())
                    {
                        if (lens.IsVisible) throw new Exception("capture suspension visibility");
                    }
                    if (lens.IsVisible) throw new Exception("nested restore early");
                }
                if (!lens.IsVisible) throw new Exception("capture resume");
                isolated.Toggle("magnifier");
                isolated.Toggle("keystrokes");
                var keys = app.Windows.OfType<PresentationWindow>().Single();
                keys.UpdateLayout();
                keys.TestTick();
                isolated.Toggle("keystrokes");
                Console.WriteLine("PASS injected magnifier draw capture nesting and keystrokes; no real sampling");
            }
        });
        CheckCase("layered dismissal", () =>
        {
            studio.Toggle("highlight");
            studio.Toggle("spotlight");
            studio.Toggle("magnifier");
            studio.Toggle("guide");
            foreach (var key in new[] { "guide", "magnifier", "spotlight", "highlight" })
            {
                if (!studio.DismissTop() || studio.IsActive(key)) throw new Exception("layer close " + key);
            }
        });
        studio.Dispose();
        app.Shutdown();
        if (failures.Count > 0) throw new AggregateException("Windows STA independent failures", failures);
        Console.WriteLine("PASS Windows STA controls render callbacks and layer close");
    }
    static void ValidateTree(DependencyObject root)
    {
        var seen = new HashSet<DependencyObject>();
        void Visit(DependencyObject node)
        {
            if (!seen.Add(node)) throw new Exception("duplicate visual attachment");
            for (int i = 0; i < VisualTreeHelper.GetChildrenCount(node); i++)
            {
                var child = VisualTreeHelper.GetChild(node, i);
                if (!ReferenceEquals(VisualTreeHelper.GetParent(child), node)) throw new Exception("incorrect visual parent");
                Visit(child);
            }
        }
        Visit(root);
    }
    static IEnumerable<T> Find<T>(DependencyObject root) where T : DependencyObject
    {
        for (int i = 0; i < VisualTreeHelper.GetChildrenCount(root); i++)
        {
            var child = VisualTreeHelper.GetChild(root, i);
            if (child is T value) yield return value;
            foreach (var nested in Find<T>(child)) yield return nested;
        }
    }
}
#endif
