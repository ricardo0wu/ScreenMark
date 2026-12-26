namespace ScreenMark.Studio;
/// <summary>Serializes synchronous output attempts while retaining retryable editor state.</summary>
public sealed class OutputAttempt
{
    public bool Busy { get; private set; }
    public bool Done { get; private set; }
    public bool Run(string action, Func<bool> execute)
    {
        if (Busy || Done) return false;
        Busy = true;
        try
        {
            bool accepted = execute();
            if (action == "cancel" || accepted) Done = true;
            return Done;
        }
        finally
        {
            if (action == "cancel") Done = true;
            Busy = false;
        }
    }
}
