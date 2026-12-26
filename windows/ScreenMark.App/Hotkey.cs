using System;
using System.Runtime.InteropServices;
using System.Windows.Interop;
namespace ScreenMark.App;
sealed class Hotkey : IDisposable {
 [DllImport("user32.dll")] static extern bool RegisterHotKey(nint h,int id,uint modifiers,uint key);
 [DllImport("user32.dll")] static extern bool UnregisterHotKey(nint h,int id);
 readonly HwndSource source;readonly Action action;
 public Hotkey(uint modifiers,uint key,Action action){this.action=action;source=new HwndSource(new HwndSourceParameters("ScreenMark.Hotkey"){Width=0,Height=0,WindowStyle=0});source.AddHook(Hook);if(!RegisterHotKey(source.Handle,1,modifiers|0x4000,key)){source.Dispose();throw new InvalidOperationException(Ui.T("快捷键冲突","Shortcut already in use"));}}
 nint Hook(nint h,int msg,nint w,nint l,ref bool handled){if(msg==0x312){action();handled=true;}return 0;}
 public void Dispose(){UnregisterHotKey(source.Handle,1);source.Dispose();}
}
