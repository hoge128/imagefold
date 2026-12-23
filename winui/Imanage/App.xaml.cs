using Imanage.Core;
using Imanage.Model;
using Microsoft.UI.Xaml;
using Microsoft.Windows.ApplicationModel.Resources;
using Windows.Storage;

namespace Imanage;

public partial class App : Application
{
    private static MainWindow? s_window;

    public static Texts Texts { get; } = new(new ResourceLoader().GetString);

    public App() => InitializeComponent();

    protected override void OnLaunched(LaunchActivatedEventArgs args)
    {
        var folder = ApplicationData.Current.LocalFolder.Path;
        var log = new LogFile(Path.Combine(folder, "imanage.log"));
        SafeFile.Warn = log.Write;
        UnhandledException += (_, e) => log.Write($"予期しないエラー: {e.Exception}");

        var store = new OrganizeStore(Texts, new JournalFile(Path.Combine(folder, "operations.jsonl")))
        {
            Mode = Settings.Mode,
        };
        s_window = new MainWindow(store);
        s_window.Activate();
    }

    /// <summary>2 つ目を起動したときに、動いているウィンドウを前に出す（別のスレッドから呼ばれる）</summary>
    public static void BringToFront() => s_window?.DispatcherQueue.TryEnqueue(() => s_window.BringToFront());
}

/// <summary>アプリの設定。保存先はパッケージのデータ領域</summary>
internal static class Settings
{
    private static IDictionary<string, object> Values => ApplicationData.Current.LocalSettings.Values;

    public static TransferMode Mode
    {
        get => Values.TryGetValue("transferMode", out var v) && v is "copy" ? TransferMode.Copy : TransferMode.Move;
        set => Values["transferMode"] = value == TransferMode.Copy ? "copy" : "move";
    }
}

/// <summary>警告の記録。写真のパスを含むので、この PC の外へは送らない</summary>
internal sealed class LogFile(string path)
{
    private const long MaxBytes = 1_000_000;
    private readonly Lock _lock = new();

    public void Write(string message)
    {
        lock (_lock)
        {
            try
            {
                // 際限なく増えないよう、大きくなったら書き直す
                var mode = new FileInfo(path) is { Exists: true, Length: > MaxBytes } ? FileMode.Create : FileMode.Append;
                using var writer = new StreamWriter(new FileStream(path, mode));
                writer.WriteLine($"{DateTime.Now:yyyy-MM-dd HH:mm:ss} {message}");
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException)
            {
                // 記録できなくても、写真の処理は続ける
            }
        }
    }
}
