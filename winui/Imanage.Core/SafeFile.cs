namespace Imanage.Core;

/// <summary>書き込み禁止などで元の場所から取り除けないため、移動しなかった</summary>
public sealed class SourceKeptException(string source) : IOException($"元の場所から取り除けないため、移動できません ({source})");

/// <summary>途中のファイルが残っていることを、場所とともに伝える</summary>
public sealed class LeftoverException(string leftAt, Exception inner) : IOException(inner.Message, inner)
{
    public string LeftAt { get; } = leftAt;
}

/// <summary>動かす前の大きさ・更新日時・作成日時（1970 年からのナノ秒。履歴の形式を Mac 版と揃える）</summary>
public readonly record struct Origin(long Size, long Modified, long Birth);

/// <summary>大きさと更新日時。コピーした後に編集されたかを、中身を読まずに見分ける。</summary>
public readonly record struct Stamp(long Size, long Modified)
{
    /// <summary>記録した値と同じか。ネットワーク上のディスクでは細かい桁が丸められるので 1 ミリ秒未満の差は同じとみなす。
    /// 別の形式のディスクを経由すると端数が切り捨てられる（ExFAT は 10 ミリ秒、FAT は 2 秒単位）ので、
    /// 切り捨てた値とちょうど一致するときも同じとみなす。</summary>
    public bool Matches(long size, long modified) =>
        Size == size && (Math.Abs(Modified - modified) < 1_000_000 || IsTruncated(Modified, modified));

    internal static bool IsTruncated(long value, long original) =>
        value == original - original % 10_000_000
        || value == original - original % 1_000_000_000
        || value == original - original % 2_000_000_000;
}

/// <summary>
/// 写真の移動とコピー。すべてここを通す。
/// 方針: 作成日時を変えない。既にあるファイルを上書きしない。完全に削除しない（片付けはゴミ箱）。
/// </summary>
public static class SafeFile
{
    /// <summary>異常を知らせる先（画面側でログにつなぐ）</summary>
    public static Action<string>? Warn { get; set; }

    // MARK: 移動

    /// <summary>作成日時を保って移動する。to に何かあれば何もせず false。失敗すれば例外。
    /// 同じボリュームの中では名前を変えるだけ。別のボリュームへは MoveViaPartial を使う。</summary>
    public static bool Move(string from, string to)
    {
        if (Path.Exists(to)) return false;
        var birth = BirthTime(from);
        switch (Native.Rename(from, to))
        {
            case 0:
                // NTFS は、直前に空いた名前へ置かれたファイルに前のファイルの作成日時を引き継がせる
                // （トンネリング）。同じボリュームの中でも必ず確かめて戻す
                KeepBirthTime(to, birth);
                return true;
            case Native.ErrorAlreadyExists or Native.ErrorFileExists:
                return false;
            case Native.ErrorNotSameDevice:
                return MoveViaPartial(from, to);
            case var error:
                throw Native.Error(error, from);
        }
    }

    /// <summary>仮の名前で移し切ってから、正式な名前に変える。途中でディスクが外れても、元の写真はそのまま残り、
    /// 移動先に正しい名前の壊れた写真（次の実行で「同名ファイルあり」とスキップされる）はできない。</summary>
    internal static bool MoveViaPartial(string from, string to)
    {
        var birth = BirthTime(from);
        var partial = PartialPath(to);
        try
        {
            Native.MoveAcrossVolumes(from, partial);
            // 書き込み禁止のカードなどでは、元を消せないまま「成功」が返る。移動できたことにしない
            if (File.Exists(from)) throw new SourceKeptException(from);
        }
        catch (Exception e)
        {
            throw Discarded(partial, e);
        }
        KeepBirthTime(partial, birth);
        // ここから先は、写真は仮の名前の 1 つだけ。名前を変えられなければ必ず元の場所へ戻す
        var error = Native.Rename(partial, to);
        if (error == 0)
        {
            KeepBirthTime(to, birth);
            return true;
        }
        PutBack(partial, from, birth);
        return error is Native.ErrorAlreadyExists or Native.ErrorFileExists ? false : throw Native.Error(error, to);
    }

    private static void PutBack(string partial, string from, DateTime? birth)
    {
        var back = Path.Combine(Path.GetDirectoryName(from)!, Path.GetFileName(partial));
        try
        {
            Native.MoveAcrossVolumes(partial, back);
            var error = Native.Rename(back, from);
            if (error != 0) throw Native.Error(error, from);
            KeepBirthTime(from, birth);
        }
        catch (Exception e)
        {
            var left = File.Exists(partial) ? partial : back;
            Warn?.Invoke($"移動の途中の写真を元の場所へ戻せませんでした: {left} — {e.Message}");
            throw new LeftoverException(left, e);
        }
    }

    // MARK: コピー

    /// <summary>作成日時も揃えてコピーする。元のファイルには触れない。to に何かあれば何もせず false。
    /// 仮の名前で書き切ってから正式な名前に変えるので、途中で落ちても壊れた写真が正しい名前で残らない。</summary>
    public static bool Copy(string from, string to)
    {
        if (Path.Exists(to)) return false;
        // リンクはそのまま写さず、リンク先の写真の中身をコピーする
        var original = LinkTarget(from) ?? from;
        var birth = BirthTime(original) ?? throw new FileNotFoundException($"ファイルがありません ({from})", from);
        var partial = PartialPath(to);
        try
        {
            File.Copy(original, partial, overwrite: false);
            KeepBirthTime(partial, birth);
            var error = Native.Rename(partial, to);
            if (error == 0)
            {
                KeepBirthTime(to, birth);
                return true;
            }
            if (error is not (Native.ErrorAlreadyExists or Native.ErrorFileExists)) throw Native.Error(error, to);
        }
        catch (Exception e)
        {
            throw Discarded(partial, e);
        }
        return Discard(partial) ? false : throw new LeftoverException(partial, new IOException("同名のファイルがあります"));
    }

    // MARK: 日時

    /// <summary>1970 年からのナノ秒</summary>
    internal static long Nanoseconds(DateTime utc) => (utc.Ticks - DateTime.UnixEpoch.Ticks) * 100;
    internal static DateTime FromNanoseconds(long ns) => DateTime.UnixEpoch.AddTicks(ns / 100);

    public static DateTime? BirthTime(string path) => new FileInfo(path) is { Exists: true } f ? f.CreationTimeUtc : null;

    /// <summary>ふつうのファイルでないもの（リンクなど）は null</summary>
    public static Origin? OriginOf(string path) =>
        new FileInfo(path) is { Exists: true } f && LinkTarget(path) is null
            ? new(f.Length, Nanoseconds(f.LastWriteTimeUtc), Nanoseconds(f.CreationTimeUtc)) : null;

    public static Stamp? StampOf(string path) =>
        new FileInfo(LinkTarget(path) ?? path) is { Exists: true } f ? new(f.Length, Nanoseconds(f.LastWriteTimeUtc)) : null;

    private static void KeepBirthTime(string path, DateTime? birth)
    {
        if (birth is not { } b) return;
        try
        {
            if (BirthTime(path) == b) return;
            File.SetCreationTimeUtc(path, b);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or ArgumentException)
        {
            // 移動そのものは済んでいるので続けるが、「作成日時を変えない」方針が破れたので必ず知らせる
            Warn?.Invoke($"作成日時を復元できませんでした: {path} — {e.Message}");
        }
    }

    /// <summary>元の場所へ戻した写真の日時を、動かす前の値に揃える（ExFAT などで切り捨てられた端数を戻す）。
    /// 移動した後に編集された写真の更新日時は変えない。</summary>
    internal static void RestoreTimes(string path, Origin origin)
    {
        if (OriginOf(path) is not { } now || now == origin) return;
        var untouched = new Stamp(now.Size, now.Modified).Matches(origin.Size, origin.Modified);
        try
        {
            if (untouched && now.Modified != origin.Modified) File.SetLastWriteTimeUtc(path, FromNanoseconds(origin.Modified));
            if (now.Birth != origin.Birth && (untouched || Stamp.IsTruncated(now.Birth, origin.Birth)))
                File.SetCreationTimeUtc(path, FromNanoseconds(origin.Birth));
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or ArgumentException)
        {
            Warn?.Invoke($"日時を元と揃えられませんでした: {path} — {e.Message}");
        }
    }

    // MARK: 内部

    /// <summary>リンクなら最後のリンク先。リンクでなければ null</summary>
    private static string? LinkTarget(string path)
    {
        var info = new FileInfo(path);
        // OneDrive のファイルも ReparsePoint を持つことがあるが、リンクではないので ResolveLinkTarget は null を返す
        return info.Exists && info.Attributes.HasFlag(FileAttributes.ReparsePoint)
            ? info.ResolveLinkTarget(returnFinalTarget: true)?.FullName : null;
    }

    private static string PartialPath(string to) =>
        Path.Combine(Path.GetDirectoryName(to)!, $".imanage-{Guid.NewGuid():D}.partial");

    /// <summary>書きかけを片付け、投げるべき例外を返す。片付けられなければ、残っている場所を伝える</summary>
    private static Exception Discarded(string partial, Exception cause) =>
        Discard(partial) ? cause : new LeftoverException(partial, cause);

    /// <summary>書きかけをゴミ箱へ送る。ゴミ箱の無い場所では、消さずに残す</summary>
    private static bool Discard(string partial)
    {
        if (!File.Exists(partial)) return true;
        try
        {
            RecycleBin.Send(partial);
            return true;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            Warn?.Invoke($"書きかけのファイルが残っています: {partial} — {e.Message}");
            return false;
        }
    }
}
