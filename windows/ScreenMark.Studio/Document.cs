namespace ScreenMark.Studio;

public readonly record struct PixelPoint(double X, double Y);
public sealed record Mark(string Tool, PixelPoint[] Points, string Color, double Width, string Text = "", double FontSize = 0)
{
    public Mark Transform(double dx, double dy, double sx = 1, double sy = 1)
    {
        var a = Points[0];
        return this with
        {
            FontSize = FontSize * (sx + sy) / 2,
            Width = Tool is "T" or "N" ? Width * (sx + sy) / 2 : Width,
            Points = Points.Select(p => new PixelPoint(a.X + (p.X - a.X) * sx + dx, a.Y + (p.Y - a.Y) * sy + dy)).ToArray()
        };
    }
    public bool Hit(PixelPoint p)
    {
        var minX = Points.Min(q => q.X) - Width - 8;
        var maxX = Points.Max(q => q.X) + Width + 8;
        var minY = Points.Min(q => q.Y) - Width - 8;
        var maxY = Points.Max(q => q.Y) + Width + 8;
        return p.X >= minX && p.X <= maxX && p.Y >= minY && p.Y <= maxY;
    }
}
public sealed record Document(Mark[] Marks)
{
    public Document Add(Mark mark) => new([.. Marks, mark]);
    public Document Replace(int index, Mark mark) => new(Marks.Select((m, i) => i == index ? mark : m).ToArray());
    public Document Remove(int index) => new(Marks.Where((_, i) => i != index).ToArray());
}
public static class PrivacyPixels
{
    // BGRA buffer is replaced in-place. No unredacted layer is returned.
    public static void Apply(byte[] pixels, int width, int height, int x, int y, int w, int h, bool blur, int strength = 12)
    {
        if (width <= 0 || height <= 0 || pixels.Length != checked(width * height * 4)) throw new ArgumentException("Invalid image buffer");
        int x0 = Math.Clamp(x, 0, width), y0 = Math.Clamp(y, 0, height), x1 = Math.Clamp(x + w, 0, width), y1 = Math.Clamp(y + h, 0, height);
        if (x1 <= x0 || y1 <= y0) return;
        strength = Math.Clamp(strength, 2, 64);
        var source = (byte[])pixels.Clone();
        if (!blur)
        {
            for (int by = y0; by < y1; by += strength) for (int bx = x0; bx < x1; bx += strength)
            {
                int right = Math.Min(x1, bx + strength), bottom = Math.Min(y1, by + strength);
                long[] sums = new long[4];
                for (int yy = by; yy < bottom; yy++) for (int xx = bx; xx < right; xx++) for (int c = 0; c < 4; c++) sums[c] += source[(yy * width + xx) * 4 + c];
                int count = (right - bx) * (bottom - by);
                for (int yy = by; yy < bottom; yy++) for (int xx = bx; xx < right; xx++) for (int c = 0; c < 4; c++) pixels[(yy * width + xx) * 4 + c] = (byte)(sums[c] / count);
            }
            return;
        }
        // Separable Gaussian kernel, bounded to the selected region.
        double sigma = strength / 3.0;
        double[] weights = Enumerable.Range(-strength, strength * 2 + 1).Select(i => Math.Exp(-i * i / (2 * sigma * sigma))).ToArray();
        var horizontal = new byte[pixels.Length];
        for (int pass = 0; pass < 2; pass++) for (int py = y0; py < y1; py++) for (int px = x0; px < x1; px++) for (int c = 0; c < 4; c++)
        {
            double sum = 0, total = 0;
            for (int d = -strength; d <= strength; d++)
            {
                int xx = pass == 0 ? px + d : px, yy = pass == 0 ? py : py + d;
                if (xx < x0 || xx >= x1 || yy < y0 || yy >= y1) continue;
                double weight = weights[d + strength];
                total += weight;
                sum += (pass == 0 ? source : horizontal)[(yy * width + xx) * 4 + c] * weight;
            }
            if (pass == 0) horizontal[(py * width + px) * 4 + c] = (byte)(sum / total);
            else pixels[(py * width + px) * 4 + c] = (byte)(sum / total);
        }
    }
}
public sealed record Preferences(double Width = 4, string Color = "#FFFF4500", double Padding = 48, double Radius = 16, double Shadow = .32, string Background = "#FF4854A8", double Magnification = 2, double SpotlightRadius = 140, double LensSize = 360, double CursorSize = 50, bool ShowControls = true, double HighlighterWidth = 22, double TextFontSize = 28, string PassthroughModifier = "disabled")
{
    public Preferences Validate() => this with
    {
        HighlighterWidth = double.IsFinite(HighlighterWidth) ? Math.Clamp(HighlighterWidth, 8, 64) : 22,
        TextFontSize = double.IsFinite(TextFontSize) ? Math.Clamp(TextFontSize, 14, 72) : 28,
        PassthroughModifier = PassthroughModifier == "shift" ? "shift" : "disabled",
        LensSize = double.IsFinite(LensSize) ? Math.Clamp(LensSize, 120, 520) : 360,
        CursorSize = double.IsFinite(CursorSize) ? Math.Clamp(CursorSize, 24, 180) : 50,
        Width = double.IsFinite(Width) ? Math.Clamp(Width, 1, 64) : 4,
        Padding = double.IsFinite(Padding) ? Math.Clamp(Padding, 0, 300) : 48,
        Radius = double.IsFinite(Radius) ? Math.Clamp(Radius, 0, 150) : 16,
        Shadow = double.IsFinite(Shadow) ? Math.Clamp(Shadow, 0, 1) : .32,
        Magnification = double.IsFinite(Magnification) ? Math.Clamp(Magnification, 1, 8) : 2,
        SpotlightRadius = double.IsFinite(SpotlightRadius) ? Math.Clamp(SpotlightRadius, 30, 500) : 140
    };
}
public static class EffectOrder
{
    public static readonly string[] Keys = ["guide", "keystrokes", "magnifier", "spotlight", "highlight", "laser", "draw", "whiteboard"];
    public static string? Top(IEnumerable<string> keys) => Keys.FirstOrDefault(keys.Contains);
}
