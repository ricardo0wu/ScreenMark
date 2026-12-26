using System.IO;
using System.Text.Json;
namespace ScreenMark.Recording;
internal sealed record Preferences(bool System=true,bool Microphone=false,bool Cursor=true,int Fps=30)
{
    static string Folder=>DataPaths.RecordingSettings;
    internal static Preferences Load(){try{return JsonSerializer.Deserialize<Preferences>(File.ReadAllText(Path.Combine(Folder,"preferences.json")))??new();}catch{return new();}}
    internal void Save(){try{Directory.CreateDirectory(Folder);var p=Path.Combine(Folder,"preferences.json");File.WriteAllText(p+".tmp",JsonSerializer.Serialize(this));File.Move(p+".tmp",p,true);}catch{Log("preferences-save-failed");}}
    internal static void Log(string code){try{Directory.CreateDirectory(Folder);var p=Path.Combine(Folder,"diagnostics.log");if(File.Exists(p)&&new FileInfo(p).Length>65536)File.Move(p,p+".previous",true);File.AppendAllText(p,$"{DateTime.UtcNow:O} {code}\n");}catch{}}
}
public sealed class RecordingTerminalGate
{
    int finished;
    public bool TryFinish()=>Interlocked.Exchange(ref finished,1)==0;
}
