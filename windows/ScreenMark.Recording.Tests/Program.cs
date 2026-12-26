using System.Drawing;
using ScreenMark.Recording;
int checks=0;
void Equal(Rectangle expected,Rectangle actual) { checks++;if(expected!=actual)throw new Exception($"{expected} != {actual}"); }
var desktop=new Rectangle(-1920,-1080,4480,2520);
var initial=new Rectangle(-1200,-500,800,600);
Equal(new(-1100,-300,800,600),RecordingGeometry.Move(initial,new(100,100),new(200,300),desktop));
Equal(new(-1920,-1080,800,600),RecordingGeometry.Move(initial,new(100,100),new(-10000,-10000),desktop));
Equal(new(1760,840,800,600),RecordingGeometry.Move(initial,new(100,100),new(10000,10000),desktop));
Equal(new(-1,-3,800,600),RecordingGeometry.Normalize(new(-1,-3,801,601)));
try { RecordingGeometry.Normalize(new(0,0,1,100)); throw new Exception("Validation missing"); } catch(ArgumentException) { checks++; }
// Repeated samples must always use the immutable drag origin, preventing accumulated drift.
for(int i=0;i<1000;i++) Equal(new(-1100,-300,800,600),RecordingGeometry.Move(initial,new(100,100),new(200,300),desktop));
Console.WriteLine($"PASS {checks} geometry assertions");
var screens=new[]{new Rectangle(-1920,0,1920,1080),new Rectangle(0,-900,1600,900)};
foreach(var region in new[]{new Rectangle(-1920,0,1920,1080),new Rectangle(-400,-500,640,480),new Rectangle(0,-900,1600,900),new Rectangle(-1920,-900,3520,1980)})
{
    var placement=ControlPlacement.Place(region,new Size(400,60),screens);
    if(!screens.Any(s=>s.Contains(placement)))throw new Exception("Controls unreachable");checks++;
    var handle=ControlPlacement.Place(region,new Size(100,24),screens,placement);
    if(handle.IntersectsWith(placement))throw new Exception("Handle overlaps controls");checks++;
}
Console.WriteLine($"PASS {checks} total geometry/layout assertions");
var gate=new RecordingTerminalGate();int winners=0;Parallel.For(0,1000,_=>{if(gate.TryFinish())Interlocked.Increment(ref winners);});if(winners!=1)throw new Exception("Duplicate terminal callback");Console.WriteLine("PASS 1000 concurrent terminal attempts: exactly one winner");
FrameEvidence Sample(double request,double actual,int[] rgb,double x,double y)=>new(TimeSpan.FromSeconds(request).Ticks,TimeSpan.FromSeconds(actual).Ticks,333333,30,rgb,new(1600,x,y));
var redFrame=Sample(1,1,new[]{255,1,0},70,140);var greenFrame=Sample(4.5,4.5,new[]{0,255,0},240,200);
if(!FrameAnalysis.Pass(new[]{redFrame,greenFrame},true))throw new Exception("Valid decoded pattern rejected");
if(FrameAnalysis.Pass(new[]{redFrame,greenFrame with { Rgb=new[]{255,1,0} }},true))throw new Exception("Static red false positive");
if(FrameAnalysis.Pass(new[]{redFrame,greenFrame with { ActualSampleTicks=redFrame.ActualSampleTicks }},true))throw new Exception("Stale PTS false positive");
if(FrameAnalysis.Pass(new[]{redFrame,greenFrame with { Marker=redFrame.Marker }},true))throw new Exception("Stationary marker false positive");
if(FrameAnalysis.Pass(new[]{redFrame,greenFrame with { ActualSampleTicks=TimeSpan.FromSeconds(5).Ticks }},true))throw new Exception("Late sample false positive");
if(new DecodeEvidence(640,480,true,219,73000000,new[]{redFrame,greenFrame}).Pass(true))throw new Exception("Audio stream false positive");
if(new DecodeEvidence(640,480,false,90,30000000,new[]{redFrame,greenFrame}).Pass(true))throw new Exception("Short duration false positive");
Console.WriteLine("PASS decoded pattern positive and static-red/stale-PTS/stationary-marker/late-sample/audio/short-duration negatives");
if(MfContracts.Subtype!=new Guid("f7e34c9a-42e8-4714-b74b-cb29d72c35e5"))throw new Exception("MF_MT_SUBTYPE must match Windows SDK mfapi.h");
if(MfContracts.Video!=0xfffffffc||MfContracts.All!=0xfffffffe)throw new Exception("Source Reader SDK stream selectors changed");
Console.WriteLine("PASS Windows SDK media subtype GUID and stream selector contracts");
if(args.Length==1)
{
    using var stream=System.IO.File.OpenRead(args[0]);using var pe=new System.Reflection.PortableExecutable.PEReader(stream);
    var metadata=System.Reflection.Metadata.PEReaderExtensions.GetMetadataReader(pe);
    int token=pe.PEHeaders.CorHeader!.EntryPointTokenOrRelativeVirtualAddress;
    var method=metadata.GetMethodDefinition(System.Reflection.Metadata.Ecma335.MetadataTokens.MethodDefinitionHandle(token&0xffffff));
    var signature=metadata.GetBlobReader(method.Signature);signature.ReadSignatureHeader();signature.ReadCompressedInteger();
    if(signature.ReadSignatureTypeCode()!=System.Reflection.Metadata.SignatureTypeCode.Int32)throw new Exception("Published Harness Main must return Int32, preserving WPF Run exit code");
    Console.WriteLine("PASS actual published Harness PE entry point returns Int32");
}

var profile = Directory.CreateTempSubdirectory("ScreenMark-recording-").FullName;
Environment.SetEnvironmentVariable("SCREENMARK_DATA_ROOT",profile);
try
{
    var prefs = new Preferences(false,false,false,15);
    prefs.Save();
    Preferences.Log("isolated-log");
    var folder = Path.Combine(profile,"Recording");
    if (!File.Exists(Path.Combine(folder,"preferences.json")) || Preferences.Load()!=prefs ||
        !File.ReadAllText(Path.Combine(folder,"diagnostics.log")).Contains("isolated-log")) throw new Exception("recording profile escaped isolation");
    Console.WriteLine("PASS isolated recording preferences save/reload and log");
}
finally { Directory.Delete(profile,true); }
