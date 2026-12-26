using System;
using System.Runtime.InteropServices;
using System.Windows.Threading;
namespace ScreenMark.App;
// Installed only while a presentation effect exists. Local application windows own their Esc.
sealed class EffectEscape : IDisposable
{
    delegate nint HookCallback(int code,nint message,nint data);
    [DllImport("user32.dll",SetLastError=true)]static extern nint SetWindowsHookEx(int kind,HookCallback callback,nint module,uint thread);
    [DllImport("user32.dll")]static extern bool UnhookWindowsHookEx(nint hook);
    [DllImport("user32.dll")]static extern nint CallNextHookEx(nint hook,int code,nint message,nint data);
    [DllImport("user32.dll")]static extern nint GetForegroundWindow();
    [DllImport("user32.dll")]static extern short GetAsyncKeyState(int key);
    [DllImport("user32.dll")]static extern uint GetWindowThreadProcessId(nint window,out uint pid);
    [DllImport("kernel32.dll",CharSet=CharSet.Unicode)]static extern nint GetModuleHandle(string? module);
    readonly Func<bool> active,dismiss;readonly HookCallback callback;readonly DispatcherTimer timer;
    nint hook;bool consumed;
    public EffectEscape(Func<bool> active,Func<bool> dismiss)
    {
        this.active=active;this.dismiss=dismiss;callback=Key;
        timer=new DispatcherTimer{Interval=TimeSpan.FromMilliseconds(150)};timer.Tick+=(_,_)=>Sync();timer.Start();
    }
    void Sync()
    {
        if(active()){if(hook==0)hook=SetWindowsHookEx(13,callback,GetModuleHandle(null),0);}
        else if(hook!=0){UnhookWindowsHookEx(hook);hook=0;consumed=false;}
    }
    nint Key(int code,nint message,nint data)
    {
        if(code>=0&&Marshal.ReadInt32(data)==27)
        {
            if(message==0x101||message==0x105){if(consumed){consumed=false;return 1;}}
            if(message==0x100||message==0x104)
            {
                if(consumed)return 1;
                foreach(var modifier in new[]{0x10,0x11,0x12,0x5b,0x5c})if((GetAsyncKeyState(modifier)&0x8000)!=0)return CallNextHookEx(hook,code,message,data);
                GetWindowThreadProcessId(GetForegroundWindow(),out var pid);
                if(ScreenMark.Core.EscapePolicy.Dismiss(pid==(uint)Environment.ProcessId,()=>false,()=>false,dismiss)){consumed=true;return 1;}
            }
        }
        return CallNextHookEx(hook,code,message,data);
    }
    public void Dispose(){timer.Stop();if(hook!=0){UnhookWindowsHookEx(hook);hook=0;}}
}
