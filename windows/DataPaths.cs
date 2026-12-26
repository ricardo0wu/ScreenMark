#nullable enable
using System;
using System.IO;

namespace ScreenMark;

// Compiled into each Windows component so standalone Studio and Recording hosts share the same policy.
internal static class DataPaths
{
    public static readonly string? IsolatedRoot = Environment.GetEnvironmentVariable("SCREENMARK_DATA_ROOT") is { } root
        ? Path.TrimEndingDirectorySeparator(Path.GetFullPath(root)) : null;
    static string Profile => IsolatedRoot ?? Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "ScreenMark");
    public static string Media => IsolatedRoot ?? Path.Combine(Profile, "Media");
    public static string StudioSettings => Path.Combine(Profile, "studio.json");
    public static string RecordingSettings => Path.Combine(Profile, "Recording");

    public static string OutputDirectory(string? configured)
    {
        if (string.IsNullOrWhiteSpace(configured)) return Media;
        if (!Path.IsPathFullyQualified(configured)) throw new ArgumentException("Use an absolute output folder.");
        var directory = Path.GetFullPath(configured);
        if (IsolatedRoot == null) return directory;
        var relative = Path.GetRelativePath(IsolatedRoot, directory);
        if (Path.IsPathRooted(relative) || relative == ".." || relative.StartsWith(".." + Path.DirectorySeparatorChar, StringComparison.Ordinal))
            throw new ArgumentException("Choose an output folder within SCREENMARK_DATA_ROOT.");
        for (var child = new DirectoryInfo(directory); child != null && Path.GetRelativePath(IsolatedRoot, child.FullName) != "."; child = child.Parent)
            if (child.Exists && child.Attributes.HasFlag(FileAttributes.ReparsePoint))
                throw new ArgumentException("An isolated output folder cannot be a link.");
        return directory;
    }
}
