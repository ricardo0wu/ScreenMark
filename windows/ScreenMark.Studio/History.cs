namespace ScreenMark.Studio;
/// <summary>Snapshot history independent of UI and platform.</summary>
public sealed class History<T>(T initial)
{
    readonly Stack<T> undo = new();
    readonly Stack<T> redo = new();
    public T Current
    {
        get;
        private set;
    }
 = initial;
    public void Set(T value)
    {
        undo.Push(Current);
        Current = value;
        redo.Clear();
    }
    public bool Undo()
    {
        if (!undo.TryPop(out var value)) return false;
        redo.Push(Current);
        Current = value;
        return true;
    }
    public bool Redo()
    {
        if (!redo.TryPop(out var value)) return false;
        undo.Push(Current);
        Current = value;
        return true;
    }
}
