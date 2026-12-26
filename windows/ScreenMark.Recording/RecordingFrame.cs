using System.Drawing;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Media;
using Brushes = System.Windows.Media.Brushes;
using System.Windows.Threading;
namespace ScreenMark.Recording;
internal sealed class RecordingFrame : Window
{
    [DllImport("user32.dll")] static extern int GetSystemMetrics(int i);
    [DllImport("user32.dll")] static extern bool GetCursorPos(out NativePoint p);
    [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr h,IntPtr after,int x,int y,int w,int height,uint flags);
    [DllImport("user32.dll")] static extern bool SetWindowDisplayAffinity(IntPtr h,uint affinity);
    [StructLayout(LayoutKind.Sequential)] struct NativePoint { public int X,Y; }
    internal static Rectangle Desktop=>new(GetSystemMetrics(76),GetSystemMetrics(77),GetSystemMetrics(78),GetSystemMetrics(79));
    internal static void Exclude(Window w)=>SetWindowDisplayAffinity(new WindowInteropHelper(w).Handle,0x11);
    internal event Action? DisplayChanged;
    Window? controls;
    readonly Window handle;
    readonly DispatcherTimer timer;
    Rectangle region,initial;
    System.Drawing.Point start;
    bool dragging, closed;
    readonly Action<Rectangle> changed;
    public RecordingFrame(Rectangle region,Action<Rectangle> changed)
    {
        this.region=region;this.changed=changed;
        WindowStyle=WindowStyle.None;AllowsTransparency=true;Background=Brushes.Transparent;Topmost=true;ShowInTaskbar=false;IsHitTestVisible=false;
        Content=new Border { BorderBrush=Brushes.OrangeRed,BorderThickness=new Thickness(2) };
        handle=new Window { WindowStyle=WindowStyle.None,AllowsTransparency=true,Background=Brushes.DarkSlateGray,Topmost=true,ShowInTaskbar=false,Width=90,Height=24,Content=new TextBlock { Text="↔ ScreenMark",Foreground=Brushes.White,HorizontalAlignment=HorizontalAlignment.Center } };
        SourceInitialized+=(_,_)=>{ Watch(this); Exclude(this);var h=new WindowInteropHelper(this).Handle; var style=GetWindowLong(h,-20);SetWindowLong(h,-20,style|0x20|0x80000|0x08000000);Place(); };
        handle.SourceInitialized+=(_,_)=>{Exclude(handle);Watch(handle);};
        timer=new DispatcherTimer(TimeSpan.FromMilliseconds(33),DispatcherPriority.Render,(_,_)=>Update(),Dispatcher);
        handle.MouseLeftButtonDown+=(_,e)=>{ GetCursorPos(out var p);start=new(p.X,p.Y);initial=this.region;dragging=true;handle.CaptureMouse();e.Handled=true; };
        handle.MouseLeftButtonUp+=(_,_)=>{ Update();dragging=false;handle.ReleaseMouseCapture();changed(this.region); };
        handle.LostMouseCapture+=(_,_)=>{ if(dragging) { Update();dragging=false;changed(this.region); } };
        Loaded+=(_,_)=>{handle.Show();Place();};
        Closed+=(_,_)=>{closed=true;dragging=false;timer.Stop();handle.Close();};
    }
    void Watch(Window window)
    {
        // WindowInteropHelper.Handle may already be zero when WPF raises Closed.
        var source=HwndSource.FromHwnd(new WindowInteropHelper(window).Handle);
        source.AddHook(Messages);
        window.Closed+=(_,_)=>{if(!source.IsDisposed)source.RemoveHook(Messages);};
    }
    [DllImport("user32.dll",EntryPoint="GetWindowLongW")] static extern int GetWindowLong(IntPtr h,int n);
    [DllImport("user32.dll",EntryPoint="SetWindowLongW")] static extern int SetWindowLong(IntPtr h,int n,int v);
    void Update() { if(!dragging)return;GetCursorPos(out var p);var next=RecordingGeometry.Move(initial,start,new(p.X,p.Y),Desktop);if(next!=region){region=next;Place();changed(region);} }
    internal void MoveForSelfCheck(Rectangle next){region=next;Place();changed(region);}
    internal void AttachControls(Window window){controls=window;Watch(window);Place();}
    IntPtr Messages(IntPtr hwnd,int message,IntPtr w,IntPtr l,ref bool handled)
    {
        if(message==0x007e) Dispatcher.BeginInvoke(()=>{if(!closed){Place();DisplayChanged?.Invoke();}});
        if(message==0x02e0) Dispatcher.BeginInvoke(Place);
        return IntPtr.Zero;
    }
    void Place()
    {
        if(closed)return;
        SetWindowPos(new WindowInteropHelper(this).Handle,IntPtr.Zero,region.X-2,region.Y-2,region.Width+4,region.Height+4,0x14);
        var screens=MonitorAreas.Get();if(screens.Count==0)return;
        Rectangle? occupied=null;
        if(controls!=null)
        {
            var scale=System.Windows.Media.VisualTreeHelper.GetDpi(controls);
            var size=new System.Drawing.Size((int)Math.Ceiling(controls.ActualWidth*scale.DpiScaleX),(int)Math.Ceiling(controls.ActualHeight*scale.DpiScaleY));
            occupied=ControlPlacement.Place(region,size,screens);
            var r=occupied.Value;SetWindowPos(new WindowInteropHelper(controls).Handle,IntPtr.Zero,r.X,r.Y,r.Width,r.Height,0x14);
        }
        var desktop=Desktop;
        if(region.Width>=desktop.Width&&region.Height>=desktop.Height){handle.Hide();return;}
        if(!handle.IsVisible&&IsLoaded)handle.Show();
        var place=ControlPlacement.Place(region,new System.Drawing.Size(100,24),screens,occupied);
        SetWindowPos(new WindowInteropHelper(handle).Handle,IntPtr.Zero,place.X,place.Y,place.Width,place.Height,0x14);
    }
}
