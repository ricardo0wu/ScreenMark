using System.Drawing;
namespace ScreenMark.Recording;
public static class ControlPlacement
{
    public static Rectangle Place(Rectangle region,Size size,IReadOnlyList<Rectangle> screens,Rectangle? avoid=null)
    {
        if(screens.Count==0)throw new ArgumentException("No visible monitor");
        foreach(var screen in screens.OrderByDescending(s=>Rectangle.Intersect(s,region).Width*(long)Rectangle.Intersect(s,region).Height))
        {
            foreach(var p in new[]{new Point(region.Left,region.Top-size.Height-8),new Point(region.Left,region.Bottom+8),new Point(screen.Left+8,screen.Top+8),new Point(screen.Left+8,screen.Bottom-size.Height-8)})
            {var candidate=new Rectangle(p,size);if(screen.Contains(candidate)&&!candidate.IntersectsWith(region)&&(!avoid.HasValue||!candidate.IntersectsWith(avoid.Value)))return candidate;}
        }
        var best=screens.OrderByDescending(s=>Rectangle.Intersect(s,region).Width*(long)Rectangle.Intersect(s,region).Height).First();
        var width=Math.Min(size.Width,best.Width);var height=Math.Min(size.Height,best.Height);
        var result=new Rectangle(Math.Clamp(region.Left,best.Left,best.Right-width),best.Top,width,height);
        if(avoid.HasValue&&result.IntersectsWith(avoid.Value))result.Y=best.Bottom-height;
        return result;
    }
}
