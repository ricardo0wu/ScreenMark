namespace ScreenMark.Studio;

public static class StrokeStyles
{
    public static readonly string[] Gradients = ["#FFFF3B6B|#FFFF9E2C", "#FF00C6FF|#FF0072FF", "#FF8E2DE2|#FFFF4E8C", "#FF11998E|#FF38EF7D", "#FFF7971E|#FFFFD200", "#FFFC5C7D|#FF6A82FB", "#FF00F2FE|#FF4FACFE", "#FFF953C6|#FFB91D73"];
    public static string Next(string previous) => Gradients[(Array.IndexOf(Gradients, previous) + 1) % Gradients.Length];
}
public sealed class HeldPassthrough
{
    long? releasedAt;
    public bool Active { get; private set; }
    public bool Update(bool focused, bool textInput, bool held)
    {
        releasedAt = null;
        return Active = focused && !textInput && held;
    }
    internal bool KeepPassingClick(bool locked, bool mouseDown, bool captured, long now)
    {
        if (!Active || locked) return Active = false;
        if (mouseDown) return Active = releasedAt == null;
        // A button can still be validating the hit in WM_*BUTTONUP after physical release.
        // Wait only while capture persists, with a deadline even if the receiver hangs.
        releasedAt ??= now;
        return Active = captured && now - releasedAt.Value < 150;
    }
}
