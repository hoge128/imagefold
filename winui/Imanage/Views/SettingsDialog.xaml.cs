using Imanage.Model;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Windows.Storage;
using Windows.System;

namespace Imanage.Views;

/// <summary>設定とバージョン情報。出力先・移動とコピー・階層は、メイン画面で決める</summary>
public sealed partial class SettingsDialog : ContentDialog
{
    /// <summary>起動したときの言語。これと違う間は、再起動を促す</summary>
    private static AppLanguage? s_running;
    private readonly SettingsStore _settings;

    public SettingsDialog(SettingsStore settings)
    {
        s_running ??= settings.Language;
        _settings = settings;
        InitializeComponent();
        LanguageChoice.SelectedIndex = (int)settings.Language;
        XmpPair.SelectedIndex = settings.XmpPairIsJpg ? 1 : 0;
        // パッケージの番号は Store の決まりで先頭を変えてあるので、アプリの番号を出す
        var v = typeof(App).Assembly.GetName().Version!;
        Version.Text = App.Texts.Format("Version", $"{v.Major}.{v.Minor}.{v.Build}");
    }

    private void Language_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (LanguageChoice.SelectedIndex < 0) return;
        _settings.Language = (AppLanguage)LanguageChoice.SelectedIndex;
        RestartBar.IsOpen = _settings.Language != s_running;
    }

    private void XmpPair_SelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (XmpPair.SelectedIndex >= 0) _settings.XmpPairIsJpg = XmpPair.SelectedIndex == 1;
    }

    /// <summary>同梱しているソフトウェアの著作権表示を、テキストを開くアプリで見せる</summary>
    private async void Licenses_Click(object sender, RoutedEventArgs e) =>
        await Launcher.LaunchFileAsync(await StorageFile.GetFileFromApplicationUriAsync(new("ms-appx:///ThirdPartyNotices.txt")));

    private void Restart_Click(object sender, RoutedEventArgs e)
    {
        // 成功すれば戻ってこない
        Program.Restart();
        RestartBar.Severity = InfoBarSeverity.Warning;
        RestartBar.Message = App.Texts["RestartFailed"];
    }
}
