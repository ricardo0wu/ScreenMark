using ScreenMark.Core;
var fresh = System.Text.Json.JsonSerializer.Deserialize<Settings>("{}")!;
var legacy = System.Text.Json.JsonSerializer.Deserialize<Settings>("{\"ToolbarX\":80,\"ToolbarY\":80}")!;
if (fresh.ToolbarX != null || fresh.ToolbarY != null || System.Text.Json.JsonSerializer.Serialize(fresh).Contains("ToolbarX") ||
    legacy.ToolbarX != 80 || legacy.ToolbarY != 80) throw new Exception("automatic and saved toolbar placement");
Console.WriteLine("PASS unsaved toolbar placement and explicit legacy coordinates");
var preference=new Settings{ToolbarX=-1600,ToolbarY=-120,ToolbarVisible=false,AutoSaveScreenshots=true,AutoEditCapture=true,RecordingAutoCopy=false};var restored=System.Text.Json.JsonSerializer.Deserialize<Settings>(System.Text.Json.JsonSerializer.Serialize(preference))!;if(restored.ToolbarX!=-1600||restored.ToolbarY!=-120||restored.ToolbarVisible||!restored.AutoSaveScreenshots||!restored.AutoEditCapture||restored.RecordingAutoCopy)throw new Exception("host preference roundtrip");
if(Shortcut.Parse("Ctrl+Alt+2")!=new Shortcut(3,0x32))throw new Exception("shortcut parsing");try{Shortcut.Parse("Ctrl+C");throw new Exception("expected unsafe shortcut rejection");}catch(FormatException){}
var qr=new ZXing.BarcodeWriterPixelData{Format=ZXing.BarcodeFormat.QR_CODE,Options=new ZXing.Common.EncodingOptions{Width=160,Height=160,Margin=4}}.Write("ScreenMark local test");var gray=new byte[qr.Width*qr.Height];for(var i=0;i<gray.Length;i++)gray[i]=qr.Pixels[i*4];if(Barcodes.Decode(gray,qr.Width,qr.Height)!="ScreenMark local test")throw new Exception("barcode decode");
var root=Path.Combine(Path.GetTempPath(),Guid.NewGuid().ToString());Directory.CreateDirectory(root);
try { var a=Path.Combine(root,"a.png");var b=Path.Combine(root,"b.mp4");File.WriteAllText(a,"");File.WriteAllText(b,"");var s=new Store(root);s.Add(a);s.Add(b);s.Move(1,0);if(new Store(root).Items[0]!=b)throw new Exception("restart sort");if(PixelRect.Between(-200,-100,50,20)!=new PixelRect(-200,-100,250,120))throw new Exception("negative coordinates");Directory.CreateDirectory(Path.Combine(root,"index.json.tmp"));try{s.Move(0,1);throw new Exception("expected failure");}catch(UnauthorizedAccessException){}if(s.Items[0]!=b)throw new Exception("rollback");bool effect=false;if(!EscapePolicy.Dismiss(false,()=>true,()=>throw new Exception("priority"),()=>{effect=true;return true;})||effect)throw new Exception("escape");if(EscapePolicy.Dismiss(true,()=>true,()=>true,()=>true))throw new Exception("editor priority");Directory.Delete(Path.Combine(root,"index.json.tmp"));var external=Path.Combine(Path.GetTempPath(),Guid.NewGuid()+".png");File.WriteAllText(external,"owned by user");try{s.Add(external);if(s.IsManaged(external))throw new Exception("external ownership");s.Remove(external);if(!File.Exists(external))throw new Exception("external deletion");}finally{File.Delete(external);}Console.WriteLine("PASS barcode roundtrip, shortcut safety, external file protection, Esc priority, editor ownership, restart ordering, negative coordinates, save failure rollback"); }finally{Directory.Delete(root,true);}

var isolated = Directory.CreateTempSubdirectory("ScreenMark-login-").FullName;
Environment.SetEnvironmentVariable("SCREENMARK_DATA_ROOT", isolated);
try
{
    if (ScreenMark.DataPaths.Media != isolated || ScreenMark.DataPaths.StudioSettings != Path.Combine(isolated,"studio.json")) throw new Exception("profile root");
    var child = Path.Combine(isolated, "video");
    if (ScreenMark.DataPaths.OutputDirectory(child) != child || ScreenMark.DataPaths.OutputDirectory("") != isolated) throw new Exception("output root");
    foreach (var invalid in new[]{isolated+"-sibling",Path.Combine(isolated,"..","external")})
    {
        try { ScreenMark.DataPaths.OutputDirectory(invalid); throw new Exception("isolation escaped"); }
        catch (ArgumentException) { }
    }
    if (ScreenMark.App.LoginStartup.Enabled()) throw new Exception("isolated Run initially set");
    ScreenMark.App.LoginStartup.Set(true);
    var file = Path.Combine(isolated,"login-startup.json");
    if (!ScreenMark.App.LoginStartup.Enabled() || System.Text.Json.JsonSerializer.Deserialize<string>(File.ReadAllText(file)) != "\"" + Environment.ProcessPath + "\"") throw new Exception("login quoting");
    ScreenMark.App.LoginStartup.Set(false);
    if (ScreenMark.App.LoginStartup.Enabled() || File.Exists(file)) throw new Exception("isolated Run left behind");
    Console.WriteLine("PASS isolated studio, media, output containment and login on/off with quoted executable");
}
finally { Directory.Delete(isolated,true); }

var scene = new PixelRect(0,0,3024,1898);
if (PixelRect.OnRelease(130,340,820,580,scene) != new PixelRect(130,340,690,240) ||
    PixelRect.OnRelease(820,580,130,340,scene) != new PixelRect(130,340,690,240) ||
    PixelRect.OnRelease(130,340,131,339,scene) != scene ||
    PixelRect.OnRelease(130,340,131,580,scene) == scene)
    throw new Exception("mouse-up must use the drag bounds and snap only clicks");
Console.WriteLine("PASS selection release, reverse drag, click snap and narrow drag");
