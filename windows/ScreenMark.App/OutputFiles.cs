using System;
using System.IO;
using System.Windows.Media.Imaging;
using ScreenMark.Core;
namespace ScreenMark.App;
static class OutputFiles
{
    public static bool SaveSelected(BitmapSource image,Func<string?> choose)
    {
        var path=choose();if(path==null)return false;Save(image,path);return true;
    }
    public static void Save(BitmapSource image,string path)
    {
        if (DataPaths.IsolatedRoot != null) DataPaths.OutputDirectory(Path.GetDirectoryName(Path.GetFullPath(path)));
        var temporary=path+"."+Guid.NewGuid()+".tmp";
        try{var encoder=new PngBitmapEncoder();encoder.Frames.Add(BitmapFrame.Create(image));using(var file=File.Create(temporary))encoder.Save(file);File.Move(temporary,path,true);}
        finally{if(File.Exists(temporary))File.Delete(temporary);}
    }
    public static string Hang(BitmapSource image,Store store)
    {
        var path=Path.Combine(store.RootPath,Guid.NewGuid()+".png");Save(image,path);
        try{store.Add(path);return path;}catch{File.Delete(path);throw;}
    }
}
