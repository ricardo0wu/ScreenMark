using System;
using System.Collections.Generic;
using System.Text;
using System.Runtime.InteropServices;
using ScreenRecorderLib;
internal static class Program
{
    [DllImport("user32.dll")]static extern bool SetProcessDpiAwarenessContext(IntPtr context);
    [StructLayout(LayoutKind.Sequential)]struct Rect {public int Left,Top,Right,Bottom;}
    [StructLayout(LayoutKind.Sequential,CharSet=CharSet.Unicode)]struct Info {public int Size;public Rect Monitor,Work;public uint Flags;[MarshalAs(UnmanagedType.ByValTStr,SizeConst=32)]public string Device;}
    delegate bool Callback(IntPtr h,IntPtr dc,IntPtr rect,IntPtr data);
    [DllImport("user32.dll")]static extern bool EnumDisplayMonitors(IntPtr dc,IntPtr clip,Callback callback,IntPtr data);
    [DllImport("user32.dll",CharSet=CharSet.Unicode)]static extern bool GetMonitorInfo(IntPtr h,ref Info info);
    [DllImport("user32.dll")]static extern uint GetWindowThreadProcessId(IntPtr hwnd,out uint pid);
    static readonly object gate=new object();
    static void Send(string type,string value=""){lock(gate){Console.WriteLine(type+" "+Convert.ToBase64String(Encoding.UTF8.GetBytes(value)));Console.Out.Flush();}}
    [STAThread]static int Main()
    {
        SetProcessDpiAwarenessContext(new IntPtr(-4));
        try { Run();return 0; }catch(Exception e){Send("FAIL",e.GetType().Name+": "+e.Message);return 1;}
    }
    static void Run()
    {
        Recorder? recorder=null;
        try {
            string? line;
            while((line=Console.ReadLine())!=null)
            {
                var p=line.Split('|');
                if(p[0]=="START")
                {
                    int ox=int.Parse(p[1]),oy=int.Parse(p[2]);var sources=new List<RecordingSourceBase>();
                    if(p.Length<=12)EnumDisplayMonitors(IntPtr.Zero,IntPtr.Zero,(h,dc,r,data)=>{var info=new Info{Size=Marshal.SizeOf(typeof(Info)),Device=""};if(!GetMonitorInfo(h,ref info))return false;sources.Add(new DisplayRecordingSource(info.Device){Position=new ScreenPoint(info.Monitor.Left-ox,info.Monitor.Top-oy),OutputSize=new ScreenSize(info.Monitor.Right-info.Monitor.Left,info.Monitor.Bottom-info.Monitor.Top)});return true;},IntPtr.Zero);
                    bool windowOnly=p.Length>12;
                    if(windowOnly){var hwnd=new IntPtr(long.Parse(p[12]));GetWindowThreadProcessId(hwnd,out var owner);if(owner!=uint.Parse(p[13])||owner==0)throw new InvalidOperationException("SKIP: specified test window ownership invalid");sources.Clear();sources.Add(new WindowRecordingSource(hwnd){IsCursorCaptureEnabled=false,IsBorderRequired=false});Send("WINDOW",p[12]);}
                    // ScreenRecorderLib 6.6 uses an explicit frame size for the single-display
                    // capture surface itself. Keep that surface full size so SourceRect can pan.
                    int width=int.Parse(p[5]),height=int.Parse(p[6]);
                    var output=windowOnly
                        ? new OutputOptions{OutputFrameSize=new ScreenSize(width,height)}
                        : new OutputOptions{SourceRect=new ScreenRect(int.Parse(p[3]),int.Parse(p[4]),width,height)};
                    var options=new RecorderOptions{SourceOptions=new SourceOptions{RecordingSources=sources},OutputOptions=output,AudioOptions=new AudioOptions{IsAudioEnabled=p[7]=="1"||p[8]=="1",IsOutputDeviceEnabled=p[7]=="1",IsInputDeviceEnabled=p[8]=="1"},MouseOptions=new MouseOptions{IsMousePointerEnabled=p[9]=="1"},VideoEncoderOptions=new VideoEncoderOptions{Framerate=int.Parse(p[10]),IsFixedFramerate=true,IsThrottlingDisabled=false}};
                    recorder=Recorder.CreateRecorder(options);
                    recorder.OnRecordingComplete+=(s,e)=>Send("DONE",e.FilePath);
                    recorder.OnRecordingFailed+=(s,e)=>Send("FAIL",e.Error);
                    recorder.OnStatusChanged+=(s,e)=>Send("STATUS",e.Status.ToString());
                    recorder.Record(Encoding.UTF8.GetString(Convert.FromBase64String(p[11])));
                }
                else if(p[0]=="STOP")recorder?.Stop();
                else if(p[0]=="PAUSE")recorder?.Pause();
                else if(p[0]=="RESUME")recorder?.Resume();
                else if(p[0]=="MOVE"){recorder?.GetDynamicOptionsBuilder().SetDynamicOutputOptions(new DynamicOutputOptions{SourceRect=new ScreenRect(int.Parse(p[1]),int.Parse(p[2]),int.Parse(p[3]),int.Parse(p[4]))}).Apply();Send("MOVED",string.Join(",",p,1,4));}
                else if(p[0]=="AUDIO")recorder?.GetDynamicOptionsBuilder().SetDynamicAudioOptions(new DynamicAudioOptions{IsOutputDeviceEnabled=p[1]=="1",IsInputDeviceEnabled=p[2]=="1"}).Apply();
                else if(p[0]=="EXIT")break;
            }
        }finally{recorder?.Dispose();}
    }
}
