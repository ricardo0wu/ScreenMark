using System.Text.Json;
namespace ScreenMark.Core;
public record PixelRect(int X,int Y,int Width,int Height) { public static PixelRect Between(int x,int y,int x2,int y2)=>new(Math.Min(x,x2),Math.Min(y,y2),Math.Abs(x2-x),Math.Abs(y2-y));

    public static PixelRect? OnRelease(int x, int y, int endX, int endY, PixelRect? hovered)
    {
        var drag = Between(x, y, endX, endY);
        return drag.Width <= 2 && drag.Height <= 2 ? hovered : drag;
    }
}
public sealed class Settings { public bool AutoSaveScreenshots {get;set;} public bool AutoEditCapture {get;set;} public bool RecordingAutoCopy {get;set;}=true; public string ScreenshotDirectory {get;set;}=""; public string RecordingDirectory {get;set;}=""; public bool ToolbarVisible {get;set;}=true;
 // Missing coordinates follow the active work area. Keep explicit legacy positions, including (80,80).
 [System.Text.Json.Serialization.JsonIgnore(Condition=System.Text.Json.Serialization.JsonIgnoreCondition.WhenWritingNull)]
 public double? ToolbarX {get;set;}
 [System.Text.Json.Serialization.JsonIgnore(Condition=System.Text.Json.Serialization.JsonIgnoreCondition.WhenWritingNull)]
 public double? ToolbarY {get;set;}
 public bool Chinese {get;set;} public string Language {get;set;}="auto"; public Dictionary<string,Shortcut> Shortcuts {get;set;}=new(){{"capture",new(3,0x32)}}; public bool LaunchAtLogin {get;set;} public uint CaptureKey {get;set;}=0x32; public uint CaptureModifiers {get;set;}=6; }
public sealed class Store {
 public List<string> Items {get;private set;}=[];
 public string RootPath=>root;
 readonly string root,index;
 public Store(string root){this.root=Path.GetFullPath(root);Directory.CreateDirectory(this.root);index=Path.Combine(root,"index.json");if(File.Exists(index)) Items=JsonSerializer.Deserialize<List<string>>(File.ReadAllText(index))?.Where(File.Exists).ToList()??[];}
 public void Save(){var temp=index+".tmp";File.WriteAllText(temp,JsonSerializer.Serialize(Items));File.Move(temp,index,true);}
 public void Add(string path){var next=Items.ToList();Items.Add(Path.GetFullPath(path));try{Save();}catch{Items=next;throw;}}
 public void Move(int from,int to){var old=Items.ToList();var item=Items[from];Items.RemoveAt(from);Items.Insert(to,item);try{Save();}catch{Items=old;throw;}}
 public void Remove(string path){var old=Items.ToList();Items.Remove(path);try{Save();}catch{Items=old;throw;}}
 public bool IsManaged(string path)=>Path.GetDirectoryName(Path.GetFullPath(path))==root;
}
public static class EscapePolicy {
 public static bool Dismiss(bool editorHasFocus,Func<bool> dismissSelection,Func<bool> dismissShelf,Func<bool> dismissEffect) {
  if(editorHasFocus)return false;
  return dismissSelection()||dismissShelf()||dismissEffect();
 }
}
public readonly record struct Shortcut(uint Modifiers,uint Key) {
 public static Shortcut Parse(string text){uint modifiers=0,key=0;foreach(var token in text.Split('+',StringSplitOptions.TrimEntries|StringSplitOptions.RemoveEmptyEntries)){switch(token.ToUpperInvariant()){case "CTRL":modifiers|=2;break;case "ALT":modifiers|=1;break;case "SHIFT":modifiers|=4;break;default:if(key!=0)throw new FormatException("One key required");if(token.Length==1&&char.IsAsciiLetterOrDigit(token[0]))key=char.ToUpperInvariant(token[0]);else if(token.StartsWith('F')&&int.TryParse(token.AsSpan(1),out var f)&&f>=1&&f<=24)key=(uint)(111+f);else throw new FormatException("Use A-Z, 0-9 or F1-F24");break;}}if(key==0 || (modifiers&2)==0 || (modifiers&5)==0)throw new FormatException("Use Ctrl+Alt or Ctrl+Shift to avoid common system shortcuts");return new(modifiers,key);}
 public override string ToString()=>((Modifiers&2)!=0?"Ctrl+":"")+((Modifiers&1)!=0?"Alt+":"")+((Modifiers&4)!=0?"Shift+":"")+(Key>=112&&Key<=135?"F"+(Key-111):((char)Key).ToString());
}
public static class AtomicJson {
 public static void Write<T>(string path,T value){var temporary=path+"."+Guid.NewGuid()+".tmp";try{File.WriteAllText(temporary,JsonSerializer.Serialize(value));File.Move(temporary,path,true);}finally{if(File.Exists(temporary))File.Delete(temporary);}}
}
