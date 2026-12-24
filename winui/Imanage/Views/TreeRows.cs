using System.Collections.ObjectModel;
using System.Collections.Specialized;
using Imanage.Core;
using Imanage.Model;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;

namespace Imanage.Views;

/// <summary>一覧の 1 行（入力や出力先の見出し・フォルダ・ファイル）。作った後は変えない。
/// init でないのは、XAML の生成コードが代入を書き出すため</summary>
public sealed class RowItem
{
    public const double IndentStep = 16;
    public const double RowHeight = 24;

    public string Name { get; set; } = "";
    public string Detail { get; set; } = "";
    public string Glyph { get; set; } = "";
    public string Badge { get; set; } = "";
    public string AccessibleName { get; set; } = "";
    public int Depth { get; set; }
    public bool IsExpanded { get; set; }
    public FolderNode? Folder { get; set; }
    /// <summary>見出しの行だけに入る</summary>
    public TreeSection? Section { get; set; }
    public bool CanRemove { get; set; }
    /// <summary>入力ごとの囲み枠のうち、この行が受け持つ辺。枠の無いまとまりでは 0</summary>
    public Thickness Edge { get; set; }
    public CornerRadius Corner { get; set; }

    /// <summary>ひとまとまりの行を枠で囲む。行は画面に出る分しか作られないので、1 行ずつ辺を持たせる</summary>
    public static void Frame(IReadOnlyList<RowItem> rows)
    {
        for (var i = 0; i < rows.Count; i++)
        {
            var (first, last) = (i == 0, i == rows.Count - 1);
            rows[i].Edge = new(1, first ? 1 : 0, 1, last ? 1 : 0);
            rows[i].Corner = new(first ? 6 : 0, first ? 6 : 0, last ? 6 : 0, last ? 6 : 0);
        }
    }

    public string Chevron => Folder is not { DirectCount: > 0 } ? "" : IsExpanded ? "\uE70D" : "\uE76C";
    public Visibility RemoveVisibility => CanRemove ? Visibility.Visible : Visibility.Collapsed;
    public Visibility BadgeVisibility => Badge.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
    public string RemoveName => App.Texts.Format("RemoveName", Name);
    public double IndentWidth => Depth * IndentStep;

    /// <summary>親フォルダの開閉の印に揃えた、縦の線</summary>
    public static Geometry Rails(int depth)
    {
        var lines = new GeometryGroup();
        for (var i = 0; i < depth; i++)
        {
            var x = i * IndentStep + 6.5;
            lines.Children.Add(new LineGeometry { StartPoint = new(x, 0), EndPoint = new(x, RowHeight) });
        }
        return lines;
    }

    /// <summary>読み上げでは、行の名前として使われる</summary>
    public override string ToString() => AccessibleName;
}

/// <summary>一覧の中のひとまとまり。移動元では入力ごと、移動先では出力先ごと</summary>
public sealed record TreeSection(string Path, FolderTree Tree, bool HasHeader, InputUnit? Unit = null);

/// <summary>まとめて入れ替えられる行のリスト（1 行ずつ知らせると、2 万行で固まる）</summary>
public sealed partial class RowList : ObservableCollection<RowItem>
{
    public void ReplaceAll(IEnumerable<RowItem> rows)
    {
        Items.Clear();
        foreach (var row in rows) Items.Add(row);
        OnCollectionChanged(new(NotifyCollectionChangedAction.Reset));
    }
}

public sealed partial class RowTemplateSelector : DataTemplateSelector
{
    public DataTemplate? Header { get; set; }
    public DataTemplate? Folder { get; set; }
    public DataTemplate? File { get; set; }

    protected override DataTemplate? SelectTemplateCore(object item) => item switch
    {
        RowItem { Section: not null } => Header,
        RowItem { Folder: not null } => Folder,
        _ => File,
    };

    protected override DataTemplate? SelectTemplateCore(object item, DependencyObject container) => SelectTemplateCore(item);
}
