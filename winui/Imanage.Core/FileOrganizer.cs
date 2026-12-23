using System.Runtime.InteropServices;

namespace Imanage.Core;

public sealed class FileOrganizer(TransferMode mode = TransferMode.Move, IVolumeProbe? volumeProbe = null)
{
    private readonly IVolumeProbe _probe = volumeProbe ?? WindowsVolumes.Shared;

    /// <summary>計画を実行する。</summary>
    /// <param name="record">行った操作を 1 件ずつ、その場でファイルへ書く（JournalFile.Append）。
    /// 例外を出したら、それ以上は進めない（取り消せない移動を増やさないため）</param>
    /// <param name="shouldStop">1 件ごとに、始める前に尋ねる。処理中の 1 件は最後まで終える</param>
    /// <param name="progress">完了数と総数</param>
    public (OrganizeResult Result, Journal Journal) Execute(
        OrganizePlan plan, Action<JournalAction>? record = null, Func<bool>? shouldStop = null, Action<int, int>? progress = null)
    {
        var result = new OrganizeResult();
        var journal = new Journal();
        var steps = plan.Sections.SelectMany(s => s.Moves.Select(m => (s.DestRoot, Move: m))).ToList();
        var volumes = new ConnectedVolumes(_probe, steps.SelectMany(s => new[] { s.DestRoot, s.Move.Source }), []);

        // 書けなければ false
        bool Record(JournalAction action)
        {
            journal.Add(action);
            try
            {
                record?.Invoke(action);
                return true;
            }
            catch (Exception e)
            {
                result.Errors.Add(new(OrganizeErrorKind.JournalUnwritable, null, Reason(e)));
                return false;
            }
        }

        for (var i = 0; i < steps.Count; i++)
        {
            var (destRoot, move) = steps[i];
            if (shouldStop?.Invoke() == true)
            {
                result.StoppedAfter = i;
                break;
            }
            // ディスクが外れたら、残りも失敗するだけなので、そこで止める
            bool VolumeIsGone()
            {
                if (volumes.Lost(move.Source, destRoot) is not { } name) return false;
                result.LostVolume = name;
                result.StoppedAfter = i;
                return true;
            }
            if (VolumeIsGone()) break;

            var destDir = Path.GetDirectoryName(move.Destination)!;
            // 作るフォルダを親→子の順にすべて記録する。取り消しは逆順なので、空になった階層から順に片付く
            var newDirs = UncreatedAncestors(destDir, destRoot);
            try
            {
                Directory.CreateDirectory(destDir);
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException)
            {
                if (VolumeIsGone()) break;
                result.Errors.Add(new(OrganizeErrorKind.CreateDirectory, move.Source, Reason(e)));
                progress?.Invoke(i + 1, steps.Count);
                continue;
            }
            if (!newDirs.All(d => Record(JournalAction.Mkdir(d, volumes.SerialsOf(d))))) break;

            // 動かした後では分からないので、先に調べる
            var origin = mode == TransferMode.Move ? SafeFile.OriginOf(move.Source) : null;
            bool moved;
            try
            {
                moved = mode == TransferMode.Move
                    ? SafeFile.Move(move.Source, move.Destination)
                    : SafeFile.Copy(move.Source, move.Destination);
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException)
            {
                if (e is not LeftoverException && VolumeIsGone()) break;
                result.Errors.Add(new(e is SourceKeptException ? OrganizeErrorKind.SourceKept : OrganizeErrorKind.Transfer,
                    move.Source, Reason(e), (e as LeftoverException)?.LeftAt));
                progress?.Invoke(i + 1, steps.Count);
                if (IsOutOfSpace(e))
                {
                    result.RanOutOfSpace = true;
                    break;
                }
                continue;
            }
            if (moved)
            {
                result.MovedCount++;
                var serials = volumes.SerialsOf(move.Source, move.Destination);
                if (!Record(mode == TransferMode.Move
                    ? JournalAction.Move(move.Source, move.Destination, origin, serials)
                    : JournalAction.Copy(move.Source, move.Destination, destRoot, serials)))
                {
                    progress?.Invoke(i + 1, steps.Count);
                    break;
                }
            }
            else result.SkippedExisting.Add(move.Source);
            progress?.Invoke(i + 1, steps.Count);
        }
        return (result, journal);
    }

    /// <summary>Windows のエラーなら、Windows の表示言語の文にする（.NET の文は常に英語）</summary>
    private static string Reason(Exception e) =>
        e is LeftoverException { InnerException: { } inner } ? Reason(inner)
        : (e.HResult & 0xFFFF0000) == 0x80070000 ? Marshal.GetPInvokeErrorMessage(e.HResult & 0xFFFF).Trim()
        : e.Message;

    private static bool IsOutOfSpace(Exception? e) =>
        e is not null && ((e.HResult & 0xFFFF) is Native.ErrorDiskFull or Native.ErrorHandleDiskFull && e is IOException
            || IsOutOfSpace(e.InnerException));

    /// <summary>directory から root まで遡り、まだ無いフォルダを親→子の順で返す。root の外へは遡らない</summary>
    private static List<string> UncreatedAncestors(string directory, string root)
    {
        var missing = new List<string>();
        var rootPath = Path.TrimEndingDirectorySeparator(Path.GetFullPath(root));
        for (var current = Path.GetFullPath(directory); !Path.Exists(current);)
        {
            missing.Add(current);
            if (current.Equals(rootPath, StringComparison.OrdinalIgnoreCase)
                || Path.GetDirectoryName(current) is not { } parent) break;
            current = parent;
        }
        missing.Reverse();
        return missing;
    }
}
