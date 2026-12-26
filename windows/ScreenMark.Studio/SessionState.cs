namespace ScreenMark.Studio;

public sealed class CaptureGate(Action<bool> changed)
{
    int depth;
    public bool Suspended => depth > 0;
    public IDisposable Enter()
    {
        if (depth++ == 0) changed(true);
        return new Lease(() =>
        {
            if (--depth == 0) changed(false);
        });
    }
    sealed class Lease(Action release) : IDisposable
    {
        Action? action = release;
        public void Dispose() => Interlocked.Exchange(ref action, null)?.Invoke();
    }
}
public static class ShortcutPolicy
{
    // Only a fixed whitelist is queried; no printable keys, text, process or password data.
    public static readonly int[] Allowed = [0x70, 0x71, 0x72, 0x73, 0x74, 0x75, 0x76, 0x77, 0x78, 0x79, 0x7A, 0x7B, 0x1B, 0x2E, 0x25, 0x26, 0x27, 0x28];
    public static string? Label(int key, bool control, bool alt, bool shift)
    {
        if (!Allowed.Contains(key)) return null;
        string name = key >= 0x70 ? "F" + (key - 0x6F) : key switch
        {
            0x1B => "Esc",
            0x2E => "Delete",
            0x25 => "←",
            0x26 => "↑",
            0x27 => "→",
            _ => "↓"
        };
        return (control ? "Ctrl+" : "") + (alt ? "Alt+" : "") + (shift ? "Shift+" : "") + name;
    }
}
