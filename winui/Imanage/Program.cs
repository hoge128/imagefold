using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using Microsoft.Windows.AppLifecycle;
using Microsoft.Windows.Globalization;
using Imanage.Model;

namespace Imanage;

public static class Program
{
    private const string InstanceKey = "main";

    /// <summary>
    /// 同時に 1 つだけ動かす。2 つのアプリが同じ履歴へ書くと、取り消しが別の操作に当たるおそれがある。
    /// 2 つ目は、動いている方を前に出して終わる。
    /// </summary>
    [STAThread]
    private static void Main()
    {
        WinRT.ComWrappersSupport.InitializeComWrappers();
        var instance = AppInstance.FindOrRegisterForKey(InstanceKey);
        if (!instance.IsCurrent)
        {
            var activation = AppInstance.GetCurrent().GetActivatedEventArgs();
            // STA のまま待つと止まることがあるので、別のスレッドで待つ
            Task.Run(() => instance.RedirectActivationToAsync(activation).AsTask()).Wait();
            return;
        }
        instance.Activated += (_, _) => App.BringToFront();
        ApplyLanguage(SettingsStore.Load(App.SettingsPath).Language);
        Application.Start(_ =>
        {
            SynchronizationContext.SetSynchronizationContext(
                new DispatcherQueueSynchronizationContext(DispatcherQueue.GetForCurrentThread()));
            new App();
        });
    }

    /// <summary>最初の文言を読む前に呼ぶ。選んだ言語は Windows が覚えるので、「システムに従う」では消す</summary>
    private static void ApplyLanguage(AppLanguage language)
    {
        // Windows App SDK の方は空を受け付けない（引数エラーになる）
        if (language == AppLanguage.System) Windows.Globalization.ApplicationLanguages.PrimaryLanguageOverride = "";
        else ApplicationLanguages.PrimaryLanguageOverride = language == AppLanguage.Ja ? "ja-JP" : "en-US";
    }

    /// <summary>自分を起動し直す。できたときは戻らない</summary>
    public static void Restart()
    {
        // 新しい方が「2 つ目」と見なされて終わらないように、先に手放す
        AppInstance.GetCurrent().UnregisterKey();
        AppInstance.Restart("");
        AppInstance.FindOrRegisterForKey(InstanceKey);
    }
}
