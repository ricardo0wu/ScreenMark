using System.Windows;
using System.Windows.Controls;
using ScreenMark.Recording;
internal static class Harness
{
    [STAThread] static int Main(string[] args)
    {
        var app=new Application();
        if(args.Length==2 && args[0]=="--frame-close-self-test")
        {
            app.ShutdownMode=ShutdownMode.OnExplicitShutdown;
            app.Startup+=(_,_)=>{
                int code=0;string? error=null;
                try
                {
                    foreach(var region in new[]{new System.Drawing.Rectangle(80,180,640,480),RecordingFrame.Desktop})
                    {
                        var frame=new RecordingFrame(region,_=>{});
                        var controls=new Window{Width=240,Height=64};
                        frame.Show();controls.Show();frame.AttachControls(controls);
                        frame.Close();controls.Close();
                        if(app.Windows.Count!=0)throw new InvalidOperationException("Recording windows survived close");
                    }
                }
                catch(Exception e){code=2;error=e.ToString();}
                app.Shutdown(WriteResult(System.IO.Path.GetFullPath(args[1]),code,args[0],error));
            };
            return app.Run();
        }
        using var controller=new RecordingController(false);
        if(args.Length==2&&(args[0]=="--isolated-self-check"||args[0]=="--isolated-self-check-static-red"))
        {
            var folder=System.IO.Path.GetFullPath(args[1]);
            app.Startup+=async(_,_)=>
            {
                int code=2;string? error=null;
                try{code=await IsolatedSelfCheck.Run(controller,folder,args[0]=="--isolated-self-check-static-red");}
                catch(Exception e){error=e.GetType().Name+": "+e.Message;}
                code=WriteResult(folder,code,args[0],error);app.Shutdown(code);
            };
            app.ShutdownMode=ShutdownMode.OnExplicitShutdown;return app.Run();
        }
        if(args.Length==3&&(args[0]=="--decode-isolated"||args[0]=="--decode-owned-test"))
        {
            app.Startup+=async(_,_)=>
            {
                int code=2;string? resultFolder=null,error=null;
                try
                {
                    var input=System.IO.Path.GetFullPath(args[1]);var output=System.IO.Path.GetFullPath(args[2]);
                    var sourceFolder=System.IO.Path.GetDirectoryName(input)!;
                    if(output.Equals(sourceFolder,StringComparison.OrdinalIgnoreCase)||output.StartsWith(sourceFolder+System.IO.Path.DirectorySeparatorChar,StringComparison.OrdinalIgnoreCase))throw new ArgumentException("Output must be outside original evidence folder");
                    if(!System.Text.RegularExpressions.Regex.IsMatch(System.IO.Path.GetFileName(input),"^isolated-[0-9a-f]{32}\\.mp4$"))throw new ArgumentException("Only an explicitly specified owned isolated test clip is accepted");
                    if(System.IO.Directory.Exists(output)&&System.IO.Directory.EnumerateFileSystemEntries(output).Any())throw new ArgumentException("Output folder must be empty");
                    resultFolder=output;
                    if(args[0]=="--decode-isolated")
                    {
                        using var proof=System.Text.Json.JsonDocument.Parse(System.IO.File.ReadAllText(System.IO.Path.Combine(sourceFolder,"isolated-evidence.json")));
                        if(proof.RootElement.GetProperty("Kind").GetString()!="real-owned-window-only"||proof.RootElement.GetProperty("CaptureSource").GetString()!="WindowRecordingSource(HWND), no desktop fallback")throw new ArgumentException("Missing owned-window provenance; use --decode-owned-test only for an explicitly known own test recording");
                    }
                    code=await IsolatedSelfCheck.DecodeExisting(input,output);
                }
                catch(Exception e){error=e.GetType().Name+": "+e.Message;Console.Error.WriteLine(error);}
                if(resultFolder!=null)code=WriteResult(resultFolder,code,args[0],error);
                app.Shutdown(code);
            };
            app.ShutdownMode=ShutdownMode.OnExplicitShutdown;return app.Run();
        }
        if(args.Length==3&&args[0]=="--exit-code-self-test")
        {
            var code=int.TryParse(args[1],out var value)&&value is >=0 and <=2?value:2;
            app.Startup+=(_,_)=>{code=WriteResult(System.IO.Path.GetFullPath(args[2]),code,args[0],null);app.Shutdown(code);};
            app.ShutdownMode=ShutdownMode.OnExplicitShutdown;return app.Run();
        }
        if(args.Length>0){Console.Error.WriteLine("Invalid self-check command or argument count");return 2;}
        var panel=new StackPanel { Margin=new Thickness(24) };
        var coordinates=new TextBox { Text="-800,100,640,480",Margin=new Thickness(0,10,0,10) };panel.Children.Add(coordinates);
        var button=new Button { Content="Record physical pixel region" };panel.Children.Add(button);
        var status=new TextBlock { Text="Explicit click starts options. Close to cancel.",TextWrapping=TextWrapping.Wrap,Margin=new Thickness(0,12,0,0) };panel.Children.Add(status);
        button.Click+=(_,_)=>{try { var v=coordinates.Text.Split(',').Select(int.Parse).ToArray();controller.Start(new(v[0],v[1],v[2],v[3]),System.IO.Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.MyVideos),"ScreenMark"),p=>status.Text="Saved: "+p,e=>status.Text="Failed: "+e,()=>status.Text="Cancelled"); }catch(Exception e){status.Text=e.Message;} };
        var selfCheck=new Button{Content="Explicit real recording + decode self-check",Margin=new Thickness(0,12,0,0)};panel.Children.Add(selfCheck);selfCheck.Click+=async(_,_)=>{selfCheck.IsEnabled=false;try{status.Text="Evidence: "+await WindowsSelfCheck.Run(controller);}catch(Exception e){status.Text=e.Message;}finally{selfCheck.IsEnabled=true;}};
        var window=new Window { Title="ScreenMark real recording acceptance",Width=500,Height=340,Content=panel };window.Closed+=(_,_)=>controller.Dispose();return app.Run(window);
    }
    static int WriteResult(string folder,int code,string mode,string? error)
    {
        try{System.IO.Directory.CreateDirectory(folder);System.IO.File.WriteAllText(System.IO.Path.Combine(folder,"harness-result.json"),System.Text.Json.JsonSerializer.Serialize(new{Mode=mode,ExitCode=code,Status=code==0?"PASS":code==1?"EVIDENCE_FAILED":"RUNTIME_ERROR",CompletedUtc=DateTime.UtcNow,Error=error,DetailFile=code==1?"isolated-evidence.json":code==2&&System.IO.File.Exists(System.IO.Path.Combine(folder,"sample-error.json"))?"sample-error.json":null},new System.Text.Json.JsonSerializerOptions{WriteIndented=true}));return code;}
        catch(Exception e){Console.Error.WriteLine("Result write failed: "+e.GetType().Name);return 2;}
    }

}
