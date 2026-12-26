using System.Drawing;
using ScreenMark.Studio;
internal static class Program
{
    static void Assert(bool ok, string label)
    {
        if (!ok) throw new Exception(label);
        Console.WriteLine("PASS " + label);
    }
    [STAThread]
    static void Main()
    {
        var style = StrokeStyles.Gradients[0]; Assert(StrokeStyles.Next(style) != style && StrokeStyles.Gradients.Length == 8, "Mac gradient palettes");
        var styled = new Mark("T", [new(2, 3)], style, 4, "owned", 32); var stylesHistory = new History<Document>(new Document([])); stylesHistory.Set(stylesHistory.Current.Add(styled)); stylesHistory.Undo(); stylesHistory.Redo(); Assert(stylesHistory.Current.Marks[0] == styled, "gradient text survives history");
        var stylePrefs = new Preferences(Color: style, HighlighterWidth: 33, TextFontSize: 42, PassthroughModifier: "shift"); Assert(System.Text.Json.JsonSerializer.Deserialize<Preferences>(System.Text.Json.JsonSerializer.Serialize(stylePrefs)) == stylePrefs, "style preferences persist roundtrip");
        var held = new HeldPassthrough(); Assert(held.Update(true, false, true) && !held.Update(false, false, true) && !held.Update(true, true, true) && !held.Update(true, false, false), "held modifier focus text release safety");
        Assert(held.Update(true, false, true) && held.KeepPassingClick(false, true, false, 0) && held.KeepPassingClick(false, true, true, 120),
            "focus transfer during a held click keeps the receiving window exposed");
        Assert(held.KeepPassingClick(false, false, true, 150) && held.KeepPassingClick(false, false, true, 254),
            "the receiver can validate its click during a 104 ms captured mouse-up");
        Assert(!held.KeepPassingClick(false, false, false, 255) && !held.KeepPassingClick(false, true, true, 256),
            "capture release restores drawing and a later click cannot re-enable passthrough");
        Assert(held.Update(true, false, true) && !held.KeepPassingClick(false, false, false, 260),
            "focus loss without a pressed button or capture restores drawing immediately");
        Assert(held.Update(true, false, true) && held.KeepPassingClick(false, true, false, 270)
            && held.KeepPassingClick(false, false, true, 300) && held.KeepPassingClick(false, false, true, 449)
            && !held.KeepPassingClick(false, false, true, 450),
            "a stuck receiver cannot extend the capture deadline");
        Assert(held.Update(true, false, true) && held.KeepPassingClick(false, true, false, 460)
            && held.KeepPassingClick(false, false, true, 470) && !held.KeepPassingClick(false, true, true, 480),
            "a second press cannot restart the wait after release");
        Assert(held.Update(true, false, true) && !held.KeepPassingClick(false, false, false, 500) && !held.KeepPassingClick(false, true, false, 510),
            "mouse release restores drawing and a later click cannot re-enable passthrough");
        Assert(held.Update(true, false, true) && !held.KeepPassingClick(true, true, true, 550),
            "locked passthrough does not depend on temporary focus state");
        Assert(PresentationCommands.Resize(new Preferences(LensSize: 510), "magnifier", true).LensSize == 520, "lens size clamp");
        Assert(PresentationCommands.Resize(new Preferences(SpotlightRadius: 55), "spotlight", false).SpotlightRadius == 50, "spotlight size clamp");
        Assert(PresentationCommands.Resize(new Preferences(CursorSize: 24), "highlight", false).CursorSize == 24, "cursor size clamp");
        Assert(PresentationCommands.Resize(new Preferences(Width: 4), "draw", true).Width == 5, "drawing size step");
        CheckRecoveryPlacement();
        var attempt = new OutputAttempt(); int executions = 0;
        Assert(!attempt.Run("save", () => { executions++; Assert(!attempt.Run("copy", () => true), "output blocks nested action"); return false; }), "cancelled output remains retryable");
        Assert(!attempt.Done && !attempt.Busy, "cancelled output preserves state");
        try { attempt.Run("save", () => throw new System.IO.IOException("simulated")); } catch (System.IO.IOException) { }
        Assert(!attempt.Done && !attempt.Busy, "failed output releases guard");
        Assert(attempt.Run("save", () => { executions++; return true; }) && executions == 2, "retry can succeed");
        Assert(!attempt.Run("save", () => throw new Exception("duplicate")), "successful output cannot repeat");
        var cancellation = new OutputAttempt(); Assert(cancellation.Run("cancel", () => false) && cancellation.Done, "explicit cancellation completes once");
        int transitions = 0;
        var gate = new CaptureGate(_ => transitions++);
        var outer = gate.Enter();
        var inner = gate.Enter();
        outer.Dispose();
        outer.Dispose();
        Assert(gate.Suspended && transitions == 1, "nested capture stays suspended and lease is idempotent");
        inner.Dispose();
        Assert(!gate.Suspended && transitions == 2, "last capture lease restores");
        Assert(ShortcutPolicy.Label(0x41, true, false, false) == null, "printable shortcut rejected");
        Assert(ShortcutPolicy.Label(0x70, true, true, false) == "Ctrl+Alt+F1", "allowed function shortcut");
        var h = new History<Document>(new([]));
        var mark = new Mark("R", [new(-50, -20), new(40, 80)], "#FFFF0000", 4);
        h.Set(h.Current.Add(mark));
        Assert(h.Current.Marks.Length == 1, "document add");
        Assert(h.Undo() && h.Current.Marks.Length == 0, "document undo");
        Assert(h.Redo(), "document redo");
        h.Undo();
        h.Set(new Document([]));
        Assert(!h.Redo(), "history branch invalidation");
        var moved = mark.Transform(10, 15, 2, 3);
        Assert(moved.Points[0] == new PixelPoint(-40, -5) && moved.Points[1] == new PixelPoint(140, 295), "negative coordinate transform and resize");
        Assert(mark.Hit(new(0, 0)) && !mark.Hit(new(200, 200)), "selection bounds");
        var pixels = new byte[8 * 8 * 4];
        for (int i = 0; i < 64; i++)
        {
            pixels[i * 4] = (byte)(i * 3);
            pixels[i * 4 + 3] = 255;
        }
        var original = (byte[])pixels.Clone();
        PrivacyPixels.Apply(pixels, 8, 8, 2, 2, 4, 4, false, 4);
        Assert(pixels[(2 * 8 + 2) * 4] == pixels[(5 * 8 + 5) * 4], "mosaic replaces region with averaged pixels");
        Assert(pixels[0] == original[0], "privacy preserves outside region");
        var gaussian = (byte[])original.Clone();
        gaussian[(4 * 8 + 4) * 4] = 255;
        PrivacyPixels.Apply(gaussian, 8, 8, 2, 2, 4, 4, true, 3);
        Assert(gaussian[(4 * 8 + 4) * 4] < 255, "Gaussian blurs impulse");
        PrivacyPixels.Apply(gaussian, 8, 8, -100, -100, 2, 2, true);
        Assert(gaussian[0] == original[0], "privacy clipping");
        Assert(EffectOrder.Top(new[] { "highlight", "guide", "magnifier" }) == "guide", "guide closes first");
        Assert(EffectOrder.Top(new[] { "highlight", "spotlight", "magnifier" }) == "magnifier", "magnifier priority");
        Assert(EffectOrder.Top(new[] { "highlight", "laser" }) == "highlight", "highlight before laser");
        Assert(EffectOrder.Top([]) == null, "empty layer state");
        var prefs = new Preferences(Width: 100, Padding: -1, Magnification: 20).Validate();
        Assert(prefs.Width == 64 && prefs.Padding == 0 && prefs.Magnification == 8, "preference range validation");
        var json = System.Text.Json.JsonSerializer.Serialize(prefs);
        Assert(System.Text.Json.JsonSerializer.Deserialize<Preferences>(json) == prefs, "preferences roundtrip");
        var path = System.IO.Path.Combine(System.IO.Path.GetTempPath(), Guid.NewGuid() + ".txt");
        try
        {
            System.IO.File.WriteAllText(path, "original");
            try
            {
                AtomicFiles.Write(path, s =>
                {
                    s.WriteByte(1); throw new System.IO.IOException("simulated");
                });
            }
            catch (System.IO.IOException)
            {
            }
            Assert(System.IO.File.ReadAllText(path) == "original", "failed save protects existing file");
            AtomicFiles.Write(path, s =>
            {
                using var writer = new System.IO.StreamWriter(s, leaveOpen: true); writer.Write("new");
            });
            Assert(System.IO.File.ReadAllText(path) == "new", "atomic save replacement");
        }
        finally
        {
            System.IO.File.Delete(path);
        }
#if WINDOWS_TESTS
        WindowsChecks.Run();
#endif
    }
    static void CheckRecoveryPlacement()
    {
        // Physical HWND rectangles observed at 200% DPI, with the taskbar below y=1802.
        var work = new Rectangle(0, 0, 3024, 1802);
        var toolbar = Rectangle.FromLTRB(80, 80, 1522, 180);
        var controls = Rectangle.FromLTRB(49, 49, 629, 219);
        Rectangle Place(Rectangle current, Rectangle area, Rectangle? bar) =>
            new(PresentationCommands.RecoveryLocation(current, area, bar), current.Size);
        var placed = Place(controls, work, toolbar);
        Assert(toolbar.Contains(154, 154) && placed.Top > toolbar.Bottom && work.Contains(placed),
            "200% DPI Restore input clears the entire default toolbar");
        Assert(Place(placed, work, toolbar) == placed && Place(controls, work, null) == controls,
            "safe recovery positions survive repeat shows and a hidden toolbar");
        var bottomBar = Rectangle.FromLTRB(94, 1670, 1536, 1770);
        Assert(Place(controls, work, bottomBar) == controls,
            "a toolbar already parked along the bottom leaves recovery in place");
        var above = Place(new Rectangle(100, 1650, 580, 170), work, bottomBar);
        Assert(above.Bottom < bottomBar.Top && work.Contains(above), "recovery avoids taskbar and low toolbar");
        var leftMonitor = new Rectangle(-1920, -300, 1920, 1080);
        var sideBar = new Rectangle(-1920, -300, 300, 1080);
        var beside = Place(new Rectangle(-2000, -350, 580, 170), leftMonitor, sideBar);
        Assert(beside.Left > sideBar.Right && beside.Top > leftMonitor.Top && leftMonitor.Contains(beside),
            "recovery stays on a negative-coordinate monitor and clears a tall toolbar");
        var narrow = new Rectangle(0, 0, 580, 270);
        Assert(Place(controls, narrow, new Rectangle(0, 0, 580, 100)) == new Rectangle(0, 100, 580, 170),
            "tight work area drops padding before allowing overlap");
    }
}
