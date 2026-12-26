using System;
using System.IO;
using System.Threading;
using System.Collections.Generic;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media.Imaging;
using ScreenMark.Studio;
using ScreenMark.Recording;
namespace ScreenMark.App;
public sealed class App : System.Windows.Application
{
    readonly Mutex singleton = new(false, "Local\\ScreenMark.Windows" + (DataPaths.IsolatedRoot is {} isolated ? "."+Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(System.Text.Encoding.UTF8.GetBytes(isolated.ToUpperInvariant()))) : ""));
    System.Windows.Forms.NotifyIcon? tray;
    readonly Dictionary<string,Hotkey> hotkeys=new();
    readonly Dictionary<string,Action> commands=new();
    ScreenMark.Core.Settings settings = new();
    string SettingsPath => Path.Combine(directory, "settings.json");
    MainToolbar? toolbar;
    EffectEscape? escape;
    StudioController? studio;
    RecordingController? recording;
    string directory = DataPaths.Media;
    [STAThread] public static void Main() { var app = new App(); app.Run(); }
    protected override void OnStartup(StartupEventArgs e)
    {
        base.OnStartup(e);
        if(e.Args.Length==2 && e.Args[0]=="--self-test"){ShutdownMode=ShutdownMode.OnExplicitShutdown;SelfTest.Run(this,Path.GetFullPath(e.Args[1]));return;}
        bool lifecycle=e.Args.Length==2&&e.Args[0]=="--lifecycle-test";
        if(lifecycle){directory=Path.GetFullPath(e.Args[1]);}
        bool acquired;try{acquired=singleton.WaitOne(0);}catch(AbandonedMutexException){acquired=true;}
        if (!acquired && !lifecycle) { Shutdown(); return; }
        ShutdownMode = ShutdownMode.OnExplicitShutdown;
        Directory.CreateDirectory(directory);
        if(File.Exists(SettingsPath)) { try { settings = System.Text.Json.JsonSerializer.Deserialize<ScreenMark.Core.Settings>(File.ReadAllText(SettingsPath)) ?? new(); } catch(System.Text.Json.JsonException) {} }
        bool chinese = settings.Language=="zh" || (settings.Language=="auto" && System.Globalization.CultureInfo.CurrentUICulture.Name.StartsWith("zh"));
        Ui.Chinese=chinese;
        studio = new(chinese); studio.BoardOutput=HandleOutput; recording = new(chinese);
        commands["capture"]=Capture;commands["preferences"]=ConfigureHost;commands["toolbar"]=ToggleToolbar;
        commands["fullScreen"]=()=>CaptureRegion(System.Windows.Forms.SystemInformation.VirtualScreen);
        commands["recordRegion"]=RecordRegion;
        commands["stopRecording"]=()=>recording.Stop();
        commands["clothesline"]=ShowShelf;
        commands["restorePin"]=()=>{if(lastPin!=null)ShowPin(lastPin);};
        foreach(var effect in new[]{"highlight","laser","spotlight","magnifier","whiteboard","guide","draw","keystrokes"}){var key=effect;commands[key]=()=>ToggleEffect(key);}
        foreach(var command in new[]{"sizeUp","sizeDown","toggleControls","togglePassthrough"}){var key=command;commands[key]=()=>ExecutePresentationCommand(key);}
        foreach(var binding in (lifecycle?new Dictionary<string,ScreenMark.Core.Shortcut>():settings.Shortcuts)){if(commands.TryGetValue(binding.Key,out var command))try{hotkeys[binding.Key]=new(binding.Value.Modifiers,binding.Value.Key,command);}catch(Exception error){System.Windows.MessageBox.Show(binding.Key+": "+error.Message);}}
        if(!lifecycle)escape=new(()=>new[]{"highlight","laser","spotlight","magnifier","whiteboard","guide","draw","keystrokes"}.Any(studio.IsActive),()=>studio.DismissTop());
        toolbar=new(settings,commands,key=>new[]{"draw","highlight","laser","spotlight","magnifier","whiteboard","guide","keystrokes"}.Contains(key)&&studio.IsActive(key),()=>recording.IsBusy,()=>ScreenMark.Core.AtomicJson.Write(SettingsPath,settings),ExecutePresentationCommand,studio.DismissTop);if(settings.ToolbarVisible)toolbar.Show();
        var menu = new System.Windows.Forms.ContextMenuStrip();
        void Add(string label, Action action) => menu.Items.Add(label, null, (_, _) => Dispatcher.Invoke(() => {try{action();}catch(Exception error){System.Windows.MessageBox.Show(error.Message,"ScreenMark");}}));
        Add(chinese ? "区域截图 · Ctrl+Alt+2" : "Region capture · Ctrl+Alt+2", Capture);
        var captureItem=menu.Items[0];menu.Opening+=(_,_)=>captureItem.Text=(chinese?"区域截图":"Region capture")+(settings.Shortcuts.TryGetValue("capture",out var binding)?" · "+binding:"");
        Add(chinese ? "全桌面截图" : "Capture entire desktop", () => CaptureRegion(System.Windows.Forms.SystemInformation.VirtualScreen));
        Add(chinese ? "延时截图（3秒）" : "Capture after 3 seconds", async () => { await System.Threading.Tasks.Task.Delay(3000); Capture(); });
        Add(chinese ? "编辑剪贴板图片" : "Edit clipboard image", () => { if(System.Windows.Clipboard.GetImage() is {} clipboardImage) studio.EditWithResult(clipboardImage,HandleOutput); });
        Add(chinese ? "打开图片" : "Open image", () => {var dialog=new Microsoft.Win32.OpenFileDialog{Title=Ui.T("打开图像","Open image"),Filter=Ui.T("图像|*.png;*.jpg;*.jpeg;*.bmp","Images|*.png;*.jpg;*.jpeg;*.bmp")};PrepareDialog(dialog);if(dialog.ShowDialog()==true){var image=ImageFiles.Load(dialog.FileName);studio.EditWithResult(image,HandleOutput);}});
        Add(chinese ? "帮助" : "Help", () => System.Windows.MessageBox.Show(Ui.T("ScreenMark\nCtrl+Alt+2：区域截图；拖动框选，单击吸附窗口，Esc 取消。\n贴图双击再次编辑，右键调整透明度或挂架。\n晾衣架拖动排序或拖出文件；悬停查看原图。\n绘制时 Ctrl+F10 显隐工具，Ctrl+F11 锁定穿透，Ctrl+加减调节。\nShift 按住临时穿透；松键或失焦恢复。\n隐藏工具或穿透时可从浮条、托盘或恢复控件找回。\nEsc 不会停止录屏。","ScreenMark\nCtrl+Alt+2 captures a region. Drag to select, click to snap, Esc to cancel.\nDouble-click a pin to edit; its menu offers opacity and hanging.\nDrag shelf cards to reorder or export; hover for the full source.\nWhile drawing: Ctrl+F10 tools, Ctrl+F11 locked passthrough, Ctrl+plus/minus size.\nHold Shift for temporary passthrough; release or focus loss restores input.\nRestore tools/input through the floating bar, tray or recovery controls.\nEsc never stops recording."),"ScreenMark"));
        foreach (var effect in new[] { "highlight", "laser", "spotlight", "magnifier", "whiteboard", "guide", "draw", "keystrokes" })
        { var key = effect; var labels=new Dictionary<string,string>{{"highlight","鼠标高亮"},{"laser","激光笔"},{"spotlight","聚光灯"},{"magnifier","放大镜"},{"whiteboard","白板"},{"guide","快捷键提示"},{"draw","桌面标注"},{"keystrokes","按键显示"}}; Add(Ui.Action(key), commands[key]); var effectItem=(System.Windows.Forms.ToolStripMenuItem)menu.Items[menu.Items.Count-1];menu.Opening+=(_,_)=>effectItem.Checked=studio.IsActive(key); }
        foreach(var command in new[]{"sizeDown","sizeUp","toggleControls","togglePassthrough"}){var key=command;Add(Ui.Hint(key),commands[key]);}
        Add(chinese ? "录制区域" : "Record region", RecordRegion);
        Add(chinese ? "录制整个桌面" : "Record desktop", () => { if (!recording.IsBusy) StartRecording(System.Windows.Forms.SystemInformation.VirtualScreen); });
        Add(chinese ? "关闭全部贴图" : "Close all pins",()=>{foreach(var pin in pins.ToArray())pin.Close();});
        Add(chinese ? "恢复贴图" : "Restore last pin",()=>{if(lastPin!=null)ShowPin(lastPin);});
        Add(chinese ? "显示/隐藏贴图" : "Show/hide pins",()=>{foreach(var pin in pins){if(pin.IsVisible)pin.Hide();else pin.Show();}});
        Add(chinese ? "晾衣架" : "Clothesline", ShowShelf);
        Add(chinese ? "停止录制" : "Stop recording", () => recording.Stop());
        Add(chinese ? "演示设置" : "Presentation settings", () => studio.Configure());
        Add(chinese ? "录屏设置" : "Recording settings", () => recording.Configure());
        Add(chinese ? "快捷键设置" : "Shortcut settings", ConfigureHost);
        Add(chinese ? "显示/隐藏工具条" : "Show/hide toolbar",ToggleToolbar);
        Add(chinese ? "退出" : "Quit", Quit);
        tray = new() { Text = "ScreenMark", Icon = System.Drawing.SystemIcons.Application, ContextMenuStrip = menu, Visible = true };
        if(lifecycle)Dispatcher.BeginInvoke(new Action(()=>LifecycleTest(directory)));
    }

    void ToggleEffect(string key)
    {
        if (key != "draw" || studio!.IsActive(key)) { studio!.Toggle(key); return; }
        var before = Windows.Cast<Window>().ToHashSet();
        studio.Toggle(key);
        // The desktop editor is created synchronously. Its recovery controls are owned windows.
        var canvas = Windows.Cast<Window>().FirstOrDefault(w => !before.Contains(w) && w.Owner == null && w.Topmost && w.AllowsTransparency);
        if (canvas != null) toolbar?.TrackDrawing(canvas);
    }
    bool ExecutePresentationCommand(string key)
    {
        bool handled = studio!.TryExecutePresentationCommand(key);
        if (handled) toolbar?.RefreshDrawingOrder();
        return handled;
    }

    async void LifecycleTest(string root){var log=new System.Text.StringBuilder();try{
        var image=new System.Windows.Media.Imaging.RenderTargetBitmap(320,180,96,96,System.Windows.Media.PixelFormats.Pbgra32);image.Freeze();
        for(int round=0;round<3;round++){
            commands["clothesline"]();shelf!.Close();
            foreach(var action in new[]{"pin","hang"}){
                var popup=new CaptureActions(image,HandleResult,()=>studio!.EditWithResult(image,HandleOutput));popup.Show();popup.Activate();await System.Threading.Tasks.Task.Delay(150);
                var panel=(StackPanel)popup.Content;var bar=(WrapPanel)panel.Children[1];var button=bar.Children.OfType<Button>().Single(b=>(string)b.Content==Ui.Action(action));
                button.RaiseEvent(new RoutedEventArgs(Button.ClickEvent));await System.Threading.Tasks.Task.Delay(150);
                if(action=="pin"&&!pins.Any(p=>p.IsVisible))throw new InvalidOperationException("Pin missing");
                if(action=="hang"&&shelf?.IsVisible!=true)throw new InvalidOperationException("Shelf missing");
                log.AppendLine("PASS production popup click "+action+" round="+round);
            }
            foreach(var pin in pins.ToArray())pin.Close();shelf?.Close();
            if(tray?.Visible!=true||toolbar?.IsVisible!=true)throw new InvalidOperationException("Resident UI lost");
            log.AppendLine("PASS resident tray/toolbar after content close");
        }
        if(new ScreenMark.Core.Store(root).Items.Count!=3)throw new InvalidOperationException("Restart persistence missing");
        log.AppendLine("PASS persisted shelf reload");
    }catch(Exception error){log.AppendLine("FAIL "+error);}finally{File.WriteAllText(Path.Combine(root,"lifecycle.txt"),log.ToString());toolbar?.CloseForExit();Shutdown(log.ToString().Contains("FAIL")?1:0);}}
    void Quit(){toolbar?.CloseForExit();Shutdown();}
    protected override void OnSessionEnding(SessionEndingCancelEventArgs e){toolbar?.CloseForExit();base.OnSessionEnding(e);}
    void ToggleToolbar(){settings.ToolbarVisible=!settings.ToolbarVisible;toolbar?.ApplyVisibility(settings.ToolbarVisible);ScreenMark.Core.AtomicJson.Write(SettingsPath,settings);}
    void RecordRegion(){if(recording!.IsBusy)return;var hidden=toolbar?.Suspend();try{new Selection(r=>{try{StartRecording(new(r.X,r.Y,r.Width,r.Height));}catch(Exception error){System.Windows.MessageBox.Show(error.Message,"ScreenMark");}finally{hidden?.Dispose();}},cancelled:()=>hidden?.Dispose()).Show();}catch{hidden?.Dispose();throw;}}
    void StartRecording(System.Drawing.Rectangle region){if(recording!.IsBusy)return;var hidden=toolbar?.Suspend();try{recording.Start(region,RecordingDirectory,path=>{try{RecordingCompleted(path);}finally{hidden?.Dispose();}},error=>{hidden?.Dispose();System.Windows.MessageBox.Show(error,"ScreenMark");},()=>hidden?.Dispose());}catch{hidden?.Dispose();throw;}}
    string RecordingDirectory => DataPaths.OutputDirectory(settings.RecordingDirectory);
    void RecordingCompleted(string path) {try{store ??= new(directory);store.Add(path);ShowShelf();var files=new System.Collections.Specialized.StringCollection{path};if(settings.RecordingAutoCopy)System.Windows.Clipboard.SetFileDropList(files);}catch(Exception error){System.Windows.MessageBox.Show(error.Message,"ScreenMark");}}
    void ConfigureHost() {
        bool registered;
        try { registered=LoginStartup.Enabled(); }
        catch(Exception error) { System.Windows.MessageBox.Show(error.Message,"ScreenMark");return; }
        settings.LaunchAtLogin=registered;
        var window=new HostPreferences(settings,commands.Keys);var command=window.Command;var key=window.Key;var startup=window.Startup;var language=window.LanguageChoice;var visible=window.Toolbar;var save=window.Save;
        save.Click+=(_,_)=>{var id=(string)command.SelectedValue;var old=settings.Shortcuts.GetValueOrDefault(id);var hadOld=settings.Shortcuts.ContainsKey(id);var original=System.Text.Json.JsonSerializer.Serialize(settings);bool saved=false;try{
            ScreenMark.Core.Shortcut? next=string.IsNullOrWhiteSpace(key.Text)?null:ScreenMark.Core.Shortcut.Parse(key.Text);
            if(next!=null && settings.Shortcuts.Any(pair=>pair.Key!=id && pair.Value==next.Value))throw new InvalidOperationException(Ui.T("快捷键重复","Duplicate shortcut"));
            if(hotkeys.Remove(id,out var previous))previous.Dispose();
            try{if(next is {} shortcut)hotkeys[id]=new(shortcut.Modifiers,shortcut.Key,commands[id]);}catch{if(hadOld)hotkeys[id]=new(old.Modifiers,old.Key,commands[id]);throw;}
            if(next is {} value)settings.Shortcuts[id]=value;else settings.Shortcuts.Remove(id);
            settings.ToolbarVisible=visible.IsChecked==true;toolbar?.ApplyVisibility(settings.ToolbarVisible);settings.LaunchAtLogin=startup.IsChecked==true;settings.Language=(string)language.SelectedValue;settings.AutoSaveScreenshots=window.AutoSave.IsChecked==true;settings.AutoEditCapture=window.AutoEdit.IsChecked==true;settings.RecordingAutoCopy=window.AutoCopy.IsChecked==true;settings.ScreenshotDirectory=window.Screenshots.Text.Trim();settings.RecordingDirectory=window.Recordings.Text.Trim();foreach(var folder in new[]{settings.ScreenshotDirectory,settings.RecordingDirectory})if(folder.Length>0&&!Path.IsPathFullyQualified(folder))throw new InvalidOperationException(Ui.T("请填写绝对目录路径","Use an absolute folder path"));
            DataPaths.OutputDirectory(settings.ScreenshotDirectory);
            DataPaths.OutputDirectory(settings.RecordingDirectory);
            ScreenMark.Core.AtomicJson.Write(SettingsPath,settings);saved=true;
            if (registered != settings.LaunchAtLogin) LoginStartup.Set(settings.LaunchAtLogin);
            window.Close();
        }catch(Exception error){var restored=System.Text.Json.JsonSerializer.Deserialize<ScreenMark.Core.Settings>(original)!;foreach(var property in typeof(ScreenMark.Core.Settings).GetProperties())if(property.CanWrite)property.SetValue(settings,property.GetValue(restored));toolbar?.ApplyVisibility(settings.ToolbarVisible);if(hotkeys.Remove(id,out var failed))failed.Dispose();try{if(hadOld)hotkeys[id]=new(old.Modifiers,old.Key,commands[id]);if(saved)ScreenMark.Core.AtomicJson.Write(SettingsPath,settings);}catch(Exception rollback){System.Windows.MessageBox.Show(rollback.Message,"ScreenMark restore");}System.Windows.MessageBox.Show(error.Message,"ScreenMark");}};window.ShowDialog();
    }
    ScreenMark.Core.Store? store;
    Shelf? shelf;
    void ShowShelf() { if(shelf!=null){shelf.Refresh();shelf.Show();shelf.Activate();return;} store ??= new(directory); shelf = new Shelf(store, path => { if (path.EndsWith(".png")) studio!.EditWithResult(ImageFiles.Load(path),HandleOutput); else System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(path) { UseShellExecute = true }); });shelf.Closed+=(_,_)=>shelf=null;shelf.Show(); }
    static void PrepareDialog(Microsoft.Win32.FileDialog dialog)
    {
        if (DataPaths.IsolatedRoot is not { } root) return;
        dialog.InitialDirectory = root;
        dialog.AddToRecent = false;
    }
    void Capture() {
        var suspension=studio!.SuspendForCapture();
        var toolbarLease=toolbar?.Suspend();
        try {new Selection(r=>{try{CaptureRegion(new(r.X,r.Y,r.Width,r.Height));}catch(Exception error){System.Windows.MessageBox.Show(error.Message);}finally{suspension.Dispose();toolbarLease?.Dispose();}},cancelled:()=>{suspension.Dispose();toolbarLease?.Dispose();}).Show();}
        catch{suspension.Dispose();toolbarLease?.Dispose();throw;}
    }
    [System.Runtime.InteropServices.DllImport("dwmapi.dll")]static extern int DwmFlush();
    void CaptureRegion(System.Drawing.Rectangle bounds)
    {
        using var suspension=studio!.SuspendForCapture();
        using var toolbarLease=toolbar?.Suspend();
        DwmFlush();
        bounds=System.Drawing.Rectangle.Intersect(bounds,System.Windows.Forms.SystemInformation.VirtualScreen);
        if(bounds.Width<=0||bounds.Height<=0)throw new InvalidOperationException("Selected region is outside the desktop.");
        using var bitmap = new System.Drawing.Bitmap(bounds.Width, bounds.Height);
        using (var graphics = System.Drawing.Graphics.FromImage(bitmap)) graphics.CopyFromScreen(bounds.Location, System.Drawing.Point.Empty, bounds.Size);
        using var stream = new MemoryStream(); bitmap.Save(stream, System.Drawing.Imaging.ImageFormat.Png); stream.Position = 0;
        var image = new BitmapImage(); image.BeginInit(); image.CacheOption = BitmapCacheOption.OnLoad; image.StreamSource = stream; image.EndInit(); image.Freeze();
        if(settings.AutoSaveScreenshots){try{var folder=DataPaths.OutputDirectory(settings.ScreenshotDirectory);Directory.CreateDirectory(folder);OutputFiles.Save(image,Path.Combine(folder,"ScreenMark-"+DateTime.Now.ToString("yyyyMMdd-HHmmss")+"-"+Guid.NewGuid().ToString("N")+".png"));}catch(Exception error){System.Windows.MessageBox.Show(error.Message,"ScreenMark");}}
        if(settings.AutoEditCapture)studio!.EditWithResult(image,HandleOutput);else new CaptureActions(image,HandleResult,()=>studio!.EditWithResult(image,HandleOutput)).Show();
    }
    readonly List<Pin> pins = new();
    BitmapSource? lastPin;
    void ShowPin(BitmapSource image){var pin=new Pin(image,studio!,HandleOutput);pins.Add(pin);pin.Closed+=(_,_)=>{pins.Remove(pin);lastPin=pin.Source;};pin.Show();}
    void HandleResult(BitmapSource result,string action)=>HandleOutput(result,action);
    bool HandleOutput(BitmapSource result,string action){try{return TryHandleResult(result,action);}catch(Exception error){System.Windows.MessageBox.Show(error.Message,"ScreenMark");return false;}}
    bool TryHandleResult(BitmapSource result, string action) {
        if(action=="cancel")return false;
        if(action=="copy") { System.Windows.Clipboard.SetImage(result); return true; }
        if(action=="pin" || action=="apply") { ShowPin(result);return true; }
        if(action=="save")return OutputFiles.SaveSelected(result,()=>{var dialog=new Microsoft.Win32.SaveFileDialog{Title=Ui.T("保存图像","Save image"),Filter=Ui.T("PNG 图像|*.png","PNG image|*.png"),FileName="ScreenMark.png"};PrepareDialog(dialog);return dialog.ShowDialog()==true?dialog.FileName:null;});
        if(action=="hang"){store??=new(directory);OutputFiles.Hang(result,store);try{ShowShelf();}catch(Exception error){System.Windows.MessageBox.Show(error.Message,"ScreenMark");}return true;}

        return false;
    }
    protected override void OnExit(ExitEventArgs e) { toolbar?.CloseForExit(); escape?.Dispose(); foreach(var key in hotkeys.Values)key.Dispose(); tray?.Dispose(); recording?.Dispose(); studio?.Dispose(); singleton.Dispose(); base.OnExit(e); }
}
