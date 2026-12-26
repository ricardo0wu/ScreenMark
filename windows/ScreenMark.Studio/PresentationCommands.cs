using System.Drawing;
namespace ScreenMark.Studio;

public static class PresentationCommands
{
    internal static Point RecoveryLocation(Rectangle current, Rectangle work, Rectangle? toolbar)
    {
        // All bounds are physical screen pixels, including the non-client window frame.
        int right = Math.Max(work.Left, work.Right - current.Width);
        int bottom = Math.Max(work.Top, work.Bottom - current.Height);
        var position = current.Location;
        foreach (int gap in new[] { 12, 0 })
        {
            int dx = Math.Min(gap, (right - work.Left) / 2);
            int dy = Math.Min(gap, (bottom - work.Top) / 2);
            position = new(Math.Clamp(current.X, work.Left + dx, right - dx),
                Math.Clamp(current.Y, work.Top + dy, bottom - dy));
            if (toolbar is not { } bar || !bar.IntersectsWith(work)) return position;
            bar.Inflate(gap, gap);
            if (!bar.IntersectsWith(new Rectangle(position, current.Size))) return position;
            if (bar.Bottom <= bottom - dy) return new(position.X, bar.Bottom);
            if (bar.Top - current.Height >= work.Top + dy) return new(position.X, bar.Top - current.Height);
            if (bar.Right <= right - dx) return new(bar.Right, position.Y);
            if (bar.Left - current.Width >= work.Left + dx) return new(bar.Left - current.Width, position.Y);
        }
        return position;
    }

    public static Preferences Resize(Preferences p, string effect, bool increase)
    {
        double delta = increase ? 16 : -16;
        return effect switch
        {
            "magnifier" => p with { LensSize = Math.Clamp(p.LensSize + delta * 1.5, 120, 520) },
            "spotlight" => p with { SpotlightRadius = Math.Clamp(p.SpotlightRadius + delta, 50, 420) },
            "highlight" => p with { CursorSize = Math.Clamp(p.CursorSize + delta * .5, 24, 180) },
            _ => p with { Width = Math.Clamp(p.Width + (increase ? 1 : -1), 1.5, 28), HighlighterWidth = Math.Clamp(p.HighlighterWidth + (increase ? 3 : -3), 8, 64), TextFontSize = Math.Clamp(p.TextFontSize + (increase ? 3 : -3), 14, 72) }
        };
    }
}
