namespace ScreenMark.Studio;

public static class AtomicFiles
{
    public static void Write(string path, Action<System.IO.Stream> write)
    {
        var full = System.IO.Path.GetFullPath(path);
        var temporary = full + "." + Guid.NewGuid().ToString("N") + ".tmp";
        try
        {
            using (var stream = new System.IO.FileStream(temporary, System.IO.FileMode.CreateNew, System.IO.FileAccess.Write))
            {
                write(stream);
                stream.Flush(true);
            }
            System.IO.File.Move(temporary, full, true);
        }
        finally
        {
            if (System.IO.File.Exists(temporary)) System.IO.File.Delete(temporary);
        }
    }
}
