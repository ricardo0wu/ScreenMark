#nullable enable
using System;
using System.IO;
using Microsoft.Win32;

namespace ScreenMark.App;

internal static class LoginStartup
{
    const string Run = @"Software\Microsoft\Windows\CurrentVersion\Run";
    const string Name = "ScreenMark";
    static string Command => "\"" + (Environment.ProcessPath ?? throw new InvalidOperationException("Cannot locate ScreenMark.exe.")) + "\"";
    static string? LocalFile => DataPaths.IsolatedRoot is { } root ? Path.Combine(root, "login-startup.json") : null;

    internal static bool Enabled()
    {
        string? value;
        if (LocalFile is { } file)
            value = File.Exists(file) ? System.Text.Json.JsonSerializer.Deserialize<string>(File.ReadAllText(file)) : null;
        else if (OperatingSystem.IsWindows())
        {
            using var key = Registry.CurrentUser.OpenSubKey(Run);
            value = key?.GetValue(Name) as string;
        }
        else throw new PlatformNotSupportedException();
        return string.Equals(value, Command, StringComparison.OrdinalIgnoreCase);
    }

    internal static void Set(bool enabled)
    {
        if (LocalFile is { } file)
        {
            if (enabled) Core.AtomicJson.Write(file, Command);
            else File.Delete(file);
            return;
        }
        if (!OperatingSystem.IsWindows()) throw new PlatformNotSupportedException();
        using var key = Registry.CurrentUser.CreateSubKey(Run);
        if (enabled) key.SetValue(Name, Command);
        else key.DeleteValue(Name, false);
    }
}
