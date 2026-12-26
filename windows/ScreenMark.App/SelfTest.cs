using System;
using System.IO;
using System.Text;
using System.Linq;
using System.Collections.Generic;
using System.Reflection;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using System.Windows.Input;
using System.Windows.Interop;
namespace ScreenMark.App;
static class SelfTest {
 [System.Runtime.InteropServices.DllImport("user32.dll")] static extern nint GetWindow(nint hwnd, uint command);
 static bool Above(Window bar,Window canvas)
 {
     var target = new WindowInteropHelper(bar).Handle;
     var h = new WindowInteropHelper(canvas).Handle;
     for (int i=0; i<512 && h!=0; i++)
     {
         h = GetWindow(h, 3); // GW_HWNDPREV
         if (h==target) return true;
     }
     return false;
 }
 static async System.Threading.Tasks.Task CheckToolbarPlacement()
 {
     var commands = new Dictionary<string,Action>{{"draw",()=>{}}};
     static Rect ScreenRect(FrameworkElement element) =>
         new(element.PointToScreen(new Point()), element.PointToScreen(new Point(element.ActualWidth, element.ActualHeight)));
     static void CheckBottom(Window bar)
     {
         var area = System.Windows.Forms.Screen.FromHandle(new WindowInteropHelper(bar).Handle).WorkingArea;
         var rect = ScreenRect(bar);
         if (Math.Abs(rect.Left + rect.Width / 2 - (area.Left + area.Width / 2.0)) > 2 ||
             Math.Abs(rect.Bottom - (area.Bottom - 16)) > 2)
             throw new InvalidOperationException("Floating toolbar outside bottom center of work area");
     }
     var fresh = new MainToolbar(new(), commands, _=>false, ()=>false, ()=>{});
     try
     {
         fresh.Show();
         await fresh.Dispatcher.InvokeAsync(()=>CheckBottom(fresh), DispatcherPriority.ContextIdle);
     }
     finally { fresh.CloseForExit(); }
     var saved = new ScreenMark.Core.Settings { ToolbarX = 80, ToolbarY = 80 };
     var bar = new MainToolbar(saved, commands, _=>false, ()=>false, ()=>throw new InvalidOperationException("Unexpected save"));
     var tools = new WrapPanel { Height = 120, VerticalAlignment = VerticalAlignment.Top };
     var canvas = new Window { WindowStyle=WindowStyle.None, Topmost=true, ShowActivated=false, ShowInTaskbar=false,
         Width=360, Height=200, Left=0, Top=0, Content=new Grid { Children={tools} } };
     try
     {
         bar.Show(); canvas.Show();
         await bar.Dispatcher.InvokeAsync(()=>{}, DispatcherPriority.ContextIdle);
         var original = ScreenRect(bar);
         if (!original.IntersectsWith(ScreenRect(tools))) throw new InvalidOperationException("Invalid toolbar overlap fixture");
         bar.TrackDrawing(canvas);
         await bar.Dispatcher.InvokeAsync(()=>CheckBottom(bar), DispatcherPriority.ContextIdle);
         if (ScreenRect(tools).IntersectsWith(ScreenRect(bar)) || saved.ToolbarX!=80 || saved.ToolbarY!=80)
             throw new InvalidOperationException("Toolbar displacement changed settings or covered the tools");
         canvas.Close();
         if (ScreenRect(bar).TopLeft != original.TopLeft) throw new InvalidOperationException("Toolbar position was not restored");
     }
     finally { if (canvas.IsVisible) canvas.Close(); bar.CloseForExit(); }
 }
 static async System.Threading.Tasks.Task CheckDrawingToolbar()
 {
     if (MainToolbar.PresentationCommand(Key.System, Key.F10, ModifierKeys.Control)!="toggleControls" ||
         MainToolbar.PresentationCommand(Key.F10, Key.None, ModifierKeys.Control)!="toggleControls" ||
         MainToolbar.PresentationCommand(Key.System, Key.F11, ModifierKeys.Control)!="togglePassthrough" ||
         MainToolbar.PresentationCommand(Key.System, Key.F10, ModifierKeys.Control|ModifierKeys.Alt)!=null ||
         MainToolbar.PresentationCommand(Key.System, Key.F10, ModifierKeys.None)!=null)
         throw new InvalidOperationException("Toolbar system key routing failed");
     bool drawing=false;
     var bar=new MainToolbar(new(),new Dictionary<string,Action>{{"draw",()=>{}}},key=>key=="draw"&&drawing,()=>false,()=>{});
     var canvas=new Window{Topmost=true,ShowActivated=false,ShowInTaskbar=false,Width=260,Height=100,Left=80,Top=80};
     try
     {
         bar.Show();canvas.Show();drawing=true;bar.TrackDrawing(canvas);
         async System.Threading.Tasks.Task CheckOrder()
         {
             for(int i=0;i<30&&!Above(bar,canvas);i++)await System.Threading.Tasks.Task.Delay(50);
             if(!bar.IsVisible||!Above(bar,canvas))throw new InvalidOperationException("Toolbar below drawing canvas");
         }
         await CheckOrder();
         var recovery=new Window{Owner=canvas,Topmost=true,ShowActivated=false,ShowInTaskbar=false,Width=100,Height=60};
         recovery.Show();
         canvas.Topmost=false;canvas.Topmost=true;
         await CheckOrder();
         bar.ApplyVisibility(false);
         canvas.Topmost=false;canvas.Topmost=true;
         await System.Threading.Tasks.Task.Delay(250);
         if (bar.IsVisible) throw new InvalidOperationException("Drawing restored a manually hidden toolbar");
         bar.ApplyVisibility(true);
         await CheckOrder();
         using (bar.Suspend())
         {
             bar.ApplyVisibility(true);
             canvas.Topmost=false;canvas.Topmost=true;
             await System.Threading.Tasks.Task.Delay(450);
             if (bar.IsVisible) throw new InvalidOperationException("Drawing raised a suspended toolbar");
         }
         await CheckOrder();
     }
     finally {bar.CloseForExit();canvas.Close();}
 }

 public static void Run(System.Windows.Application app,string directory){Directory.CreateDirectory(directory);var report=new StringBuilder();report.AppendLine($"OS={Environment.OSVersion}; OSArchitecture={System.Runtime.InteropServices.RuntimeInformation.OSArchitecture}; ProcessArchitecture={System.Runtime.InteropServices.RuntimeInformation.ProcessArchitecture}; Session={System.Diagnostics.Process.GetCurrentProcess().SessionId}; STA={System.Threading.Thread.CurrentThread.GetApartmentState()}");
 var content=new Border{Background=Brushes.MidnightBlue,Width=480,Height=240,Child=new TextBlock{Text="ScreenMark Windows\n隔离渲染测试 · Isolated render test",FontSize=24,Foreground=Brushes.White,Margin=new Thickness(20)}};
 var window=new Window{Title="ScreenMark isolated self-test",Content=content,SizeToContent=SizeToContent.WidthAndHeight,ShowActivated=false,ShowInTaskbar=false,WindowStartupLocation=WindowStartupLocation.Manual,Left=20,Top=20};
 window.ContentRendered+=async(_,_)=>{try{var image=new RenderTargetBitmap(480,240,96,96,PixelFormats.Pbgra32);image.Render(content);var png=new PngBitmapEncoder();png.Frames.Add(BitmapFrame.Create(image));using(var file=File.Create(Path.Combine(directory,"own-window.png")))png.Save(file);report.AppendLine("PASS WPF window ContentRendered and own visual PNG (no desktop capture)");
 await CheckToolbarPlacement();report.AppendLine("PASS toolbar bottom center, temporary avoidance and saved position restore");
 await CheckDrawingToolbar();report.AppendLine("PASS toolbar Ctrl+F10, topmost drawing order and suspension");
 var store=new ScreenMark.Core.Store(Path.Combine(directory,"shelf-data"));var own=Path.Combine(store.RootPath,"test.png");File.Copy(Path.Combine(directory,"own-window.png"),own,true);store.Add(own);
 if(OutputFiles.SaveSelected(image,()=>null))throw new InvalidOperationException("Cancelled save must not succeed");
 var editCopy=Path.Combine(store.RootPath,"edit-copy.png");File.Copy(own,editCopy,true);var detached=ImageFiles.Load(editCopy);using(var exclusive=File.Open(editCopy,FileMode.Open,FileAccess.ReadWrite,FileShare.None)){}File.Delete(editCopy);if(detached.PixelWidth!=480)throw new InvalidOperationException("Detached source invalid");
 var failedCount=store.Items.Count;Directory.CreateDirectory(Path.Combine(store.RootPath,"index.json.tmp"));try{OutputFiles.Hang(image,store);throw new InvalidOperationException("Expected failed index save");}catch(UnauthorizedAccessException){}finally{Directory.Delete(Path.Combine(store.RootPath,"index.json.tmp"));}if(store.Items.Count!=failedCount)throw new InvalidOperationException("Failed hang mutated index");
 var hanging=OutputFiles.Hang(image,store);if(!new ScreenMark.Core.Store(store.RootPath).Items.Contains(hanging))throw new InvalidOperationException("Hang restart failure");report.AppendLine("PASS save cancellation, detached PNG file exclusive-open/delete, failed hang rollback and successful retry/restart");
 var shelf=new Shelf(store,_=>{}){ShowActivated=false,Topmost=false,ShowInTaskbar=false};shelf.Show();shelf.UpdateLayout();Snapshot(shelf,Path.Combine(directory,"shelf-own-visual.png"));shelf.Close();
 var selection=new Selection(_=>throw new InvalidOperationException("Self-test must never capture"),true);selection.Show();selection.UpdateLayout();Snapshot(selection,Path.Combine(directory,"selection-own-visual.png"));selection.Close();
 report.AppendLine("PASS actual shelf and isolated selection windows laid out and own visuals rendered; no capture callback invoked");
 foreach(bool chinese in new[]{true,false}){Ui.Chinese=chinese;var suffix=chinese?"zh":"en";var demoSettings=new ScreenMark.Core.Settings{ToolbarX=40,ToolbarY=40,Language=chinese?"zh":"en"};var demoCommands=new System.Collections.Generic.Dictionary<string,Action>();foreach(var key in new[]{"draw","highlight","laser","spotlight","magnifier","whiteboard","capture","fullScreen","recordRegion","clothesline","guide","keystrokes","sizeUp","sizeDown","toggleControls","togglePassthrough","preferences","toolbar"})demoCommands[key]=()=>{};
 bool simulatedBusy=false;var demoToolbar=new MainToolbar(demoSettings,demoCommands,key=>key=="draw",()=>simulatedBusy,()=>{}){ShowActivated=false};demoToolbar.Show();demoToolbar.UpdateLayout();Snapshot(demoToolbar,Path.Combine(directory,"toolbar-"+suffix+".png"));var firstLease=demoToolbar.Suspend();var secondLease=demoToolbar.Suspend();firstLease.Dispose();firstLease.Dispose();demoToolbar.ApplyVisibility(true);if(demoToolbar.IsVisible)throw new InvalidOperationException("Nested toolbar capture exclusion failed");secondLease.Dispose();if(!demoToolbar.IsVisible)throw new InvalidOperationException("Toolbar restore failed");report.AppendLine("PASS toolbar nested capture restore "+suffix+"; native affinity="+demoToolbar.CaptureExcluded);simulatedBusy=true;for(int wait=0;wait<40&&demoToolbar.IsVisible;wait++)await System.Threading.Tasks.Task.Delay(50);if(demoToolbar.IsVisible)throw new InvalidOperationException("Toolbar remained visible while recording busy");simulatedBusy=false;for(int wait=0;wait<40&&!demoToolbar.IsVisible;wait++)await System.Threading.Tasks.Task.Delay(50);if(!demoToolbar.IsVisible)throw new InvalidOperationException("Toolbar did not recover after recording busy");report.AppendLine("PASS controlled recording-busy toolbar hide/restore "+suffix);demoToolbar.Close();if(demoToolbar.IsVisible||demoSettings.ToolbarVisible)throw new InvalidOperationException("Toolbar close did not hide safely");demoSettings.ToolbarVisible=true;demoToolbar.Show();if(!demoToolbar.IsVisible)throw new InvalidOperationException("Toolbar recovery failed");var exitLease=demoToolbar.Suspend();demoToolbar.CloseForExit();exitLease.Dispose();if(demoToolbar.IsVisible)throw new InvalidOperationException("Toolbar reopened after exit");
 var demoShelf=new Shelf(store,_=>{}){ShowActivated=false,Topmost=false};demoShelf.Show();demoShelf.UpdateLayout();Snapshot(demoShelf,Path.Combine(directory,"shelf-"+suffix+".png"));var thumbnail=FindImages(demoShelf).First(item=>item.ToolTip is ToolTip);var tip=(ToolTip)thumbnail.ToolTip;tip.PlacementTarget=thumbnail;tip.IsOpen=true;tip.UpdateLayout();app.Dispatcher.Invoke(()=>{},DispatcherPriority.Loaded);if(tip.Content is not System.Windows.Controls.Image original || original.Source is not BitmapSource originalBitmap || originalBitmap.PixelWidth!=480 || !originalBitmap.IsFrozen)throw new InvalidOperationException("Hover preview must use detached full-resolution source");SnapshotVisual(tip,tip.Background,Path.Combine(directory,"hover-"+suffix+".png"));using(var check=File.Open(own,FileMode.Open,FileAccess.ReadWrite,FileShare.None)){}var hoverClosed=new System.Threading.Tasks.TaskCompletionSource<bool>();RoutedEventHandler onClosed=(_,_)=>hoverClosed.TrySetResult(true);tip.Closed+=onClosed;tip.IsOpen=false;await hoverClosed.Task.WaitAsync(TimeSpan.FromSeconds(2));tip.Closed-=onClosed;report.AppendLine("PASS lazy full-resolution hover and release "+suffix);if(tip.Content is System.Windows.Controls.Image)throw new InvalidOperationException("Hover preview retained full bitmap");demoShelf.Close();
 var prefs=new HostPreferences(demoSettings,demoCommands.Keys){ShowActivated=false};prefs.Show();prefs.UpdateLayout();Snapshot(prefs,Path.Combine(directory,"preferences-"+suffix+".png"));prefs.Close();
 var popup=new CaptureActions(image,(_,_)=>{},()=>{}){ShowActivated=false};popup.Show();popup.UpdateLayout();Snapshot(popup,Path.Combine(directory,"capture-"+suffix+".png"));popup.Close();}
 Ui.Chinese=false;report.AppendLine("PASS isolated zh/en toolbar, shelf, preferences and capture layouts; no user actions, hotkeys, registry or clipboard operations");using var studio=new ScreenMark.Studio.StudioController(false);using var recording=new ScreenMark.Recording.RecordingController(false);report.AppendLine($"PASS controllers constructed; Recording.IsBusy={recording.IsBusy}");try{var worker=Path.Combine(AppContext.BaseDirectory,"RecordingWorker","ScreenMark.Recording.Worker.exe");foreach(var name in new[]{"ScreenMark.Recording.Worker.exe","ScreenMark.Recording.Worker.exe.config","ScreenRecorderLib.dll","ScreenRecorderLib.LICENSE.txt"})if(!File.Exists(Path.Combine(Path.GetDirectoryName(worker)!,name)))throw new FileNotFoundException("Missing recording backend: "+name);using var process=System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(worker){WorkingDirectory=Path.GetDirectoryName(worker)!,UseShellExecute=false,CreateNoWindow=true,RedirectStandardInput=true,RedirectStandardOutput=true,RedirectStandardError=true})!;process.StandardInput.WriteLine("EXIT");process.StandardInput.Flush();if(!process.WaitForExit(5000)){process.Kill(true);throw new TimeoutException("Recording worker exit timeout");}var output=process.StandardOutput.ReadToEnd();var errorText=process.StandardError.ReadToEnd();if(process.ExitCode!=0||output.StartsWith("FAIL"))throw new InvalidOperationException("Worker exit="+process.ExitCode+" "+output+errorText);report.AppendLine("PASS net48 recording worker started/exited without START, no capture/audio");}catch(Exception error){report.AppendLine("FAIL recording worker: "+error);}}catch(Exception error){report.AppendLine("FAIL self-test: "+error);}finally{File.WriteAllText(Path.Combine(directory,"self-test.txt"),report.ToString());window.Close();app.Shutdown(report.ToString().Contains("FAIL")?1:0);}};window.Show();
 }
 static IEnumerable<System.Windows.Controls.Image> FindImages(DependencyObject root){for(int index=0;index<VisualTreeHelper.GetChildrenCount(root);index++){var child=VisualTreeHelper.GetChild(root,index);if(child is System.Windows.Controls.Image picture)yield return picture;foreach(var image in FindImages(child))yield return image;}}
 static void Snapshot(Window window,string path){FrameworkElement visual=window.Content as FrameworkElement??window;SnapshotVisual(visual,window.Background,path);}
 static void SnapshotVisual(FrameworkElement visual,Brush? background,string path){var width=(int)Math.Ceiling(visual.ActualWidth+visual.Margin.Left+visual.Margin.Right);var height=(int)Math.Ceiling(visual.ActualHeight+visual.Margin.Top+visual.Margin.Bottom);if(width<=0||height<=0)throw new InvalidOperationException("Empty test window");var bitmap=new RenderTargetBitmap(width,height,96,96,PixelFormats.Pbgra32);var owned=new DrawingVisual();using(var drawing=owned.RenderOpen()){drawing.DrawRectangle(background??Brushes.Transparent,null,new Rect(0,0,width,height));drawing.DrawRectangle(new VisualBrush(visual){ViewboxUnits=BrushMappingMode.Absolute,Viewbox=new Rect(0,0,width,height),ViewportUnits=BrushMappingMode.Absolute,Viewport=new Rect(0,0,width,height)},null,new Rect(0,0,width,height));}bitmap.Render(owned);var encoder=new PngBitmapEncoder();encoder.Frames.Add(BitmapFrame.Create(bitmap));using var file=File.Create(path);encoder.Save(file);}
}
