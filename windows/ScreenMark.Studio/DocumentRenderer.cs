using System.Globalization;
using System.Windows;
using System.Windows.Media;
using System.Windows.Media.Imaging;
namespace ScreenMark.Studio;

internal static class DocumentRenderer
{
    internal static Brush Brush(string color)
    {
        var stops = color.Split('|');
        return stops.Length == 2 ? new LinearGradientBrush((Color)ColorConverter.ConvertFromString(stops[0]), (Color)ColorConverter.ConvertFromString(stops[1]), 45) : new SolidColorBrush((Color)ColorConverter.ConvertFromString(color));
    }
    internal static BitmapSource Render(BitmapSource source, Document document, bool annotationsOnly = false)
    {
        int width = source.PixelWidth, height = source.PixelHeight;
        var converted = new FormatConvertedBitmap(source, PixelFormats.Bgra32, null, 0);
        byte[] pixels = new byte[width * height * 4];
        converted.CopyPixels(pixels, width * 4, 0);
        // Process all privacy operations before painting vector marks; final result contains only flattened pixels.
        foreach (var m in document.Marks.Where(m => m.Tool is "M" or "B"))
        {
            var a = m.Points[0];
            var b = m.Points[^1];
            PrivacyPixels.Apply(pixels, width, height, (int)Math.Min(a.X, b.X), (int)Math.Min(a.Y, b.Y), (int)Math.Abs(b.X - a.X), (int)Math.Abs(b.Y - a.Y), m.Tool == "B", (int)Math.Max(4, m.Width * 3));
        }
        var flat = BitmapSource.Create(width, height, 96, 96, PixelFormats.Bgra32, null, pixels, width * 4);
        var visual = new DrawingVisual();
        using (var dc = visual.RenderOpen())
        {
            if (!annotationsOnly) dc.DrawImage(flat, new Rect(0, 0, width, height));
            else foreach (var mask in document.Marks.Where(m => m.Tool is "M" or "B"))
            {
                var a = mask.Points[0];
                var b = mask.Points[^1];
                dc.PushClip(new RectangleGeometry(new Rect(new Point(a.X, a.Y), new Point(b.X, b.Y))));
                dc.DrawImage(flat, new Rect(0, 0, width, height));
                dc.Pop();
            }
            foreach (var m in document.Marks.Where(m => m.Tool is not ("M" or "B"))) Draw(dc, m);
        }
        var result = new RenderTargetBitmap(width, height, 96, 96, PixelFormats.Pbgra32);
        result.Render(visual);
        result.Freeze();
        return result;
    }
    internal static void Draw(DrawingContext dc, Mark m)
    {
        if (m.Points.Length == 0) return;
        Point P(PixelPoint p) => new(p.X, p.Y);
        var a = P(m.Points[0]);
        var b = P(m.Points[^1]);
        var brush = Brush(m.Color);
        if (brush is LinearGradientBrush gradient) { gradient.MappingMode = BrushMappingMode.Absolute; gradient.StartPoint = new Point(m.Points.Min(p => p.X), m.Points.Min(p => p.Y)); gradient.EndPoint = new Point(m.Points.Max(p => p.X) + 1, m.Points.Max(p => p.Y) + 1); }
        var pen = new Pen(brush, m.Width)
        {
            StartLineCap = PenLineCap.Round,
            EndLineCap = PenLineCap.Round
        };
        var rect = new Rect(a, b);
        dc.PushOpacity(m.Tool == "H" ? .4 : 1);
        switch (m.Tool)
        {
            case "R":
                dc.DrawRectangle(null, pen, rect);
                break;
            case "C":
                dc.DrawEllipse(null, pen, new Point(rect.X + rect.Width / 2, rect.Y + rect.Height / 2), rect.Width / 2, rect.Height / 2);
                break;
            case "L":
            case "A":
                dc.DrawLine(pen, a, b);
                if (m.Tool == "A")
                {
                    double angle = Math.Atan2(b.Y - a.Y, b.X - a.X), size = Math.Max(12, m.Width * 4);
                    dc.DrawLine(pen, b, new Point(b.X - size * Math.Cos(angle - .5), b.Y - size * Math.Sin(angle - .5)));
                    dc.DrawLine(pen, b, new Point(b.X - size * Math.Cos(angle + .5), b.Y - size * Math.Sin(angle + .5)));
                }
                break;
            case "T":
            case "N":
                if (m.Tool == "N") dc.DrawEllipse(brush, null, a, 18, 18);
                var text = new FormattedText(m.Text, CultureInfo.CurrentUICulture, FlowDirection.LeftToRight, new Typeface("Segoe UI"), m.Tool == "N" ? 20 : m.FontSize > 0 ? m.FontSize : Math.Max(14, m.Width * 5), m.Tool == "N" ? Brushes.White : brush, 1);
                dc.DrawText(text, m.Tool == "N" ? new Point(a.X - text.Width / 2, a.Y - text.Height / 2) : a);
                break;
            default:
                if (m.Points.Length == 1) dc.DrawEllipse(brush, null, a, m.Width / 2, m.Width / 2);
                for (int i = 1; i < m.Points.Length; i++) dc.DrawLine(pen, P(m.Points[i - 1]), P(m.Points[i]));
                break;
        }
        dc.Pop();
    }
    internal static BitmapSource Beautify(BitmapSource source, Preferences p)
    {
        int pad = (int)p.Padding, w = source.PixelWidth + pad * 2, h = source.PixelHeight + pad * 2;
        var visual = new DrawingVisual();
        using (var dc = visual.RenderOpen())
        {
            var background = Brush(p.Background);
            if (background is SolidColorBrush solid)
                background = new LinearGradientBrush(solid.Color, Colors.Black, 45);
            dc.DrawRectangle(background, null, new Rect(0, 0, w, h));
            for (int i = 12; i > 0; i--)
            {
                dc.DrawRoundedRectangle(new SolidColorBrush(Color.FromArgb((byte)(p.Shadow * 10), 0, 0, 0)), null, new Rect(pad - i, pad - i + 8, source.PixelWidth + i * 2, source.PixelHeight + i * 2), p.Radius + i, p.Radius + i);
            }
            dc.PushClip(new RectangleGeometry(new Rect(pad, pad, source.PixelWidth, source.PixelHeight), p.Radius, p.Radius));
            dc.DrawImage(source, new Rect(pad, pad, source.PixelWidth, source.PixelHeight));
            dc.Pop();
        }
        var result = new RenderTargetBitmap(w, h, 96, 96, PixelFormats.Pbgra32);
        result.Render(visual);
        result.Freeze();
        return result;
    }
}
