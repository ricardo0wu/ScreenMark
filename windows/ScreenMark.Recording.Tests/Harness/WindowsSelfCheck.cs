using System.IO;
using System.Text.Json;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using ScreenMark.Recording;
internal static class WindowsSelfCheck
{
    internal static async Task<string> Run(RecordingController controller)
    {
        var grid=new Grid();grid.ColumnDefinitions.Add(new());grid.ColumnDefinitions.Add(new());
        var red=new Border{Background=Brushes.Red};var green=new Border{Background=Brushes.Lime};Grid.SetColumn(green,1);grid.Children.Add(red);grid.Children.Add(green);
        var pattern=new Window{Title="Consented ScreenMark test pattern",Content=grid,WindowState=WindowState.Maximized};pattern.Show();
        await Task.Delay(500);
        System.Drawing.Rectangle Region(FrameworkElement element){var p=element.PointToScreen(new Point(element.ActualWidth/2,element.ActualHeight/2));return new((int)p.X-60,(int)p.Y-60,120,120);}
        var initial=Region(red);var moved=Region(green);
        var folder=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.MyVideos),"ScreenMark","SelfCheck-"+DateTime.Now.ToString("yyyyMMdd-HHmmss"));Directory.CreateDirectory(folder);
        var completion=new TaskCompletionSource<string>();
        try
        {
            controller.Start(initial,folder,p=>completion.TrySetResult(p),e=>completion.TrySetException(new InvalidOperationException(e)),()=>completion.TrySetCanceled());
            while(!controller.IsRecording&&!completion.Task.IsCompleted)await Task.Delay(100);
            if(completion.Task.IsCompleted)return await completion.Task;
            await Task.Delay(2500);controller.MoveForSelfCheck(moved);await Task.Delay(2500);controller.Stop();
            var file=await completion.Task.WaitAsync(TimeSpan.FromSeconds(30));
            pattern.Close();
            var decoded=await Task.Run(()=>SampleDecoder.Decode(file,folder,0.7,3.5,false));
            var passed=decoded.Pass(false);
            File.WriteAllText(Path.Combine(folder,"evidence.json"),JsonSerializer.Serialize(new{Kind="real-Windows-capture-and-synchronous-MF-decode",File=file,Initial=initial,Moved=moved,Decoded=decoded,FailureReasons=FrameAnalysis.Failures(decoded,false),PanVerified=passed,AudioSyncVerified=false},new JsonSerializerOptions{WriteIndented=true}));
            if(!passed)throw new InvalidOperationException("Decoded pan verification failed; inspect evidence.json and PNG frames in "+folder);
            return folder;
        }
        finally{pattern.Close();if(controller.IsBusy)controller.Stop();}
    }
}
