using System.Collections.ObjectModel;
using Imanage.Core;
using Imanage.Model;
using Microsoft.UI.Input;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Input;
using Windows.ApplicationModel.DataTransfer;
using Windows.System;
using Windows.UI.Core;

namespace Imanage.Views;

/// <summary>振り分ける階層を編集する帯。上が使う項目（順番あり）、下が使っていない項目</summary>
public sealed partial class HierarchyBar : UserControl
{
    private static Texts T => App.Texts;
    private SettingsStore? _settings;
    private IReadOnlyList<string>? _shown;
    private bool _shownHelp;
    /// <summary>ドラッグ中の項目。ほかのアプリから来たものと区別する</summary>
    private string? _dragging;
    private bool _wrap;
    /// <summary>名前を変えているプリセット。null なら、新しく保存する名前</summary>
    private Guid? _renaming;

    public ObservableCollection<ChipItem> AppliedItems { get; } = [];

    /// <summary>設定の歯車が押された</summary>
    public event Action? SettingsRequested;

    public HierarchyBar()
    {
        InitializeComponent();
        Applied.CanDragItems = Applied.CanReorderItems = Applied.AllowDrop = CanDragChips();
        RenderShowAll();
    }

    /// <summary>管理者として動いているとき、WinUI はドラッグで異常終了することがある（microsoft-ui-xaml #7690）。
    /// キーボードとメニューでの並べ替えは、そのときも使える</summary>
    public static bool CanDragChips() => !Environment.IsPrivilegedProcess;

    public void Attach(SettingsStore settings)
    {
        _settings = settings;
        settings.PropertyChanged += (_, _) => Render();
        Render();
    }

    private SettingsStore Settings => _settings!;

    private void Render()
    {
        if (ReferenceEquals(_shown, Settings.Hierarchy) && _shownHelp == Settings.ChipHelp) return;
        (_shown, _shownHelp) = (Settings.Hierarchy, Settings.ChipHelp);
        AppliedItems.Clear();
        foreach (var key in Settings.Hierarchy) AppliedItems.Add(Item(key, AppliedItems.Count + 1));
        Candidates.ItemsSource = Settings.AvailableFields.Select(k => Item(k, 0)).ToList();
        EmptyHint.Visibility = AppliedItems.Count == 0 ? Visibility.Visible : Visibility.Collapsed;
        AllUsed.Visibility = Settings.AvailableFields.Any() ? Visibility.Collapsed : Visibility.Visible;
        HelpToggle.IsChecked = Settings.ChipHelp;
    }

    private ChipItem Item(string key, int position) => new(HierarchyField.All.First(f => f.Key == key), position, Settings.ChipHelp);

    private static ChipItem Chip(object sender) => (ChipItem)((FrameworkElement)sender).Tag;

    // MARK: 項目の出し入れと並べ替え

    private void Add_Click(object sender, RoutedEventArgs e) => Settings.InsertField(Chip(sender).Key);
    private void Remove_Click(object sender, RoutedEventArgs e) => Settings.RemoveField(Chip(sender).Key);
    private void Settings_Click(object sender, RoutedEventArgs e) => SettingsRequested?.Invoke();
    private void Help_Click(object sender, RoutedEventArgs e) => Settings.ChipHelp = HelpToggle.IsChecked == true;

    private void MoveChip(ChipItem chip, int by)
    {
        var index = AppliedItems.IndexOf(chip);
        var to = index + by;
        if (index < 0 || to < 0 || to >= AppliedItems.Count) return;
        Settings.InsertField(chip.Key, to);
        FocusChip(to);
    }

    private void RemoveChip(ChipItem chip)
    {
        var index = AppliedItems.IndexOf(chip);
        Settings.RemoveField(chip.Key);
        FocusChip(Math.Min(index, AppliedItems.Count - 1));
    }

    /// <summary>作り直した後も、続けてキーボードで操作できるようにする</summary>
    private void FocusChip(int index)
    {
        if (index < 0) return;
        Applied.UpdateLayout();
        Applied.ScrollIntoView(AppliedItems[index]);
        Applied.UpdateLayout();
        (Applied.ContainerFromIndex(index) as Control)?.Focus(FocusState.Keyboard);
    }

    private void Applied_KeyDown(object sender, KeyRoutedEventArgs e)
    {
        if (e.OriginalSource is not ListViewItem item || Applied.ItemFromContainer(item) is not ChipItem chip) return;
        var ctrl = InputKeyboardSource.GetKeyStateForCurrentThread(VirtualKey.Control).HasFlag(CoreVirtualKeyStates.Down);
        switch (e.Key)
        {
            case VirtualKey.Delete: RemoveChip(chip); break;
            case VirtualKey.Left when ctrl: MoveChip(chip, -1); break;
            case VirtualKey.Right when ctrl: MoveChip(chip, 1); break;
            default: return;
        }
        e.Handled = true;
    }

    private void Applied_ContextRequested(UIElement sender, ContextRequestedEventArgs e)
    {
        var element = e.OriginalSource as FrameworkElement;
        var chip = element is ListViewItem item ? Applied.ItemFromContainer(item) as ChipItem : element?.DataContext as ChipItem;
        if (chip is null || element is null) return;
        var index = AppliedItems.IndexOf(chip);
        var menu = new MenuFlyout();
        Add("ChipForward", "\uE72B", index > 0, () => MoveChip(chip, -1));
        Add("ChipBack", "\uE72A", index < AppliedItems.Count - 1, () => MoveChip(chip, 1));
        Add("ChipRemove", "\uE711", true, () => RemoveChip(chip));
        if (e.TryGetPosition(element, out var point)) menu.ShowAt(element, new FlyoutShowOptions { Position = point });
        else menu.ShowAt(element);
        e.Handled = true;

        void Add(string text, string glyph, bool enabled, Action action)
        {
            var entry = new MenuFlyoutItem { Text = T[text], Icon = new FontIcon { Glyph = glyph }, IsEnabled = enabled };
            entry.Click += (_, _) => action();
            menu.Items.Add(entry);
        }
    }

    // MARK: ドラッグ

    private void Applied_DragItemsStarting(object sender, DragItemsStartingEventArgs e)
    {
        _dragging = (e.Items[0] as ChipItem)?.Key;
        e.Data.RequestedOperation = DataPackageOperation.Move;
        if (_dragging is not null) e.Data.SetText(_dragging);
    }

    private void Applied_DragItemsCompleted(ListViewBase sender, DragItemsCompletedEventArgs args)
    {
        _dragging = null;
        // 並べ替えは ListView が AppliedItems に対して済ませている。候補へ落としたときは、すでに外れている
        if (AppliedItems.Select(i => i.Key).ToHashSet().SetEquals(Settings.Hierarchy))
            Settings.Hierarchy = AppliedItems.Select(i => i.Key).ToList();
    }

    private void Candidate_DragStarting(UIElement sender, DragStartingEventArgs args)
    {
        _dragging = Chip(sender).Key;
        args.Data.RequestedOperation = DataPackageOperation.Move;
        args.Data.SetText(_dragging);
    }

    private void Candidate_DropCompleted(UIElement sender, DropCompletedEventArgs args) => _dragging = null;

    private bool IsDraggingCandidate => _dragging is { } key && !Settings.Hierarchy.Contains(key);

    private void Applied_DragOver(object sender, DragEventArgs e)
    {
        if (!IsDraggingCandidate) return;
        e.AcceptedOperation = DataPackageOperation.Move;
        e.DragUIOverride.Caption = T.Format("AddName", Settings.FieldName(_dragging!));
        e.Handled = true;
    }

    private void Applied_Drop(object sender, DragEventArgs e)
    {
        if (!IsDraggingCandidate) return;
        var x = e.GetPosition(Applied).X;
        var index = 0;
        // 落とした所より左に中心があるチップの後ろへ入れる
        while (index < AppliedItems.Count && Applied.ContainerFromIndex(index) is FrameworkElement chip
               && chip.TransformToVisual(Applied).TransformPoint(new(chip.ActualWidth / 2, 0)).X < x) index++;
        Settings.InsertField(_dragging!, index);
        e.Handled = true;
    }

    private void Pool_DragOver(object sender, DragEventArgs e)
    {
        if (_dragging is not { } key || IsDraggingCandidate) return;
        e.AcceptedOperation = DataPackageOperation.Move;
        e.DragUIOverride.Caption = T.Format("RemoveName", Settings.FieldName(key));
        e.Handled = true;
    }

    private void Pool_Drop(object sender, DragEventArgs e)
    {
        if (_dragging is not { } key || IsDraggingCandidate) return;
        Settings.RemoveField(key);
        e.Handled = true;
    }

    // MARK: 候補の広げ方

    private void ShowAll_Click(object sender, RoutedEventArgs e)
    {
        _wrap = !_wrap;
        RenderShowAll();
    }

    private void RenderShowAll()
    {
        ShowAll.Content = T[_wrap ? "ShowOneRow" : "ShowAllFields"];
        // 低いウィンドウでも一覧が残るよう、広げたときの高さは 4 行まで。続きがあると分かるよう、5 行目を少し見せる
        PoolScroll.MaxHeight = _wrap ? 150 : double.PositiveInfinity;
        PoolScroll.HorizontalScrollMode = _wrap ? ScrollMode.Disabled : ScrollMode.Auto;
        PoolScroll.HorizontalScrollBarVisibility = _wrap ? ScrollBarVisibility.Disabled : ScrollBarVisibility.Auto;
        PoolScroll.VerticalScrollMode = _wrap ? ScrollMode.Auto : ScrollMode.Disabled;
        PoolScroll.VerticalScrollBarVisibility = _wrap ? ScrollBarVisibility.Auto : ScrollBarVisibility.Disabled;
        if (Candidates.ItemsPanelRoot is ChipPanel panel) panel.Wrap = _wrap;
    }

    // MARK: プリセット

    private void Presets_Opening(object sender, object e)
    {
        EndNaming();
        RenderPresets();
    }

    private void RenderPresets()
    {
        PresetList.ItemsSource = Settings.AllPresets.Select(p =>
            new PresetItem(p, Settings.IsDefaultPreset(p.Id), string.Join(" › ", p.Fields.Select(Settings.FieldName)))).ToList();
        PresetSave.IsEnabled = Settings.Hierarchy.Count > 0;
    }

    private static HierarchyPreset Preset(object sender) => ((PresetItem)((FrameworkElement)sender).Tag).Preset;

    private void Preset_Click(object sender, RoutedEventArgs e)
    {
        Settings.ApplyPreset(Preset(sender));
        PresetFlyout.Hide();
    }

    private void PresetPin_Click(object sender, RoutedEventArgs e)
    {
        Settings.ToggleDefaultPreset(Preset(sender).Id);
        RenderPresets();
    }

    private void PresetDelete_Click(object sender, RoutedEventArgs e)
    {
        Settings.RemovePreset(Preset(sender).Id);
        EndNaming();
        RenderPresets();
    }

    private void PresetRename_Click(object sender, RoutedEventArgs e) => BeginNaming(Preset(sender).Id, Preset(sender).Name);
    private void PresetSave_Click(object sender, RoutedEventArgs e) => BeginNaming(null, Settings.SuggestedPresetName());
    private void PresetCommit_Click(object sender, RoutedEventArgs e) => CommitName();
    private void PresetCancel_Click(object sender, RoutedEventArgs e) => EndNaming();

    private void PresetName_KeyDown(object sender, KeyRoutedEventArgs e)
    {
        if (e.Key != VirtualKey.Enter) return;
        e.Handled = true;
        CommitName();
    }

    private void BeginNaming(Guid? id, string name)
    {
        _renaming = id;
        PresetSave.Visibility = Visibility.Collapsed;
        PresetNameRow.Visibility = Visibility.Visible;
        PresetName.Text = name;
        PresetName.SelectAll();
        PresetName.Focus(FocusState.Programmatic);
    }

    private void CommitName()
    {
        if (_renaming is { } id) Settings.RenamePreset(id, PresetName.Text);
        else Settings.SavePreset(PresetName.Text);
        EndNaming();
        RenderPresets();
    }

    private void EndNaming()
    {
        PresetNameRow.Visibility = Visibility.Collapsed;
        PresetSave.Visibility = Visibility.Visible;
    }
}
