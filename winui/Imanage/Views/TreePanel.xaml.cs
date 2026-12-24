using Imanage.Core;
using Imanage.Model;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Windows.System;

namespace Imanage.Views;

public enum ExpandPolicy
{
    All,
    /// <summary>ファイルを隠し、フォルダだけを見せる</summary>
    FoldersOnly,
    None,
}

/// <summary>フォルダのツリーを、見えている行だけ作って見せる一覧</summary>
public sealed partial class TreePanel : UserControl
{
    private readonly Dictionary<string, bool> _overrides = [];
    private IReadOnlyList<TreeSection> _sections = [];
    private bool _canRemove;
    private ScrollViewer? _scroll;

    public RowList Rows { get; } = [];
    public ExpandPolicy Policy { get; set; }
    public event Action<InputUnit>? RemoveRequested;

    public TreePanel() => InitializeComponent();

    public string ListName { set => AutomationProperties.SetName(List, value); }
    public string ListId { set => AutomationProperties.SetAutomationId(List, value); }

    /// <summary>一覧の最後に、行と一緒にスクロールして見せるもの</summary>
    public object? Footer { get => List.Footer; set => List.Footer = value; }

    public void Show(IReadOnlyList<TreeSection> sections, bool canRemove)
    {
        _sections = sections;
        _canRemove = canRemove;
        Refresh();
    }

    public void Apply(ExpandPolicy policy)
    {
        Policy = policy;
        _overrides.Clear();
        Refresh();
    }

    public void FocusList() => List.Focus(FocusState.Programmatic);

    public void ScrollTo(InputUnit unit)
    {
        if (Rows.FirstOrDefault(r => r.Section?.Unit == unit) is { } row) List.ScrollIntoView(row, ScrollIntoViewAlignment.Leading);
    }

    private bool IsExpanded(FolderNode node) => _overrides.TryGetValue(node.Id, out var value) ? value : Policy switch
    {
        ExpandPolicy.All => true,
        ExpandPolicy.FoldersOnly => node.Subfolders.Count > 0,
        _ => false,
    };

    /// <summary>個別に開いたフォルダは、「フォルダだけ表示」でもファイルを見せる</summary>
    private bool ShowsFiles(FolderNode node) => Policy != ExpandPolicy.FoldersOnly || _overrides.GetValueOrDefault(node.Id);

    private void Refresh() => Rows.ReplaceAll(_sections.SelectMany(section =>
    {
        var rows = section.Tree.VisibleRows(IsExpanded, ShowsFiles).Select(Row).ToList();
        if (section.Unit is not null) RowItem.Frame(rows);
        return section.HasHeader ? rows.Prepend(HeaderRow(section)) : rows;
    }));

    private RowItem HeaderRow(TreeSection section) => new()
    {
        Name = section.Path, AccessibleName = section.Path, Section = section, CanRemove = _canRemove && section.Unit is not null,
    };

    private static RowItem Row(TreeRow row)
    {
        var t = App.Texts;
        if (row.Folder is { } folder)
            return new()
            {
                Name = folder.Name, Depth = row.Depth, Folder = folder, IsExpanded = row.IsExpanded,
                Glyph = folder.Files.Count > 0 ? "\uE8D5" : "\uE8B7",
                Detail = t.Format("Count", folder.DirectCount),
                AccessibleName = t.Format(row.IsExpanded ? "FolderOpenName" : "FolderClosedName", folder.Name, folder.DirectCount),
            };
        var file = row.File!;
        var badge = file.SkipReason switch
        {
            SkipReason.NoExif => t["BadgeNoExif"],
            SkipReason.Unreadable => t["BadgeUnreadable"],
            SkipReason.UnsupportedType => t["BadgeUnsupported"],
            _ => "",
        };
        return new()
        {
            Name = file.Name, Depth = row.Depth, Badge = badge, AccessibleName = $"{file.Name} {badge}".TrimEnd(),
            Glyph = file.Category switch
            {
                FileCategory.Jpg => "\uE91B",
                FileCategory.Raw => "\uE722",
                FileCategory.Retouch => "\uE790",
                _ => "\uE8A5",
            },
        };
    }

    private void Toggle(RowItem row)
    {
        if (row.Folder is not { DirectCount: > 0 } folder) return;
        _overrides[folder.Id] = !row.IsExpanded;
        // 全部を入れ替えるとスクロール位置とフォーカスが失われるので、戻す
        _scroll ??= FindScrollViewer(List);
        var offset = _scroll?.VerticalOffset ?? 0;
        var index = Rows.IndexOf(row);
        var focused = (List.ContainerFromIndex(index) as Control)?.FocusState ?? FocusState.Unfocused;
        Refresh();
        List.UpdateLayout();
        _scroll?.ChangeView(null, offset, null, disableAnimation: true);
        List.UpdateLayout();
        if (focused != FocusState.Unfocused) (List.ContainerFromIndex(index) as Control)?.Focus(focused);
    }

    private void List_ItemClick(object sender, ItemClickEventArgs e) => Toggle((RowItem)e.ClickedItem);

    private void List_KeyDown(object sender, KeyRoutedEventArgs e)
    {
        if (e.Key is not (VirtualKey.Left or VirtualKey.Right)) return;
        if (e.OriginalSource is not ListViewItem item || List.ItemFromContainer(item) is not RowItem row) return;
        if (row.Folder is null || row.IsExpanded == (e.Key == VirtualKey.Right)) return;
        Toggle(row);
        e.Handled = true;
    }

    private void Remove_Click(object sender, RoutedEventArgs e)
    {
        if (((FrameworkElement)sender).Tag is TreeSection { Unit: { } unit }) RemoveRequested?.Invoke(unit);
    }

    private static ScrollViewer? FindScrollViewer(DependencyObject parent)
    {
        for (var i = 0; i < VisualTreeHelper.GetChildrenCount(parent); i++)
        {
            var child = VisualTreeHelper.GetChild(parent, i);
            if ((child as ScrollViewer ?? FindScrollViewer(child)) is { } found) return found;
        }
        return null;
    }
}
