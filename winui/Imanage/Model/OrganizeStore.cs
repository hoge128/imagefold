using Imanage.Core;

namespace Imanage.Model;

/// <summary>1 回のドロップの中の 1 フォルダ（ファイルのドロップでは、親フォルダごとに 1 つ）</summary>
public sealed record InputUnit(DropGroup Group, ScanResult Scan, FolderTree Tree)
{
    public string Folder => Group.Folder;
    public string Name => Path.GetFileName(Folder) is { Length: > 0 } name ? name : Folder;
}

public enum StatusKind { Info, Success, Warning }

public sealed record Status(string Message, StatusKind Kind = StatusKind.Info);

/// <summary>使ったディスクが外れているため、取り消せない操作</summary>
public sealed record BlockedUndo(string OperationId, string Volume);

/// <summary>
/// ドロップ → プレビュー → 実行 → 取り消しの状態。app/Imanage/Stores/OrganizeStore.swift の移植で、
/// 状態の移り変わりは formal/Imanage/AppFlow.lean のモデルに合わせる。
/// 画面のスレッドから使い、ディスクを読み書きする処理だけを別のスレッドで行う。WinUI には依存しない。
/// </summary>
public sealed class OrganizeStore : ObservableObject
{
    private readonly Texts texts;
    private readonly JournalFile journalFile;
    private readonly SettingsStore settings;
    private readonly Action<string>? trash;
    private readonly IVolumeProbe? volumes;
    private readonly ScanBoard _scans = new();
    private CancellationTokenSource? _stop;
    private bool _hasLiveOperation;

    public OrganizeStore(Texts texts, JournalFile journalFile, SettingsStore settings, Action<string>? trash = null, IVolumeProbe? volumes = null)
    {
        (this.texts, this.journalFile, this.settings, this.trash, this.volumes) = (texts, journalFile, settings, trash, volumes);
        // 階層や出力先が変わったら、写真を読み直さずに計画だけを作り直す
        settings.PlanChanged += () =>
        {
            RebuildPlan();
            Notify();
        };
    }

    public TransferMode Mode
    {
        get => settings.TransferMode;
        set
        {
            if (IsExecuting || Mode == value) return;
            settings.TransferMode = value;
            Notify();
        }
    }

    /// <summary>入力と移動先。変わるたびに別のリストになるので、参照を比べれば変化が分かる</summary>
    public IReadOnlyList<InputUnit> Units { get; private set; } = [];
    public IReadOnlyList<FolderTree> DestTrees { get; private set; } = [];
    public OrganizePlan? Plan { get; private set; }

    public bool IsScanning => _scans.IsActive;
    public int ScanTotal => _scans.Total;
    public int ScanDone => _scans.Done;

    /// <summary>振り分けか取り消しの最中</summary>
    public bool IsExecuting { get; private set; }
    /// <summary>振り分けの最中。止められるのはこの間だけで、取り消しは途中で止めない</summary>
    public bool IsOrganizing => _stop is not null;
    /// <summary>「止める」を押してから、処理中の 1 件が終わるまでの間</summary>
    public bool IsStopping => _stop?.IsCancellationRequested == true;
    public int ProgressDone { get; private set; }
    public int ProgressTotal { get; private set; }

    /// <summary>実行が終わり、結果を見せて取り消しを待っている</summary>
    public bool DidExecute { get; private set; }
    public OrganizeResult? LastResult { get; private set; }
    public Status? Status { get; private set; }
    /// <summary>null でない間、つなぐか、とばすかを尋ねる</summary>
    public BlockedUndo? BlockedUndo { get; private set; }

    public bool HasPlan => Plan is not null;
    public bool CanExecute => Plan is { MoveCount: > 0 } && !DidExecute && !IsExecuting && !IsScanning;
    public bool CanUndo => _hasLiveOperation && !IsExecuting;
    public bool CanStop => IsOrganizing && !IsStopping;
    public bool WasStopped => DidExecute && LastResult?.StoppedAfter is not null;

    /// <summary>前回起動したときの操作も取り消せるように、履歴を読む</summary>
    public async Task LoadAsync()
    {
        await ReadUndoStateAsync();
        Notify();
    }

    // MARK: 入力とプレビュー

    public async Task AddAsync(IReadOnlyList<string> paths)
    {
        if (IsExecuting || paths.Count == 0) return;
        if (DidExecute) Reset();
        if (Units.Count == 0 && !IsScanning) settings.UseDefaultDestination();

        var config = settings.Config;
        var token = _scans.Begin();
        Status = null;
        Notify();
        var added = new List<InputUnit>();
        try
        {
            var all = await Task.Run(() => InputCollector.Split(paths));
            var (groups, repeated) = InputCollector.RemoveDuplicates(all, Units.SelectMany(u => u.Group.Paths));
            // 進捗の分母を決めるため、先にすべてのファイルを集める
            var pending = await Task.Run(() => groups
                .Select(g => (Group: g, Files: InputCollector.CollectFiles(g.Paths))).Where(p => p.Files.Count > 0).ToList());
            var total = pending.Sum(p => p.Files.Count);
            _scans.SetTotal(token, total);
            Notify(nameof(ScanTotal), nameof(ScanDone));

            var progress = new Progress<int>(done =>
            {
                _scans.Advance(token, done);
                Notify(nameof(ScanDone));
            });
            var step = Math.Max(1, total / 200);
            var offset = 0;
            var unreadable = 0;
            foreach (var (group, files) in pending)
            {
                var start = offset;
                offset += files.Count;
                var unit = await Task.Run(() =>
                {
                    var scan = new PathCalculator(config).ScanFiles(files, (done, count) =>
                    {
                        if (done % step == 0 || done == count) ((IProgress<int>)progress).Report(start + done);
                    });
                    return new InputUnit(group, scan, FolderTree.Source(scan, group.Folder));
                });
                unreadable += unit.Scan.Skipped.Count(s => s.Reason == SkipReason.Unreadable);
                if (unit.Scan.Scanned.Count > 0) added.Add(unit);
            }
            // 解析の間に同じものが追加されていたら、二重に入れない
            var present = Units.SelectMany(u => u.Group.Paths).ToHashSet(StringComparer.OrdinalIgnoreCase);
            added.RemoveAll(u => u.Group.Paths.All(present.Contains));
            Units = Units.Concat(added).ToList();
            Status = AddedStatus(added.Count, repeated.Count, unreadable);
        }
        finally
        {
            _scans.Finish(token);
            if (added.Count > 0) RebuildPlan();
            Notify();
        }
    }

    private Status? AddedStatus(int added, int repeated, int unreadable)
    {
        var notes = new List<string>();
        if (unreadable > 0) notes.Add(texts.Format("AddUnreadable", unreadable));
        if (added == 0 && notes.Count == 0)
            notes.Add(texts[repeated > 0 ? "AddRepeatedAll" : Units.Count == 0 ? "AddNothing" : "AddNothingMore"]);
        else if (repeated > 0) notes.Add(texts.Format("AddRepeated", repeated));
        return notes.Count > 0 ? new(string.Join(" / ", notes), StatusKind.Warning) : null;
    }

    public void Remove(InputUnit unit)
    {
        if (IsExecuting || DidExecute) return;
        Units = Units.Where(u => u != unit).ToList();
        if (Units.Count == 0) Status = null;
        RebuildPlan();
        Notify();
    }

    /// <summary>すべての入力から 1 つの計画を作る。写真は読み直さない</summary>
    private void RebuildPlan()
    {
        if (DidExecute || IsExecuting) return;
        Plan = Units.Count == 0 ? null
            : new PathCalculator(settings.Config).BuildPlan(Units.Select(u => (u.Scan, settings.ResolveDestination(u.Folder))).ToList());
        DestTrees = Plan is null ? [] : FolderTree.Destination(Plan);
    }

    /// <summary>最初の画面へ戻す</summary>
    public void Reset()
    {
        if (IsExecuting) return;
        Plan = null;
        DestTrees = [];
        Units = [];
        DidExecute = false;
        LastResult = null;
        Status = null;
        Notify();
    }

    public void ShowWarning(string message)
    {
        Status = new(message, StatusKind.Warning);
        Notify();
    }

    // MARK: 実行

    public async Task ExecuteAsync()
    {
        // 解析中は実行しない。終わっていない入力が「完了」の画面に入ってしまう
        if (!CanExecute || Plan is not { } plan) return;
        var mode = Mode;
        // コピーでは元のフォルダに触れないので、空フォルダも片付けない
        var folders = mode == TransferMode.Copy ? [] : Units.Where(u => u.Group.IsFolder).Select(u => u.Folder).ToList();
        using var stop = _stop = new CancellationTokenSource();
        var stopping = stop.Token;
        IsExecuting = true;
        Status = null;
        (ProgressDone, ProgressTotal) = (0, plan.MoveCount);
        Notify();
        try
        {
            if (mode == TransferMode.Copy && await Task.Run(() => CopySpace.Check(plan)) is { } shortage)
            {
                Status = new(texts.Format("ExecuteNoSpace", Texts.Bytes(shortage.Needed), Texts.Bytes(shortage.Available)), StatusKind.Warning);
                return;
            }
            if (stopping.IsCancellationRequested)
            {
                Status = new(texts["ExecuteStoppedBefore"]);
                return;
            }
            // 始める前に、操作の開始を履歴へ書く。書けなければ実行しない（途中で落ちても、そこまでを取り消せるように）
            string op;
            try
            {
                op = await Task.Run(journalFile.Begin);
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException)
            {
                Status = new(texts["ExecuteNoJournal"], StatusKind.Warning);
                return;
            }

            var progress = ExecutionProgress();
            var step = Math.Max(1, plan.MoveCount / 200);
            var (result, removed) = await Task.Run(() =>
            {
                var (r, _) = new FileOrganizer(mode, volumes).Execute(plan, a => journalFile.Append(op, a),
                    () => stopping.IsCancellationRequested,
                    (done, total) => { if (done % step == 0 || done == total) progress.Report(done); });
                // 途中で止めたときは、それ以上何も動かさない
                return (r, r.StoppedAfter is null ? EmptyFolders.Cleanup(folders, trash) : 0);
            });

            if (result.StoppedAfter == 0)
            {
                Status = result.LostVolume is { } volume
                    ? new(texts.Format("ExecuteLostBefore", volume), StatusKind.Warning) : new(texts["ExecuteStoppedBefore"]);
                return;
            }
            if (result.StoppedAfter is { } count)
            {
                // 移動先には、処理した分だけを見せる（残りは元の場所にある）
                Plan = plan.Prefix(count);
                DestTrees = FolderTree.Destination(Plan);
            }
            DidExecute = true;
            LastResult = result;
            Status = new(ResultMessage.Organized(texts, result, mode, plan.MoveCount, removed, plan.Skipped.Count),
                result.Errors.Count > 0 || result.LostVolume is not null ? StatusKind.Warning
                : result.StoppedAfter is not null ? StatusKind.Info : StatusKind.Success);
        }
        finally
        {
            await ReadUndoStateAsync();
            _stop = null;
            IsExecuting = false;
            // 実行しなかったときは、その間に変わった設定を反映する
            RebuildPlan();
            Notify();
        }
    }

    /// <summary>処理中の 1 件は最後まで終え、残りには手を付けない。済んだ分は取り消せる</summary>
    public void Stop()
    {
        if (!CanStop) return;
        _stop!.Cancel();
        Notify();
    }

    // MARK: 取り消し

    public async Task UndoAsync()
    {
        if (!CanUndo) return;
        BlockedUndo = null;
        IsExecuting = true;
        Status = null;
        (ProgressDone, ProgressTotal) = (0, 0);
        Notify();
        try
        {
            var operation = await Task.Run(journalFile.LatestLive);
            if (operation is null)
            {
                Status = new(texts["UndoNothing"]);
                return;
            }
            if (await Task.Run(() => operation.Journal.MissingVolume(volumes)) is { } missing)
            {
                Status = new(texts.Format("UndoMissingVolume", missing), StatusKind.Warning);
                BlockedUndo = new(operation.Id, missing);
                return;
            }
            var count = operation.Journal.Actions.Count;
            ProgressTotal = count;
            Notify(nameof(ProgressTotal));
            var progress = ExecutionProgress();
            // コピーの取り消しは 1 件ずつゴミ箱へ送るので、移動より遅い。止まって見えないように細かく伝える
            var step = Math.Max(1, count / 1000);
            var result = await Task.Run(() => operation.Journal.ExecuteUndo(trash, volumes,
                (done, total) => { if (done % step == 0 || done == total) progress.Report(done); }));
            // ディスクが外れて途中で止まったときは印を付けない（つなぎ直せば続きから戻せる）。
            // 印を書けなくても、もう一度取り消すと「スキップ」になるだけで、写真は動かない
            if (result.LostVolume is null) await MarkUndoneAsync(operation.Id);
            DidExecute = false;
            LastResult = null;
            Status = new(ResultMessage.Undone(texts, result),
                result.LostVolume is not null || result.UntrashableCopies > 0 ? StatusKind.Warning : StatusKind.Success);
        }
        finally
        {
            await ReadUndoStateAsync();
            IsExecuting = false;
            // 途中まで見せていた移動先を、入力と揃え直す
            RebuildPlan();
            Notify();
        }
    }

    private IProgress<int> ExecutionProgress() => new Progress<int>(done =>
    {
        if (done <= ProgressDone) return;  // 通知の順は保証されない
        ProgressDone = done;
        Notify(nameof(ProgressDone));
    });

    /// <summary>もうつながないディスクの操作をとばし、それより前の操作を取り消せるようにする。写真には触れない</summary>
    public async Task SkipBlockedUndoAsync()
    {
        if (BlockedUndo is not { } blocked || IsExecuting) return;
        BlockedUndo = null;
        if ((await Task.Run(journalFile.LatestLive))?.Id != blocked.OperationId) return;
        Status = await MarkUndoneAsync(blocked.OperationId)
            ? new(texts["SkipDone"]) : new(texts["SkipFailed"], StatusKind.Warning);
        await ReadUndoStateAsync();
        Notify();
    }

    public void DismissBlockedUndo() => BlockedUndo = null;

    private Task<bool> MarkUndoneAsync(string id) => Task.Run(() =>
    {
        try
        {
            journalFile.MarkUndone(id);
            return true;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            return false;
        }
    });

    private async Task ReadUndoStateAsync() => _hasLiveOperation = await Task.Run(journalFile.LatestLive) is not null;
}
