using System.Drawing;
namespace ScreenMark.Recording;
public static class RecordingGeometry
{
    public static Rectangle Move(Rectangle initial, Point start, Point current, Rectangle desktop) => new(
        Math.Clamp(initial.X + current.X - start.X, desktop.Left, Math.Max(desktop.Left, desktop.Right-initial.Width)),
        Math.Clamp(initial.Y + current.Y - start.Y, desktop.Top, Math.Max(desktop.Top, desktop.Bottom-initial.Height)), initial.Width, initial.Height);
    public static Rectangle Normalize(Rectangle r) => r.Width < 2 || r.Height < 2 ? throw new ArgumentException("Select at least 2 × 2 pixels.") : new(r.X,r.Y,r.Width & ~1,r.Height & ~1);
}
