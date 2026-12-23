using System.ComponentModel;

namespace Imanage.Model;

public abstract class ObservableObject : INotifyPropertyChanged
{
    public event PropertyChangedEventHandler? PropertyChanged;

    /// <summary>名前を渡さなければ、すべてのプロパティが変わったことを伝える（x:Bind は全部を読み直す）</summary>
    protected void Notify(params string[] names)
    {
        if (names.Length == 0) PropertyChanged?.Invoke(this, new(null));
        foreach (var name in names) PropertyChanged?.Invoke(this, new(name));
    }
}
