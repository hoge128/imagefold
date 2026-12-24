using Imanage.Core;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;

namespace Imanage.Views;

/// <summary>階層の項目 1 つ。作った後は変えない</summary>
public sealed class ChipItem(HierarchyField source, int position, bool help)
{
    private static Model.Texts T => App.Texts;

    public string Key => source.Key;
    public string Name { get; } = T["Field_" + source.Key];
    public string Position { get; } = position.ToString();
    public string HelpText { get; } = T["FieldHelp_" + source.Key];
    public string RemoveName => T.Format("RemoveName", Name);
    public string AddName => T.Format("AddName", Name);
    /// <summary>説明カード。「ヘルプ」が切なら出さない</summary>
    public object? Help => help ? Card() : null;

    // Windows 10 と 11 の両方のアイコンフォントにある字だけを使う
    public string Glyph { get; } = source.Key switch
    {
        "maker" => "\uE731",
        "model" => "\uE722",
        "date" or "date_a" or "date_b" => "\uE787",
        "date_year" or "date_ym" or "date_ym_a" or "date_ym_b" => "\uE8C0",
        "date_month" or "date_day" or "date_md" or "date_md_a" or "date_md_b" => "\uE8BF",
        "creator" => "\uE77B",
        "lens" => "\uE8B8",
        "focal_length" => "\uE71E",
        "focal_length_35mm" => "\uE9A6",
        "shutter_speed" => "\uE916",
        "f_number" => "\uE793",
        "iso" => "\uE706",
        "rating" => "\uE734",
        "rating_a" => "\uE735",
        _ => "\uE8F1",
    };

    /// <summary>読み上げと、文字を打って探すときの名前</summary>
    public override string ToString() => Name;

    private StackPanel Card()
    {
        var (label, origin) = source.ExifKey is { } exif ? ("EXIF", exif)
            : source.Key == HierarchyField.Pairing ? (T["FieldSource"], T["FieldSourceType"]) : ("XMP", "Rating");
        var card = new StackPanel { Spacing = 6, Padding = new(6), MaxWidth = 260 };
        card.Children.Add(new TextBlock { Text = Name, Style = (Style)Application.Current.Resources["BodyStrongTextBlockStyle"] });
        card.Children.Add(new TextBlock { Text = HelpText, TextWrapping = TextWrapping.Wrap });
        card.Children.Add(Row(label, origin));
        card.Children.Add(Row(T[source.IsValueSet ? "FieldValues" : "FieldExample"], source.Example));
        return card;
    }

    private static Grid Row(string label, string value)
    {
        var row = new Grid { ColumnSpacing = 8 };
        row.ColumnDefinitions.Add(new() { Width = new(80) });
        row.ColumnDefinitions.Add(new());
        var text = new TextBlock { Text = value, FontFamily = (FontFamily)Application.Current.Resources["MonoFont"], FontSize = 12, TextWrapping = TextWrapping.Wrap };
        Grid.SetColumn(text, 1);
        row.Children.Add(new TextBlock { Text = label, FontSize = 12 });
        row.Children.Add(text);
        return row;
    }
}

/// <summary>プリセットの一覧の 1 行</summary>
public sealed class PresetItem(Model.HierarchyPreset preset, bool isDefault, string fields)
{
    private static Model.Texts T => App.Texts;

    public Model.HierarchyPreset Preset => preset;
    public string Name => preset.Name;
    public string Fields { get; } = fields.Length > 0 ? fields : T["PresetNoFields"];
    public bool IsDefault => isDefault;
    public Visibility DefaultVisibility => isDefault ? Visibility.Visible : Visibility.Collapsed;
    /// <summary>組み込みの「既定」は、名前を変えることも消すこともできない</summary>
    public Visibility EditVisibility => preset.Id == Model.SettingsStore.BuiltinPresetId ? Visibility.Collapsed : Visibility.Visible;
    public string PinGlyph => isDefault ? "\uE841" : "\uE718";
    public string PinTip => T[isDefault ? "DefaultOff" : "PresetDefaultOn"];
    public string PinName => T.Format(isDefault ? "DefaultOffName" : "DefaultOnName", Name);
    public string RenameName => T.Format("RenameName", Name);
    public string DeleteName => T.Format("DeleteName", Name);
    public string ApplyName => $"{Name}, {Fields}";
}
