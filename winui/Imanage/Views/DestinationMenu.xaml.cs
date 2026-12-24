using Imanage.Model;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;

namespace Imanage.Views;

/// <summary>保存した出力先 1 つ</summary>
public sealed class FavoriteItem(string path, bool isActive, bool isDefault)
{
    private static Texts T => App.Texts;

    public string Path => path;
    public string Name => DestinationMenu.FolderName(path);
    public string Glyph => isActive ? "\uE73E" : "\uE735";
    public Visibility DefaultVisibility => isDefault ? Visibility.Visible : Visibility.Collapsed;
    public string PinGlyph => isDefault ? "\uE841" : "\uE718";
    public string PinTip => T[isDefault ? "DefaultOff" : "DestinationDefaultOn"];
    public string PinName => T.Format(isDefault ? "DefaultOffName" : "DefaultOnName", Name);
    public string RemoveName => T.Format("RemoveName", Name);
    public string AccessibleName => $"{Name}, {path}";
}

/// <summary>出力先を選ぶメニュー。「ドロップ元と同じ場所」、保存した 3 件まで、フォルダの選択</summary>
public sealed partial class DestinationMenu : UserControl
{
    private static Texts T => App.Texts;
    private SettingsStore? _settings;

    /// <summary>「フォルダを選択…」が押された</summary>
    public event Action? ChooseRequested;

    public DestinationMenu() => InitializeComponent();

    /// <summary>ドライブの直下（D:\）には名前が無いので、パスで見せる</summary>
    public static string FolderName(string path) => Path.GetFileName(path) is { Length: > 0 } name ? name : path;

    public void Attach(SettingsStore settings)
    {
        _settings = settings;
        settings.PropertyChanged += (_, _) => Render();
        Render();
    }

    private SettingsStore Settings => _settings!;

    private void Render()
    {
        var current = Settings.Destination;
        TriggerText.Text = current is null ? T["DestinationSameName"] : FolderName(current);
        TriggerIcon.Glyph = current is null ? "\uE8B7" : Settings.IsFavorite(current) ? "\uE735" : "\uE8F4";
        AutomationProperties.SetName(Trigger, T.Format("DestinationName", TriggerText.Text));
        SameIcon.Glyph = current is null ? "\uE73E" : "\uE8B7";
        Favorites.ItemsSource = Settings.Favorites.Select(f => new FavoriteItem(f,
            string.Equals(f, current, StringComparison.OrdinalIgnoreCase), Settings.IsDefaultDestination(f))).ToList();
        FavoriteSection.Visibility = Settings.Favorites.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
        SaveCurrent.IsEnabled = Settings.CanSaveDestination;
    }

    private static string Folder(object sender) => (string)((FrameworkElement)sender).Tag;

    private void Menu_Opening(object sender, object e) => Render();

    private void Same_Click(object sender, RoutedEventArgs e)
    {
        Settings.UseDroppedParent();
        Menu.Hide();
    }

    private void Favorite_Click(object sender, RoutedEventArgs e)
    {
        Settings.UseDestination(Folder(sender));
        Menu.Hide();
    }

    private void Choose_Click(object sender, RoutedEventArgs e)
    {
        Menu.Hide();
        ChooseRequested?.Invoke();
    }

    private void Pin_Click(object sender, RoutedEventArgs e) => Settings.ToggleDefaultDestination(Folder(sender));
    private void Remove_Click(object sender, RoutedEventArgs e) => Settings.RemoveFavorite(Folder(sender));
    private void Save_Click(object sender, RoutedEventArgs e) => Settings.SaveDestination();
}
