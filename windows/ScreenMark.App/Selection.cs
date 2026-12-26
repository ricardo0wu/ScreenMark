using System;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Media;
using ScreenMark.Core;
namespace ScreenMark.App;
sealed class Selection : Window {
 [DllImport("user32.dll")] static extern bool GetCursorPos(out POINT p);
 [DllImport("user32.dll")] static extern nint WindowFromPoint(POINT p);
 [DllImport("user32.dll")] static extern nint GetAncestor(nint h,uint flags);
 [DllImport("dwmapi.dll")] static extern int DwmGetWindowAttribute(nint h,int attribute,out RECT rectangle,int size);
 [DllImport("user32.dll")] static extern bool GetWindowRect(nint h,out RECT r);
 [DllImport("user32.dll")] static extern bool SetWindowPos(nint h,nint after,int x,int y,int w,int hgt,uint flags);
 struct POINT {public int X,Y;} struct RECT{public int Left,Top,Right,Bottom;}
 [DllImport("user32.dll")] static extern bool EnumWindows(WindowVisitor visitor,nint parameter);
 [DllImport("user32.dll")] static extern bool IsWindowVisible(nint h);
 delegate bool WindowVisitor(nint h,nint parameter);
 PixelRect? At(POINT point){PixelRect? found=null;var own=new WindowInteropHelper(this).Handle;EnumWindows((h,_)=>{if(h==own||!IsWindowVisible(h)||!GetWindowRect(h,out var r))return true;if(point.X<r.Left||point.X>=r.Right||point.Y<r.Top||point.Y>=r.Bottom)return true;if(DwmGetWindowAttribute(h,9,out var frame,Marshal.SizeOf<RECT>())==0)r=frame;found=new(r.Left,r.Top,r.Right-r.Left,r.Bottom-r.Top);return false;},0);return found;}
 POINT start; PixelRect? selected,hovered; readonly Action<PixelRect> done;
 public Selection(Action<PixelRect> done,bool isolated=false,Action? cancelled=null){bool committed=false;Closed+=(_,_)=>{if(!committed)cancelled?.Invoke();};this.done=done;WindowStyle=WindowStyle.None;AllowsTransparency=true;Background=new SolidColorBrush(Color.FromArgb(70,0,0,0));Topmost=true;ShowInTaskbar=false;Cursor=Cursors.Cross;
 if(isolated){Width=480;Height=320;Left=20;Top=20;Topmost=false;ShowActivated=false;selected=new(60,70,300,180);}
 SourceInitialized+=(_,_)=>{if(isolated)return;var r=System.Windows.Forms.SystemInformation.VirtualScreen;SetWindowPos(new WindowInteropHelper(this).Handle,0,r.X,r.Y,r.Width,r.Height,0);};
 MouseLeftButtonDown+=(_,_)=>{GetCursorPos(out start);hovered=At(start);selected=null;CaptureMouse();};
 MouseMove+=(_,_)=>{if(IsMouseCaptured){GetCursorPos(out var p);selected=PixelRect.Between(start.X,start.Y,p.X,p.Y);InvalidateVisual();}else if(!isolated){GetCursorPos(out var p);hovered=At(p);selected=hovered;InvalidateVisual();}};
 MouseLeftButtonUp+=(_,_)=>{
     if (!IsMouseCaptured) return;
     // Releasing capture can synchronously refresh the hover rectangle. Freeze the actual drag first.
     PixelRect? region = GetCursorPos(out var end) ? PixelRect.OnRelease(start.X,start.Y,end.X,end.Y,hovered) : null;
     ReleaseMouseCapture();
     if (region is not { Width:>2, Height:>2 } r) return;
     committed=true;
     Close();
     Dispatcher.BeginInvoke(()=>done(r),System.Windows.Threading.DispatcherPriority.ContextIdle);
 };
 KeyDown+=(_,e)=>{if(e.Key==Key.Escape)Close();};
 MouseRightButtonDown+=(_,_)=>{Hide();GetCursorPos(out var p);var target=GetAncestor(WindowFromPoint(p),2);if(GetWindowRect(target,out var r)){if(DwmGetWindowAttribute(target,9,out var visible,Marshal.SizeOf<RECT>())==0)r=visible;committed=true;Close();Dispatcher.BeginInvoke(()=>done(new(r.Left,r.Top,r.Right-r.Left,r.Bottom-r.Top)),System.Windows.Threading.DispatcherPriority.ContextIdle);}else Show();};
 }
 protected override void OnRender(DrawingContext dc){base.OnRender(dc);if(selected is {} r){var a=PointFromScreen(new(r.X,r.Y));var b=PointFromScreen(new(r.X+r.Width,r.Y+r.Height));dc.DrawRectangle(null,new Pen(Brushes.DeepSkyBlue,2),new Rect(a,b));var label=new FormattedText($"{r.Width} × {r.Height} · "+Ui.T("拖动框选，Esc 取消","Drag to select, Esc to cancel"),System.Globalization.CultureInfo.CurrentUICulture,FlowDirection.LeftToRight,new Typeface("Segoe UI"),13,Brushes.White,VisualTreeHelper.GetDpi(this).PixelsPerDip);var at=new Point(Math.Clamp(a.X,6,Math.Max(6,ActualWidth-label.Width-12)),Math.Max(6,a.Y-30));dc.DrawRoundedRectangle(new SolidColorBrush(Color.FromArgb(230,25,30,40)),null,new Rect(at.X-5,at.Y-3,label.Width+10,label.Height+6),4,4);dc.DrawText(label,at);}}
}
