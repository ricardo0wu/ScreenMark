namespace ScreenMark.Core;
public static class Barcodes
{
    public static string? Decode(byte[] grayPixels, int width, int height)
    {
        if (width <= 0 || height <= 0 || grayPixels.Length != checked(width * height)) throw new ArgumentException("Invalid grayscale image");
        var reader = new ZXing.BarcodeReaderGeneric { AutoRotate = true, Options = new ZXing.Common.DecodingOptions { TryHarder = true } };
        return reader.Decode(grayPixels, width, height, ZXing.RGBLuminanceSource.BitmapFormat.Gray8)?.Text;
    }
}
