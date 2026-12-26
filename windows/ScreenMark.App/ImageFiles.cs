using System.IO;
using System.Windows.Media.Imaging;
namespace ScreenMark.App;
static class ImageFiles
{
    public static BitmapImage Load(string path,int previewWidth=0)
    {
        using var stream=File.OpenRead(path);
        var image=new BitmapImage();image.BeginInit();image.CacheOption=BitmapCacheOption.OnLoad;image.StreamSource=stream;
        if(previewWidth>0)image.DecodePixelWidth=previewWidth;
        image.EndInit();image.Freeze();return image;
    }
}
