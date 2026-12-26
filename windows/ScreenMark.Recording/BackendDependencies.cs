using System.IO;
using System.Runtime.InteropServices;
namespace ScreenMark.Recording;
internal static class BackendDependencies
{
    internal static void Validate()
    {
        foreach(var name in new[]{"concrt140.dll","vcruntime140.dll","vcruntime140_1.dll","msvcp140.dll","mfplat.dll"})
        {
            var local=Path.Combine(AppContext.BaseDirectory,"RecordingWorker",name);
            if(!NativeLibrary.TryLoad(File.Exists(local)?local:name,out var handle))throw new InvalidOperationException($"Recording dependency unavailable: {name}. Install the official Microsoft Visual C++ x64 runtime / Windows Media Feature Pack. Other ScreenMark features remain available.");
            NativeLibrary.Free(handle);
        }
    }
}
