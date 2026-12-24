using System.Diagnostics;
using Imanage.Core;
using Imanage.Model;
using Microsoft.UI;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation.Peers;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.Windows.Storage.Pickers;
using Windows.ApplicationModel.DataTransfer;

namespace Imanage.Views;

/// <summary>「対象外」と「エラー」の一覧の 1 行</summary>
public sealed class ProblemItem(string path, string reason)
{
    public string Path { get; } = path;
    public string Reason { get; } = reason;
    public string Name => System.IO.Path.GetFileName(Path);
    public string Folder => System.IO.Path.GetDirectoryName(Path) ?? "";
    public Visibility RevealVisibility => Path.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
}

public sealed class UnitItem(InputUnit unit)
{
    public InputUnit Unit { get; } = unit;
    public string Name => Unit.Name;
    public string Folder => Unit.Folder;
}

public sealed partial class MainPage : Page
{
    private static Texts T => App.Texts;
    private readonly WindowId _window;
    private readonly SettingsStore _settings;
    private IReadOnlyList<InputUnit>? _shownUnits;
    private IReadOnlyList<FolderTree>? _shownTrees;
    private bool _shownDone;
    private Status? _shownStatus;
    private bool _picking;
    private bool _dialogOpen;

    public OrganizeStore Store { get; }

    public MainPage(OrganizeStore store, SettingsStore settings, WindowId window)
    {
        Store = store;
        _window = window;
        _settings = settings;
        InitializeComponent();
        // "," のキーには名前が無いので、番号（VK_OEM_COMMA）で足す
        var comma = new KeyboardAccelerator { Key = (Windows.System.VirtualKey)0xBC, Modifiers = Windows.System.VirtualKeyModifiers.Control };
        comma.Invoked += Settings_Invoked;
        KeyboardAccelerators.Add(comma);
        Hierarchy.Attach(settings);
        Destination.Attach(settings);
        Source.ListName = T["SourceListName"];
        Dest.ListName = T["DestListName"];
        Store.PropertyChanged += (_, e) =>
        {
            // 名前のある変更は進捗だけで、x:Bind が見せる
            if (string.IsNullOrEmpty(e.PropertyName)) Render();
        };
        Render();
        Loaded += async (_, _) => await Store.LoadAsync();
    }

    // MARK: 表示

    private bool IsCopyMode => Store.Mode == TransferMode.Copy;

    private void Render()
    {
        var done = Store.DidExecute;
        // 移動した後の移動元は、もう中身が無い。コピーや途中で止めたときは写真が残っているので薄くしない
        var retired = done && !IsCopyMode && !Store.WasStopped;

        if (!ReferenceEquals(_shownUnits, Store.Units) || _shownDone != done)
        {
            var added = _shownUnits is not null && Store.Units.Count > _shownUnits.Count && _shownUnits.Count > 0;
            Source.Show(Store.Units.Select(u => new TreeSection(u.Folder, u.Tree, true, u)).ToList(), canRemove: !done);
            UnitButtons.ItemsSource = Store.Units.Select(u => new UnitItem(u)).ToList();
            UnitJump.Visibility = Visible(Store.Units.Count > 1);
            AddBox.Visibility = Visible(!done);
            (_shownUnits, _shownDone) = (Store.Units, done);
            if (added) Source.ScrollTo(Store.Units[^1]);
        }
        if (!ReferenceEquals(_shownTrees, Store.DestTrees))
        {
            // 出力先が分かれるときは、どのフォルダの中かを見出しで示す
            var headers = Store.DestTrees.Count > 1;
            Dest.Show(Store.DestTrees.Select(t => new TreeSection(t.Root, t, headers)).ToList(), canRemove: false);
            _shownTrees = Store.DestTrees;
        }

        SourceTitle.Text = T[IsCopyMode ? "SourceCopy" : "SourceMove"];
        SourceTotal.Text = T.Format("Total", Store.Units.Sum(u => u.Scan.Scanned.Count));
        var skipped = Store.Units.Sum(u => u.Scan.Skipped.Count);
        SkippedButton.Visibility = Visible(skipped > 0);
        SkippedButton.Content = T.Format("SkippedCount", skipped);
        SourceBorder.Style = PageStyle(retired ? "PanelRetired" : "PanelActive");
        Source.Opacity = retired ? 0.55 : 1;

        DestTitle.Text = T[(IsCopyMode ? "DestCopy" : "DestMove") + (Store.WasStopped ? "Partial" : done ? "Done" : "")];
        DestIcon.Glyph = Store.WasStopped ? "\uE71A" : done ? "\uE73E" : "\uE8DE";
        DestTotal.Text = T.Format("Total", Store.Plan?.MoveCount ?? 0);
        DestPath.Text = Store.DestTrees is [var only] ? only.Root : T.Format("Destinations", Store.DestTrees.Count);
        DestPath.FontFamily = (FontFamily)Application.Current.Resources[Store.DestTrees.Count == 1 ? "MonoFont" : "ContentControlThemeFontFamily"];
        ToolTipService.SetToolTip(DestPath, DestPath.Text);
        DestBorder.Style = PageStyle(done ? "PanelActive" : "PanelPreview");

        UndoButton.Style = (Style)Application.Current.Resources[done ? "AccentButtonStyle" : "DefaultButtonStyle"];
        ToolTipService.SetToolTip(UndoButton, T[done && IsCopyMode ? "UndoTipCopy" : "UndoTip"]);
        RenderStatus();
    }

    private void RenderStatus()
    {
        var status = Store.IsExecuting ? null : Store.Status;
        StatusRow.Visibility = Visible(status is not null);
        ErrorsButton.Visibility = Visible(Store.LastResult is { Errors.Count: > 0 });
        if (status == _shownStatus) return;
        _shownStatus = status;
        if (status is null) return;
        StatusText.Text = status.Message;
        ToolTipService.SetToolTip(StatusText, status.Message);
        StatusIcon.Style = PageStyle($"Status{status.Kind}");
        FrameworkElementAutomationPeer.FromElement(StatusText)?.RaiseAutomationEvent(AutomationEvents.LiveRegionChanged);
    }

    private Style PageStyle(string key) => (Style)Resources[key];

    private static Visibility Visible(bool value) => value ? Visibility.Visible : Visibility.Collapsed;
    // 引数が null になると x:Bind は関数を呼ばず、前の表示が残る。null にならない値だけを渡す
    public static Visibility StartVisibility(bool hasPlan) => Visible(!hasPlan);
    public static Visibility PreviewVisibility(bool hasPlan) => Visible(hasPlan);
    public static Visibility BeforeVisibility(bool hasPlan, bool done) => Visible(hasPlan && !done);
    public static bool Not(bool value) => !value;
    public static bool CanAdd(bool executing) => !executing;
    public static bool CanChooseDestination(bool executing, bool done) => !executing && !done;
    public static bool IsZero(int value) => value == 0;
    public static double AtLeastOne(int value) => Math.Max(1, value);
    public static bool IsMove(TransferMode mode) => mode == TransferMode.Move;
    public static bool IsCopy(TransferMode mode) => mode == TransferMode.Copy;
    public static string Fraction(int done, int total) => total == 0 ? "" : $"{done} / {total}";
    public static string ProgressText(int done, int total, bool organizing) =>
        organizing ? Fraction(done, total) : $"{T["Undoing"]} {Fraction(done, total)}";
    public static string StopText(bool stopping) => T[stopping ? "Stopping" : "Stop"];
    public static string ExecuteText(TransferMode mode) => T[mode == TransferMode.Copy ? "ExecuteCopy" : "ExecuteMove"];
    public static string ExecuteGlyph(TransferMode mode) => mode == TransferMode.Copy ? "\uE8C8" : "\uE768";

    // MARK: 入力

    private void Page_DragOver(object sender, DragEventArgs e)
    {
        if (Store.IsExecuting || !e.DataView.Contains(StandardDataFormats.StorageItems)) return;
        e.AcceptedOperation = DataPackageOperation.Link;
        e.DragUIOverride.Caption = T["DropCaption"];
    }

    private async void Page_Drop(object sender, DragEventArgs e)
    {
        if (!e.DataView.Contains(StandardDataFormats.StorageItems)) return;
        var deferral = e.GetDeferral();
        List<string> paths;
        try
        {
            paths = (await e.DataView.GetStorageItemsAsync()).Select(i => i.Path).ToList();
        }
        finally
        {
            deferral.Complete();
        }
        // カメラやスマートフォンの中の写真は、普通のフォルダに無いのでパスを持たない
        var noPath = paths.RemoveAll(string.IsNullOrEmpty);
        await Store.AddAsync(paths);
        if (noPath > 0) Store.ShowWarning(T.Format("DropNoPath", noPath));
    }

    private Task ChooseFilesAsync() => PickAsync(async () =>
    {
        var picker = new FileOpenPicker(_window) { SettingsIdentifier = "input", SuggestedStartLocation = PickerLocationId.PicturesLibrary };
        foreach (var extension in ImanageExtensions.All) picker.FileTypeFilter.Add(extension);
        return (await picker.PickMultipleFilesAsync()).Select(f => f.Path).ToList();
    });

    private Task ChooseFolderAsync() => PickAsync(async () =>
    {
        var picker = new FolderPicker(_window) { SettingsIdentifier = "input", SuggestedStartLocation = PickerLocationId.PicturesLibrary };
        return (await picker.PickMultipleFoldersAsync()).Select(f => f.Path).ToList();
    });

    private async void Destination_ChooseRequested() => await PickAsync(async () =>
    {
        // 写真を選ぶ画面とは別に、前に開いた場所を覚える
        var picker = new FolderPicker(_window) { SettingsIdentifier = "destination", SuggestedStartLocation = PickerLocationId.PicturesLibrary };
        return await picker.PickSingleFolderAsync() is { } folder ? [folder.Path] : [];
    }, paths =>
    {
        if (paths is [var path] && !Store.IsExecuting) _settings.UseDestination(path);
        return Task.CompletedTask;
    });

    private async Task PickAsync(Func<Task<List<string>>> pick, Func<List<string>, Task>? use = null)
    {
        if (_picking || Store.IsExecuting) return;
        _picking = true;
        List<string> paths;
        try
        {
            paths = await pick();
        }
        catch (System.Runtime.InteropServices.COMException e)
        {
            Store.ShowWarning(T.Format("PickFailed", e.Message));
            return;
        }
        finally
        {
            _picking = false;
        }
        await (use ?? Store.AddAsync)(paths);
    }

    private async void ChooseFiles_Click(object sender, RoutedEventArgs e) => await ChooseFilesAsync();
    private async void ChooseFolder_Click(object sender, RoutedEventArgs e) => await ChooseFolderAsync();

    private async void ChooseFiles_Invoked(KeyboardAccelerator sender, KeyboardAcceleratorInvokedEventArgs args)
    {
        args.Handled = true;
        await ChooseFilesAsync();
    }

    private async void ChooseFolder_Invoked(KeyboardAccelerator sender, KeyboardAcceleratorInvokedEventArgs args)
    {
        args.Handled = true;
        await ChooseFolderAsync();
    }

    private void Source_RemoveRequested(InputUnit unit) => Store.Remove(unit);
    private void Unit_Click(object sender, RoutedEventArgs e) => Source.ScrollTo(((UnitItem)((FrameworkElement)sender).Tag).Unit);

    // MARK: 一覧

    private void SourceCollapse_Click(object sender, RoutedEventArgs e) => Source.Apply(ExpandPolicy.None);
    private void SourceFolders_Click(object sender, RoutedEventArgs e) => Source.Apply(ExpandPolicy.ExceptLeaves);
    private void SourceExpand_Click(object sender, RoutedEventArgs e) => Source.Apply(ExpandPolicy.All);
    private void DestCollapse_Click(object sender, RoutedEventArgs e) => Dest.Apply(ExpandPolicy.None);
    private void DestFolders_Click(object sender, RoutedEventArgs e) => Dest.Apply(ExpandPolicy.ExceptLeaves);
    private void DestExpand_Click(object sender, RoutedEventArgs e) => Dest.Apply(ExpandPolicy.All);

    private void Skipped_Opening(object sender, object e) => SkippedList.ItemsSource = Store.Units.SelectMany(u => u.Scan.Skipped)
        .Select(s => new ProblemItem(s.Path, T[s.Reason switch
        {
            SkipReason.NoExif => "ReasonNoExif",
            SkipReason.Unreadable => "ReasonUnreadable",
            _ => "ReasonUnsupported",
        }])).ToList();

    private void Errors_Opening(object sender, object e) => ErrorList.ItemsSource = (Store.LastResult?.Errors ?? [])
        .Select(error => new ProblemItem(error.File ?? "", ErrorText(error))).ToList();

    private static string ErrorText(OrganizeError error) => error switch
    {
        { LeftAt: { } left } => T.Format("ErrorLeftover", left),
        { Kind: OrganizeErrorKind.JournalUnwritable } => T.Format("ErrorJournal", error.Reason),
        { Kind: OrganizeErrorKind.CreateDirectory } => T.Format("ErrorCreateFolder", error.Reason),
        { Kind: OrganizeErrorKind.SourceKept } => T["ErrorSourceKept"],
        _ => error.Reason,
    };

    private void Reveal_Click(object sender, RoutedEventArgs e)
    {
        var path = (string)((FrameworkElement)sender).Tag;
        // explorer は /select, の後のパスだけを引用符で囲む形しか受け付けない（パスに " は使えないので安全）
        // 名前だけで起動すると、作業フォルダなどにある同名の別物が先に見つかりうるので、場所まで指定する
        var windows = Environment.GetFolderPath(Environment.SpecialFolder.Windows);
        Process.Start(new ProcessStartInfo(System.IO.Path.Combine(windows, "explorer.exe"), $"/select,\"{path}\"") { WorkingDirectory = windows })?.Dispose();
    }

    // MARK: 実行と取り消し

    private async void Execute_Click(SplitButton sender, SplitButtonClickEventArgs args)
    {
        await Store.ExecuteAsync();
        RestoreFocus();
    }


    /// <summary>SplitButton は、無効から有効に戻っても、無効のときの透明な背景が残ることがある
    /// （microsoft-ui-xaml #9656。マウスを載せるまで直らない）。中身を作り直して、正しい色にする</summary>
    private void Execute_IsEnabledChanged(object sender, DependencyPropertyChangedEventArgs e)
    {
        var button = (SplitButton)sender;
        if (!button.IsEnabled) return;
        var template = button.Template;
        button.Template = null;
        button.Template = template;
    }

    private void ModeMove_Click(object sender, RoutedEventArgs e) => Store.Mode = TransferMode.Move;
    private void ModeCopy_Click(object sender, RoutedEventArgs e) => Store.Mode = TransferMode.Copy;
    private void Stop_Click(object sender, RoutedEventArgs e) => Store.Stop();
    private void Clear_Click(object sender, RoutedEventArgs e)
    {
        Store.Reset();
        RestoreFocus();
    }

    private async void Undo_Click(object sender, RoutedEventArgs e) => await UndoAsync();

    /// <summary>押したボタンが消えると、フォーカスがタイトルバーへ飛ぶ。キーボードで続けられるように戻す。
    /// 「元に戻す」に置かないのは、Enter を続けて押したときに取り消してしまわないため</summary>
    private void RestoreFocus()
    {
        for (var e = FocusManager.GetFocusedElement(XamlRoot) as DependencyObject; e is not null; e = VisualTreeHelper.GetParent(e))
            if (e == this) return;
        UpdateLayout();
        if (Store.HasPlan) Dest.FocusList();
        else StartButton.Focus(FocusState.Programmatic);
    }

    private void Stop_Invoked(KeyboardAccelerator sender, KeyboardAcceleratorInvokedEventArgs args)
    {
        args.Handled = Store.CanStop;
        Store.Stop();
    }

    private async void Undo_Invoked(KeyboardAccelerator sender, KeyboardAcceleratorInvokedEventArgs args)
    {
        args.Handled = true;
        await UndoAsync();
    }

    private async Task UndoAsync()
    {
        await Store.UndoAsync();
        if (Store.BlockedUndo is { } blocked) await AskBlockedAsync(blocked);
        RestoreFocus();
    }

    private async Task AskBlockedAsync(BlockedUndo blocked)
    {
        var dialog = new ContentDialog
        {
            XamlRoot = XamlRoot,
            Title = T.Format("BlockedTitle", blocked.Volume),
            Content = new TextBlock { Text = T["BlockedDetail"], TextWrapping = TextWrapping.Wrap },
            PrimaryButtonText = T["BlockedSkip"],
            CloseButtonText = T["Close"],
            DefaultButton = ContentDialogButton.Close,
        };
        if (await ShowDialogAsync(dialog) == ContentDialogResult.Primary) await Store.SkipBlockedUndoAsync();
        else Store.DismissBlockedUndo();
    }

    // MARK: 設定

    /// <summary>処理中は開かない（言語を変えて再起動すると、写真の移動が途中で切れるため）</summary>
    private async Task ShowSettingsAsync()
    {
        if (!Store.IsExecuting) await ShowDialogAsync(new SettingsDialog(_settings) { XamlRoot = XamlRoot });
    }

    /// <summary>ContentDialog は同時に 1 つしか開けない（2 つ目は例外になる）</summary>
    private async Task<ContentDialogResult> ShowDialogAsync(ContentDialog dialog)
    {
        if (_dialogOpen) return ContentDialogResult.None;
        _dialogOpen = true;
        try
        {
            return await dialog.ShowAsync();
        }
        finally
        {
            _dialogOpen = false;
        }
    }

    private async void Hierarchy_SettingsRequested() => await ShowSettingsAsync();

    private async void Settings_Invoked(KeyboardAccelerator sender, KeyboardAcceleratorInvokedEventArgs args)
    {
        args.Handled = true;
        await ShowSettingsAsync();
    }
}
