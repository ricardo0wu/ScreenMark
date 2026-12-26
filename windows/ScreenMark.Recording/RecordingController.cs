using System.Drawing;
using System.IO;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Threading;

namespace ScreenMark.Recording;
public sealed class RecordingController : IDisposable
{
    readonly Dispatcher dispatcher = Dispatcher.CurrentDispatcher;
    readonly bool chinese;
    NativeBackend? recorder;
    Window? options, controls;
    RecordingFrame? frame;
    Action<string>? completed, failed;
    Action? cancelled;
    string? temporary, destination;
    bool disposed, system = true, microphone, cursor = true;
    int fps=30;
    bool stopping,preservePartial;
    DispatcherTimer? timeout;
    RecordingTerminalGate terminal=new();
    public bool IsRecording { get; private set; }
    public bool IsBusy { get; private set; }
    public RecordingController(bool chinese) { this.chinese=chinese; var saved=Preferences.Load(); system=saved.System;microphone=saved.Microphone;cursor=saved.Cursor;fps=new[]{15,30,60}.Contains(saved.Fps)?saved.Fps:30; if (Thread.CurrentThread.GetApartmentState()!=ApartmentState.STA) throw new InvalidOperationException("STA required"); }
    string T(string en,string zh)=>chinese?zh:en;
    public void Configure() { dispatcher.VerifyAccess(); if (!IsBusy && options==null) ShowOptions(null); }
    void ShowOptions(Action? start)
    {
        var panel=new StackPanel { Margin=new Thickness(18) };
        CheckBox Check(string text,bool value) { var c=new CheckBox { Content=text,IsChecked=value,Margin=new Thickness(0,7,0,7) }; panel.Children.Add(c); return c; }
        var s=Check(T("System audio","系统声音"),system); var m=Check(T("Microphone","麦克风"),microphone); var c=Check(T("Show cursor","显示鼠标"),cursor);
        var rate=new ComboBox { ItemsSource=new[] {15,30,60},SelectedItem=fps,Margin=new Thickness(0,8,0,8) };panel.Children.Add(new TextBlock { Text=T("Frames per second","每秒帧数") });panel.Children.Add(rate);
        var button=new Button { Content=start==null?T("Save","保存"):T("Start recording","开始录制"),Margin=new Thickness(0,12,0,0),Padding=new Thickness(12,6,12,6) };
        panel.Children.Add(button);
        options=new Window { Title=T("ScreenMark · Recording","ScreenMark · 录屏"),Content=panel,SizeToContent=SizeToContent.WidthAndHeight,WindowStartupLocation=WindowStartupLocation.CenterScreen,ResizeMode=ResizeMode.NoResize };
        bool accepted=false;
        button.Click+=(_,_)=>{ system=s.IsChecked==true; microphone=m.IsChecked==true; cursor=c.IsChecked==true; fps=(int)rate.SelectedItem; new Preferences(system,microphone,cursor,fps).Save(); accepted=true; options.Close(); start?.Invoke(); };
        options.Closed+=(_,_)=>{ options=null; if(!accepted && IsBusy) Finish(null,null); };
        options.Show();
    }
    public void Start(Rectangle regionPx,string outputDirectory,Action<string> completed,Action<string> failed,Action cancelled)
    {
        dispatcher.VerifyAccess(); ObjectDisposedException.ThrowIf(disposed,this); if(IsBusy) throw new InvalidOperationException("Recording is busy");
        options?.Close();
        terminal=new();stopping=false;preservePartial=false;Preferences.Log("session-preflight");
        this.completed=completed; this.failed=failed; this.cancelled=cancelled; IsBusy=true;
        try { var region=RecordingGeometry.Normalize(regionPx); var directory=DataPaths.OutputDirectory(outputDirectory); Directory.CreateDirectory(directory); destination=Path.Combine(directory,$"ScreenMark-{DateTime.Now:yyyyMMdd-HHmmss}-{Guid.NewGuid():N}.mp4"); temporary=destination+".partial.mp4"; ShowOptions(()=>Begin(region)); }
        catch(Exception e) { Finish(null,e.Message); }
    }
    void Begin(Rectangle region)
    {
        try {
            BackendDependencies.Validate();
            var desktop=RecordingFrame.Desktop;
            recorder=new NativeBackend(dispatcher);
            var active=recorder;
            recorder.Completed+=path=>{if(recorder==active)Finish(path,null);};
            recorder.Failed+=error=>{if(recorder==active)Finish(null,error);};
            recorder.Status+=status=>{if(recorder==active&&IsBusy&&!stopping)IsRecording=status=="Recording";};
            frame=new RecordingFrame(region,r=>{ try { recorder?.Move(r,desktop); } catch(Exception e) { Finish(null,e.Message); } });
            frame.DisplayChanged+=()=>{ Preferences.Log("display-change-stop");if(controls!=null)controls.Title=T("Display changed · Saving recording","显示器已变更 · 正在保存录制");Stop(); };
            frame.Show();
            var row=new StackPanel { Orientation=Orientation.Horizontal,Margin=new Thickness(10) };
            var time=new TextBlock { Width=95,VerticalAlignment=VerticalAlignment.Center }; row.Children.Add(time);
            var stop=new Button { Content=T("Stop ■","停止 ■"),Padding=new Thickness(12,6,12,6) }; row.Children.Add(stop); stop.Click+=(_,_)=>Stop();
            var mute=new CheckBox { Content=T("Mute","静音"),Margin=new Thickness(12,0,0,0),VerticalAlignment=VerticalAlignment.Center }; row.Children.Add(mute); mute.Click+=(_,_)=>{try{recorder?.Audio(system&&mute.IsChecked!=true,microphone&&mute.IsChecked!=true);}catch(Exception e){Finish(null,e.Message);}};
            var clock=new System.Diagnostics.Stopwatch();
            var pause=new Button { Content=T("Pause","暂停"),Margin=new Thickness(10,0,0,0),Padding=new Thickness(10,6,10,6) };row.Children.Add(pause); bool paused=false; pause.Click+=(_,_)=>{ try { if(paused){recorder?.Resume();clock.Start();}else {recorder?.Pause();clock.Stop();}paused=!paused;pause.Content=paused?T("Resume","继续"):T("Pause","暂停"); }catch(Exception e){Finish(null,e.Message);} };
            controls=new Window { Title="ScreenMark",Content=row,SizeToContent=SizeToContent.WidthAndHeight,Topmost=true,ResizeMode=ResizeMode.NoResize }; controls.SourceInitialized+=(_,_)=>RecordingFrame.Exclude(controls); controls.Closing+=(_,e)=>{ if(IsBusy) { e.Cancel=true; Stop(); } };
            controls.Show();frame.AttachControls(controls);
            clock.Start(); var timer=new DispatcherTimer(TimeSpan.FromSeconds(1),DispatcherPriority.Background,(_,_)=>time.Text=clock.Elapsed.ToString(@"hh\:mm\:ss"),dispatcher); controls.Closed+=(_,_)=>timer.Stop();
            Preferences.Log("capture-start");recorder.Record(temporary!,region,desktop,system,microphone,cursor,fps);
        } catch(Exception e) { Finish(null,T("Recording failed. Check audio devices, microphone privacy, Media Foundation and VC++ runtime: ","录制失败，请检查音频设备、麦克风权限、Media Foundation 和 VC++ 运行库：")+e.Message); }
    }

    public void Stop()
    {
        dispatcher.VerifyAccess(); if(!IsBusy || recorder==null || stopping)return;
        stopping=true;IsRecording=false;Preferences.Log("stop-requested");
        timeout=new DispatcherTimer(TimeSpan.FromSeconds(20),DispatcherPriority.Background,(_,_)=>{timeout?.Stop();preservePartial=true;Finish(null,T("Recorder finalization timed out; partial recording retained for recovery.","录制收尾超时；已保留临时文件供恢复。")+" "+temporary);},dispatcher);
        try { recorder.Stop(); } catch(Exception e) { Finish(null,e.Message); }
    }
    void Finish(string? path,string? error)
    {
        if(!IsBusy || !terminal.TryFinish())return;timeout?.Stop();timeout=null;Preferences.Log(path!=null?"session-complete":error!=null?"session-failed":"session-cancelled"); IsBusy=false; IsRecording=false;
        var retired=recorder;recorder=null; var cleanup=path==null&&!preservePartial?temporary:null; if(retired!=null) _=Task.Run(()=>{try{retired.Dispose();if(cleanup!=null)File.Delete(cleanup);}catch{Preferences.Log("backend-cleanup-failed");}}); frame?.Close(); frame=null; controls?.Close(); controls=null; options?.Close(); options=null;
        try { if(path!=null && temporary!=null && destination!=null) File.Move(temporary,destination,false); } catch(Exception e) { path=null;error=e.Message; }
        if(path==null && temporary!=null && !preservePartial) { try { File.Delete(temporary); } catch { } }
        var ok=completed;var fail=failed;var cancel=cancelled;completed=null;failed=null;cancelled=null;
        if(path!=null)ok?.Invoke(destination!);else if(error!=null)fail?.Invoke(error);else cancel?.Invoke();
    }
    internal void StartWindowForSelfCheck(IntPtr hwnd,string folder,Action<string> success,Action<string> failure)
    {
        dispatcher.VerifyAccess();if(IsBusy)throw new InvalidOperationException("Busy");ObjectDisposedException.ThrowIf(disposed,this);
        Directory.CreateDirectory(folder);destination=Path.Combine(Path.GetFullPath(folder),"isolated-"+Guid.NewGuid().ToString("N")+".mp4");temporary=destination+".partial.mp4";
        completed=success;failed=failure;cancelled=()=>failure("Cancelled");terminal=new();stopping=false;preservePartial=false;IsBusy=true;
        try{recorder=new NativeBackend(dispatcher);var active=recorder;recorder.Completed+=p=>{if(recorder==active)Finish(p,null);};recorder.Failed+=e=>{if(recorder==active)Finish(null,e);};recorder.Status+=s=>{if(recorder==active&&!stopping)IsRecording=s=="Recording";};recorder.RecordWindow(temporary,hwnd);}catch(Exception e){Finish(null,e.Message);}
    }
    internal void MoveForSelfCheck(Rectangle region){dispatcher.VerifyAccess();frame?.MoveForSelfCheck(region);}
    public void Dispose() { dispatcher.VerifyAccess(); if(disposed)return;disposed=true;Finish(null,null);options?.Close(); }
}
