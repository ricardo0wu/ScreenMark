using System.Drawing;
using System.Runtime.InteropServices;
namespace ScreenMark.Recording;
internal static class MonitorAreas
{
    [StructLayout(LayoutKind.Sequential)] struct Rect {public int Left,Top,Right,Bottom;}
    delegate bool Callback(IntPtr h,IntPtr dc,ref Rect r,IntPtr data);
    [DllImport("user32.dll")] static extern bool EnumDisplayMonitors(IntPtr dc,IntPtr clip,Callback callback,IntPtr data);
    internal static List<Rectangle> Get(){var list=new List<Rectangle>();EnumDisplayMonitors(IntPtr.Zero,IntPtr.Zero,(IntPtr h,IntPtr dc,ref Rect r,IntPtr data)=>{list.Add(Rectangle.FromLTRB(r.Left,r.Top,r.Right,r.Bottom));return true;},IntPtr.Zero);return list;}
}
