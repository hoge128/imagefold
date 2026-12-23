using Imanage.Core;

namespace Imanage.Model;

/// <summary>振り分けと取り消しの結果を 1 行で伝える文</summary>
public static class ResultMessage
{
    public static string Organized(Texts t, OrganizeResult result, TransferMode mode, int total, int removedDirs, int leftBehind)
    {
        var copy = mode == TransferMode.Copy;
        var parts = new List<string> { t.Format(copy ? "ResultCopied" : "ResultMoved", result.MovedCount) };
        if (result.StoppedAfter is { } done)
            parts.Add(result.LostVolume is { } volume
                ? t.Format("ResultLostVolume", volume, total - done)
                : t.Format("ResultStopped", total - done));
        if (result.RanOutOfSpace) parts.Add(t["ResultOutOfSpace"]);
        if (result.SkippedExisting.Count > 0)
            parts.Add(t.Format(copy ? "ResultSkippedCopy" : "ResultSkippedMove", result.SkippedExisting.Count));
        if (removedDirs > 0) parts.Add(t.Format("ResultEmptyFolders", removedDirs));
        if (leftBehind > 0) parts.Add(t.Format("ResultLeftBehind", leftBehind));
        if (result.Errors.Count > 0) parts.Add(t.Format("ResultErrors", result.Errors.Count));
        return string.Join(" / ", parts);
    }

    public static string Undone(Texts t, UndoResult result)
    {
        // ゴミ箱へ入れられなかったコピーは Skipped にも数えられているので、二重に伝えない
        var skipped = result.Skipped - result.UntrashableCopies;
        var parts = new List<string>
        {
            result.TrashedCopies > 0 ? t.Format("UndoneCopies", result.TrashedCopies) : t.Format("UndoneMoves", result.Success),
        };
        if (result.KeptCopies > 0) parts.Add(t.Format("UndoKeptCopies", result.KeptCopies));
        if (skipped > 0) parts.Add(t.Format("UndoSkipped", skipped));
        if (result.UntrashableCopies > 0) parts.Add(t.Format("UndoUntrashable", result.UntrashableCopies));
        if (result.KeptDirectories is [var only]) parts.Add(t.Format("UndoKeptFolder", Path.GetFileName(only)));
        else if (result.KeptDirectories.Count > 1) parts.Add(t.Format("UndoKeptFolders", result.KeptDirectories.Count));
        if (result.LostVolume is { } volume) parts.Add(t.Format("UndoLostVolume", volume));
        return string.Join(" / ", parts);
    }
}
