using System.Runtime.InteropServices;
using Imanage.Model;
using Imanage.Views;
using Microsoft.UI;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Windows.Graphics;

namespace Imanage;

public sealed partial class MainWindow : Window
{
    private readonly OrganizeStore _store;
    private readonly nint _handle;
    private bool _closeWhenIdle;

    public MainWindow(OrganizeStore store, SettingsStore settings)
    {
        _store = store;
        InitializeComponent();
        ExtendsContentIntoTitleBar = true;
        SetTitleBar(AppTitleBar);
        // 起動中に OS のテーマが変わっても、閉じるボタンなどの色を合わせる
        AppWindow.TitleBar.PreferredTheme = TitleBarTheme.UseDefaultAppMode;
        AppWindow.SetIcon("Assets/AppIcon.ico");

        _handle = Win32Interop.GetWindowFromWindowId(AppWindow.Id);
        var scale = GetDpiForWindow(_handle) / 96.0;
        var area = DisplayArea.GetFromWindowId(AppWindow.Id, DisplayAreaFallback.Primary).WorkArea;
        AppWindow.Resize(new SizeInt32(Math.Min((int)(1120 * scale), area.Width), Math.Min((int)(840 * scale), area.Height)));
        if (AppWindow.Presenter is OverlappedPresenter presenter)
        {
            presenter.PreferredMinimumWidth = (int)(760 * scale);
            presenter.PreferredMinimumHeight = (int)(640 * scale);
        }

        var page = new MainPage(store, settings, AppWindow.Id);
        Grid.SetRow(page, 1);
        Root.Children.Add(page);

        AppWindow.Closing += OnClosing;
        store.PropertyChanged += (_, _) =>
        {
            if (_closeWhenIdle && !_store.IsExecuting) Close();
        };
    }

    /// <summary>処理中に閉じたら、いまの 1 件を終えてから閉じる（書きかけのファイルを残さないため）</summary>
    private void OnClosing(AppWindow sender, AppWindowClosingEventArgs args)
    {
        if (!_store.IsExecuting) return;
        args.Cancel = true;
        _closeWhenIdle = true;
        _store.Stop();
    }

    public void BringToFront()
    {
        if (AppWindow.Presenter is OverlappedPresenter { State: OverlappedPresenterState.Minimized } presenter) presenter.Restore();
        Activate();
        SetForegroundWindow(_handle);
    }

    [LibraryImport("user32.dll")]
    private static partial uint GetDpiForWindow(nint window);

    [LibraryImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool SetForegroundWindow(nint window);
}
