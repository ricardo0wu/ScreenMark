using System.IO;
using System.Text.Json;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using ScreenMark.Recording;
internal static class IsolatedSelfCheck
{
    internal static async Task<int> Run(RecordingController controller,string folder,bool staticRed=false)
    {
        Directory.CreateDirectory(folder);var surface=new Canvas{Background=Brushes.Red};
        var marker=new Border{Background=Brushes.White,Width=40,Height=40};surface.Children.Add(marker);
        var window=new Window{Title="ScreenMark isolated owned capture "+Guid.NewGuid().ToString("N"),Content=surface,Width=640,Height=480,WindowStartupLocation=WindowStartupLocation.CenterScreen};window.Show();
        var hwnd=new WindowInteropHelper(window).Handle;var started=DateTime.UtcNow;var result=new TaskCompletionSource<string>();
        try
        {
            controller.StartWindowForSelfCheck(hwnd,folder,p=>result.TrySetResult(p),e=>result.TrySetException(new InvalidOperationException(e)));
            var deadline=DateTime.UtcNow.AddSeconds(20);while(!controller.IsRecording&&!result.Task.IsCompleted&&DateTime.UtcNow<deadline)await Task.Delay(100);
            if(!controller.IsRecording){if(result.Task.IsCompleted)await result.Task;throw new TimeoutException("Native capture did not start");}
            for(int tick=0;tick<60&&!result.Task.IsCompleted;tick++){surface.Background=staticRed||tick<30?Brushes.Red:Brushes.Lime;Canvas.SetLeft(marker,20+tick*5);Canvas.SetTop(marker,100+tick*2);await Task.Delay(100);}
            controller.Stop();var path=await result.Task.WaitAsync(TimeSpan.FromSeconds(30));window.Close();
            return await DecodeExisting(path,folder,new { Hwnd=hwnd.ToInt64(),OwnerPid=Environment.ProcessId,StartedUtc=started,EndedUtc=DateTime.UtcNow,NegativeControl=staticRed?"static-red":"none" });
        }
        catch(Exception e){File.WriteAllText(Path.Combine(folder,"isolated-error.json"),JsonSerializer.Serialize(new{Status="SKIP_OR_FAILURE",Error=e.Message,NoDesktopFallback=true}));return 2;}
        finally{window.Close();if(controller.IsBusy)controller.Dispose();}
    }
    internal static async Task<int> DecodeExisting(string file,string folder,object? capture=null)
    {
        Directory.CreateDirectory(folder);
        try
        {
            var decoded=await Task.Run(()=>SampleDecoder.Decode(file,folder,1,4.5,true));
            using var source=File.OpenRead(file);var sourceSha256=Convert.ToHexString(System.Security.Cryptography.SHA256.HashData(source));
            bool pass=decoded.Pass(true)&&decoded.Width==640&&decoded.Height==480;
            File.WriteAllText(Path.Combine(folder,"isolated-evidence.json"),JsonSerializer.Serialize(new{Kind="real-owned-window-only",CaptureSource="WindowRecordingSource(HWND), no desktop fallback",Decoder="synchronous-MF-SourceReader",File=Path.GetFullPath(file),SourceSha256=sourceSha256,Capture=capture,Decoded=decoded,FailureReasons=FrameAnalysis.Failures(decoded,true),PatternAndSilentTrackVerified=pass,ScreenRegionPanVerified=false},new JsonSerializerOptions{WriteIndented=true}));return pass?0:1;
        }
        catch(Exception e){File.WriteAllText(Path.Combine(folder,"sample-error.json"),JsonSerializer.Serialize(new{Status="DECODE_FAILURE",Stage=(e as DecoderStageException)?.Stage??"decode-managed",Type=e.GetType().Name,NativeExceptionType=(e as DecoderStageException)?.NativeExceptionType,HResult=$"0x{e.HResult:X8}",Error=e.Message}));return 2;}
    }

}
