using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;
using Microsoft.Windows.AppLifecycle;

namespace Imanage;

public static class Program
{
    /// <summary>
    /// 同時に 1 つだけ動かす。2 つのアプリが同じ履歴へ書くと、取り消しが別の操作に当たるおそれがある。
    /// 2 つ目は、動いている方を前に出して終わる。
    /// </summary>
    [STAThread]
    private static void Main()
    {
        WinRT.ComWrappersSupport.InitializeComWrappers();
        var instance = AppInstance.FindOrRegisterForKey("main");
        if (!instance.IsCurrent)
        {
            var activation = AppInstance.GetCurrent().GetActivatedEventArgs();
            // STA のまま待つと止まることがあるので、別のスレッドで待つ
            Task.Run(() => instance.RedirectActivationToAsync(activation).AsTask()).Wait();
            return;
        }
        instance.Activated += (_, _) => App.BringToFront();
        Application.Start(_ =>
        {
            SynchronizationContext.SetSynchronizationContext(
                new DispatcherQueueSynchronizationContext(DispatcherQueue.GetForCurrentThread()));
            new App();
        });
    }
}
