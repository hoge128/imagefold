namespace Imanage.Core;

/// <summary>行った操作 1 件。形式は Mac 版と同じで、Volumes（ディスクの番号）だけを足している。</summary>
public sealed record JournalAction
{
    /// <summary>"move"・"copy"・"mkdir"</summary>
    public required string Type { get; init; }
    public string? Src { get; init; }
    public string? Dest { get; init; }
    /// <summary>作ったフォルダ。"copy" では出力先のルート</summary>
    public string? Path { get; init; }
    /// <summary>"copy" ではコピーした直後、"move" では動かす前の大きさ</summary>
    public long? Size { get; init; }
    public long? Modified { get; init; }
    public long? SrcModified { get; init; }
    public long? SrcBirth { get; init; }
    public IReadOnlyDictionary<string, uint> Volumes { get; init; } = new Dictionary<string, uint>();

    internal IEnumerable<string> Paths => new[] { Src, Dest, Path }.OfType<string>();

    internal Origin? Origin => Type == "move" && Size is { } s && SrcModified is { } m && SrcBirth is { } b ? new(s, m, b) : null;

    public static JournalAction Move(string src, string dest, Origin? origin = null, IReadOnlyDictionary<string, uint>? volumes = null) => new()
    {
        Type = "move", Src = System.IO.Path.GetFullPath(src), Dest = System.IO.Path.GetFullPath(dest),
        Size = origin?.Size, SrcModified = origin?.Modified, SrcBirth = origin?.Birth,
        Volumes = volumes ?? new Dictionary<string, uint>(),
    };

    public static JournalAction Copy(string src, string dest, string destRoot, IReadOnlyDictionary<string, uint>? volumes = null)
    {
        var to = SafeFile.StampOf(dest);
        return new()
        {
            Type = "copy", Src = System.IO.Path.GetFullPath(src), Dest = System.IO.Path.GetFullPath(dest),
            Path = System.IO.Path.GetFullPath(destRoot),
            Size = to?.Size, Modified = to?.Modified, SrcModified = SafeFile.StampOf(src)?.Modified,
            Volumes = volumes ?? new Dictionary<string, uint>(),
        };
    }

    public static JournalAction Mkdir(string path, IReadOnlyDictionary<string, uint>? volumes = null) => new()
    {
        Type = "mkdir", Path = System.IO.Path.GetFullPath(path), Volumes = volumes ?? new Dictionary<string, uint>(),
    };
}

public sealed class UndoResult
{
    public int Success { get; internal set; }
    public int Skipped { get; internal set; }
    /// <summary>作ったフォルダだが、後からファイルが直接入っていたため残したもの</summary>
    public IReadOnlyList<string> KeptDirectories { get; internal set; } = [];
    /// <summary>ゴミ箱へ送ったコピーの件数（Success にも含まれる）</summary>
    public int TrashedCopies { get; internal set; }
    /// <summary>元の写真が無いか、どちらかの内容が変わっているため残したコピーの件数</summary>
    public int KeptCopies { get; internal set; }
    /// <summary>ゴミ箱の無い場所などで、ゴミ箱へ送れずに残したコピーの件数（Skipped にも含まれる）</summary>
    public int UntrashableCopies { get; internal set; }
    /// <summary>途中で外れたディスクの名前。残りは戻していない</summary>
    public string? LostVolume { get; internal set; }
}

/// <summary>1 回の振り分けの記録と、その取り消し</summary>
public sealed class Journal
{
    private readonly List<JournalAction> _actions = [];
    public IReadOnlyList<JournalAction> Actions => _actions;
    public void Add(JournalAction action) => _actions.Add(action);

    /// <summary>
    /// 操作を逆順に取り消す。
    /// 移動: 元の場所へ戻す（移動先に無い・元の場所に何かあるときは触らない）。
    /// コピー: ゴミ箱へ（元が無いか、どちらかが変わっていれば残す）。
    /// 作ったフォルダ: 空ならゴミ箱へ（中にファイルがあれば残す。formal/Imanage/Undo.lean の undoFixed）。
    /// </summary>
    /// <param name="trash">ゴミ箱へ送る処理。テストで差し替える</param>
    /// <param name="progress">1 件終えるたびに、終えた数と全体の数を伝える</param>
    public UndoResult ExecuteUndo(Action<string>? trash = null, IVolumeProbe? volumeProbe = null, Action<int, int>? progress = null)
    {
        trash ??= RecycleBin.Send;
        var result = new UndoResult();
        var kept = new List<string>();
        var volumes = Volumes(volumeProbe);
        var done = 0;
        foreach (var action in Enumerable.Reverse(_actions))
        {
            // 外れたまま進めると、戻っていない写真まで「取り消し済み」になる
            if (volumes.Lost(action.Paths) is { } name)
            {
                result.LostVolume = name;
                break;
            }
            switch (action)
            {
                case { Type: "move", Src: { } src, Dest: { } dest }:
                    if (UndoMove(src, dest, action.Origin)) result.Success++;
                    else result.Skipped++;
                    break;

                case { Type: "copy", Src: { } src, Dest: { } dest }:
                    if (!Path.Exists(dest)) result.Skipped++;
                    else if (!IsUntouchedCopy(action, src, dest)) result.KeptCopies++;
                    else if (TryTrash(trash, dest))
                    {
                        result.Success++;
                        result.TrashedCopies++;
                    }
                    else
                    {
                        result.Skipped++;
                        result.UntrashableCopies++;
                    }
                    break;

                case { Type: "mkdir", Path: { } path } when Directory.Exists(path):
                    if (EmptyFolders.IsEffectivelyEmpty(path)) TryTrash(trash, path);
                    else kept.Add(path);
                    break;
            }
            progress?.Invoke(++done, _actions.Count);
        }
        // 最後の 1 件の途中で外れた場合
        result.LostVolume ??= volumes.Lost(_actions.SelectMany(a => a.Paths));
        result.KeptDirectories = ReportableKept(kept);
        return result;
    }

    /// <summary>この操作で使ったディスクのうち、いま外れているか、別のディスクに替わっているもの。
    /// そのまま取り消すと、何も戻らないのに「取り消し済み」になる。</summary>
    public string? MissingVolume(IVolumeProbe? volumeProbe = null) =>
        Volumes(volumeProbe).Lost(_actions.SelectMany(a => a.Paths));

    private ConnectedVolumes Volumes(IVolumeProbe? probe) =>
        new(probe ?? WindowsVolumes.Shared, _actions.SelectMany(a => a.Paths), _actions.SelectMany(a => a.Volumes));

    private static bool UndoMove(string src, string dest, Origin? origin)
    {
        if (!Path.Exists(dest) || Path.Exists(src)) return false;
        try
        {
            Directory.CreateDirectory(Path.GetDirectoryName(src)!);
            if (!SafeFile.Move(dest, src)) return false;
            if (origin is { } o) SafeFile.RestoreTimes(src, o);
            return true;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            SafeFile.Warn?.Invoke($"元の場所へ戻せませんでした: {dest} — {e.Message}");
            return false;
        }
    }

    private static bool TryTrash(Action<string> trash, string path)
    {
        try
        {
            trash(path);
            return true;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            return false;
        }
    }

    /// <summary>元の写真が残っていて、元もコピーもコピーした直後のままか。確かめられなければ false（残す）</summary>
    private static bool IsUntouchedCopy(JournalAction action, string src, string dest) =>
        action is { Size: { } size, Modified: { } modified, SrcModified: { } srcModified }
        && SafeFile.StampOf(src) is { } from && SafeFile.StampOf(dest) is { } to
        && from.Matches(size, srcModified) && to.Matches(size, modified);

    /// <summary>残したフォルダのうち、ファイルが直接入っているもの。子を残した結果残っただけの親は除く</summary>
    private static List<string> ReportableKept(List<string> kept)
    {
        var set = kept.ToHashSet(StringComparer.OrdinalIgnoreCase);
        return kept.Where(p => EmptyFolders.MeaningfulEntries(p) is not { } entries || entries.Any(e => !set.Contains(e))).ToList();
    }
}
