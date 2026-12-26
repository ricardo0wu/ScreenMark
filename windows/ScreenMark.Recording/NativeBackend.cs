using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Text;
using System.Windows.Threading;
namespace ScreenMark.Recording;
internal sealed class NativeBackend : IDisposable
{
    readonly Dispatcher dispatcher;
    readonly Process process;
    internal event Action<string>? Completed, Failed, Status;
    internal NativeBackend(Dispatcher dispatcher)
    {
        this.dispatcher=dispatcher;
        var exe=Path.Combine(AppContext.BaseDirectory,"RecordingWorker","ScreenMark.Recording.Worker.exe");
        if(!File.Exists(exe))throw new FileNotFoundException("Recording worker is missing; reinstall ScreenMark.");
        BackendDependencies.Validate();
        process=new Process { StartInfo=new ProcessStartInfo(exe) { UseShellExecute=false,CreateNoWindow=true,RedirectStandardInput=true,RedirectStandardOutput=true,RedirectStandardError=true,WorkingDirectory=Path.GetDirectoryName(exe)! },EnableRaisingEvents=true };
        process.Exited+=(_,_)=>dispatcher.BeginInvoke(()=>Failed?.Invoke("Recording worker exited before completion."));
        process.Start();
        _=Task.Run(async()=>{try { while(await process.StandardOutput.ReadLineAsync() is {} line) {var split=line.IndexOf(' ');if(split<0)continue;var kind=line[..split];var value=Encoding.UTF8.GetString(Convert.FromBase64String(line[(split+1)..]));_=dispatcher.BeginInvoke(()=>{if(kind=="DONE")Completed?.Invoke(value);else if(kind=="FAIL")Failed?.Invoke(value);else if(kind=="STATUS")Status?.Invoke(value);else if(kind=="MOVED")Preferences.Log("crop-applied");});} }catch{_=dispatcher.BeginInvoke(()=>Failed?.Invoke("Recording worker communication failed."));}});
        _=Task.Run(async()=>{while(await process.StandardError.ReadLineAsync() is not null) Preferences.Log("worker-stderr");});
    }
    void Send(string command){if(process.HasExited)throw new InvalidOperationException("Recording worker unavailable");process.StandardInput.WriteLine(command);process.StandardInput.Flush();}
    internal void Record(string path,Rectangle region,Rectangle desktop,bool system,bool microphone,bool cursor,int fps)=>Send($"START|{desktop.X}|{desktop.Y}|{region.X-desktop.X}|{region.Y-desktop.Y}|{region.Width}|{region.Height}|{(system?1:0)}|{(microphone?1:0)}|{(cursor?1:0)}|{fps}|{Convert.ToBase64String(Encoding.UTF8.GetBytes(path))}");
    internal void RecordWindow(string path,IntPtr hwnd)=>Send($"START|0|0|0|0|640|480|0|0|0|30|{Convert.ToBase64String(Encoding.UTF8.GetBytes(path))}|{hwnd.ToInt64()}|{Environment.ProcessId}");
    internal void Move(Rectangle region,Rectangle desktop)=>Send($"MOVE|{region.X-desktop.X}|{region.Y-desktop.Y}|{region.Width}|{region.Height}");
    internal void Audio(bool system,bool mic)=>Send($"AUDIO|{(system?1:0)}|{(mic?1:0)}");
    internal void Stop()=>Send("STOP");internal void Pause()=>Send("PAUSE");internal void Resume()=>Send("RESUME");
    public void Dispose(){Completed=null;Failed=null;Status=null;try{if(!process.HasExited){process.StandardInput.WriteLine("EXIT");if(!process.WaitForExit(2000))process.Kill(true);}}catch{}process.Dispose();}
}
