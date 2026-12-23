using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using System.Text.RegularExpressions;
using Imanage.Core;

namespace Imanage.Core.Tests;

public class UndoFolderTests : TempFolderTest
{
    /// <summary>S/a.jpg を D/SONY/20260601/jpg へ振り分けた後の記録</summary>
    private Journal Organize()
    {
        Write("S/a.jpg", "1");
        Directory.CreateDirectory(At("D"));
        return new FileOrganizer().Execute(new(At("D"), [new(At("S/a.jpg"), At("D/SONY/20260601/jpg/a.jpg"), FileCategory.Jpg, "")])).Journal;
    }

    [Fact]
    public void 作ったフォルダだけをゴミ箱へ送る()
    {
        var r = Organize().ExecuteUndo(FakeTrash);
        Assert.Equal((1, 0, 3), (r.Success, r.KeptDirectories.Count, TrashCount));
        Assert.True(Directory.Exists(At("D")));
    }

    [Fact]
    public void 進み具合を1件ごとに伝える()
    {
        var seen = new List<(int, int)>();
        Organize().ExecuteUndo(FakeTrash, progress: (done, total) => seen.Add((done, total)));
        Assert.Equal([(1, 4), (2, 4), (3, 4), (4, 4)], seen); // フォルダ 3 つと写真 1 枚
    }

    [Fact]
    public void 後から入れた写真のあるフォルダは残し_直接入っているものだけ知らせる()
    {
        var j = Organize();
        Write("D/SONY/20260601/jpg/b.jpg", "2");
        Write("D/SONY/memo.txt");
        var r = j.ExecuteUndo(FakeTrash);
        Assert.Equal([At("D/SONY/20260601/jpg"), At("D/SONY")], r.KeptDirectories);
        Assert.Equal(("2", 0), (Text(At("D/SONY/20260601/jpg/b.jpg")), TrashCount));
    }

    [Fact]
    public void OSが作るファイルだけなら空とみなす()
    {
        var j = Organize();
        Write("D/SONY/20260601/jpg/Thumbs.db");
        Assert.Empty(j.ExecuteUndo(FakeTrash).KeptDirectories);
        Assert.False(Directory.Exists(At("D/SONY")));
    }

    [Fact]
    public void 元の場所に同名ファイルがあれば戻さない()
    {
        var j = Organize();
        Write("S/a.jpg", "other");
        var r = j.ExecuteUndo(FakeTrash);
        Assert.Equal((0, 1, 1), (r.Success, r.Skipped, r.KeptDirectories.Count));
        Assert.Equal(("other", "1"), (Text(At("S/a.jpg")), Text(At("D/SONY/20260601/jpg/a.jpg"))));
    }
}

public class EmptyFolderTests : TempFolderTest
{
    [Fact]
    public void 空フォルダだけをゴミ箱へ送り_触ってはいけないものは残す()
    {
        foreach (var d in new[] { "a/b", "P.photoslibrary/database", "project/.git/refs/tags", ".hidden", "Empty.lrdata", "hiddenAttr/x", "special" })
            Directory.CreateDirectory(At("drop", d));
        Write("drop/c/photo.jpg");
        Write("drop/d/desktop.ini");
        new DirectoryInfo(At("drop/hiddenAttr")).Attributes |= FileAttributes.Hidden;
        new DirectoryInfo(At("drop/special")).Attributes |= FileAttributes.ReadOnly; // 「ピクチャ」などに付く印
        Directory.CreateDirectory(At("outside/empty"));
        Assert.True(MakeJunction(At("drop/link"), At("outside")));

        Assert.Equal(3, EmptyFolders.Cleanup([At("drop")], FakeTrash)); // a/b、a、d
        Assert.Equal([".hidden", "Empty.lrdata", "P.photoslibrary", "c", "hiddenAttr", "link", "project", "special"],
            Directory.GetDirectories(At("drop")).Select(Path.GetFileName).Order(StringComparer.Ordinal));
        Assert.True(Directory.Exists(At("project/.git/refs/tags".Insert(0, "drop/"))));
        Assert.True(Directory.Exists(At("outside/empty")));
        Assert.Empty(InputCollector.CollectFiles([At("drop/link")]).Except([]));
    }

    private static bool MakeJunction(string link, string target)
    {
        using var p = System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo("cmd.exe")
        { ArgumentList = { "/c", "mklink", "/J", link, target }, RedirectStandardOutput = true })!;
        p.WaitForExit();
        return p.ExitCode == 0;
    }
}

public class JournalFileTests : TempFolderTest
{
    private JournalFile Log => new(At("state/operations.jsonl"));
    private static JournalAction Move(int i) => JournalAction.Move($@"C:\s\{i}.jpg", $@"C:\d\{i}.jpg");

    [Fact]
    public void 取り消すのは未取り消しのうち最新の操作()
    {
        var a = Log.Begin();
        Log.Append(a, Move(1));
        var b = Log.Begin();
        Log.Append(b, Move(2));
        Log.Begin(); // 何も記録していない操作は飛ばす
        Assert.Equal(b, Log.LatestLive()!.Id);
        Log.MarkUndone(b);
        Assert.Equal(a, Log.LatestLive()!.Id);
        Log.MarkUndone(a);
        Assert.Null(Log.LatestLive());
    }

    [Fact]
    public void 書きかけの行の後に始めた操作も失われない()
    {
        var a = Log.Begin();
        Log.Append(a, Move(1));
        File.AppendAllText(Log.FilePath, """{"t":"action","op":"""); // 落ちて途中で切れた行
        Assert.Single(Log.LatestLive()!.Journal.Actions);
        var b = Log.Begin();
        Log.Append(b, Move(2));
        Assert.Equal(b, Log.LatestLive()!.Id);
    }

    [Fact]
    public void すべての項目が往復する()
    {
        var volumes = new Dictionary<string, uint> { [@"E:\"] = 0xFFFFFFFF };
        var move = JournalAction.Move(@"E:\写真 ★\a.jpg", @"C:\d\a.jpg", new Origin(1, 2, -3), volumes);
        var id = Log.Begin();
        Log.Append(id, move);
        Log.Append(id, JournalAction.Mkdir(@"C:\d"));
        var read = Log.LatestLive()!.Journal.Actions;
        Assert.Equal(move with { Volumes = read[0].Volumes }, read[0]);
        Assert.Equal(volumes, read[0].Volumes);
        Assert.Equal(("mkdir", @"C:\d"), (read[1].Type, read[1].Path));
    }

    [Fact]
    public void 多くなったら古いものから整理する()
    {
        var ids = Enumerable.Range(0, JournalFile.KeepOperations + 5).Select(i =>
        {
            var id = Log.Begin();
            Log.Append(id, Move(i));
            return id;
        }).ToList();
        var ops = Log.Operations();
        Assert.Equal(JournalFile.KeepOperations + 1, ops.Count);
        Assert.Equal(ids.TakeLast(ops.Count), ops.Select(o => o.Id));
    }

    [Fact]
    public void 書けなければ例外()
    {
        Log.Begin();
        using var hold = new FileStream(Log.FilePath, FileMode.Open, FileAccess.Read, FileShare.Read);
        Assert.ThrowsAny<IOException>(() => Log.Begin());
    }
}

public partial class PolicyTests
{
    /// <summary>方針（CLAUDE.md）: 完全な削除をしない。ファイルの移動は SafeFile を通す</summary>
    [Fact]
    public void 完全に削除する命令を使っていない()
    {
        var core = Path.Combine(Path.GetDirectoryName(ThisFile())!, "..", "Imanage.Core");
        var sources = Directory.GetFiles(core, "*.cs").ToList();
        Assert.True(sources.Count > 10);
        var found = sources.SelectMany(f => File.ReadLines(f).Where(l => Forbidden().IsMatch(l)).Select(l => $"{Path.GetFileName(f)}: {l.Trim()}"));
        // 履歴ファイルの整理だけは、書き終えた新しい履歴で置き換える（写真ではない）
        Assert.Equal(["JournalFile.cs: File.Move(next, FilePath, overwrite: true);"], found);
    }

    [GeneratedRegex(@"\bFile\.(Delete|Move|Replace)\(|Directory\.(Delete|Move)\(|\.Delete\(|\.MoveTo\(|DeleteOnClose|overwrite: true|DeleteFile|RemoveDirectory")]
    private static partial Regex Forbidden();

    private static string ThisFile([CallerFilePath] string path = "") => path;
}

internal static partial class FsUtil
{
    /// <summary>中身を実際には置かない大きなファイルにする</summary>
    internal static bool MakeSparse(FileStream s) => DeviceIoControl(s.SafeFileHandle, 0x000900C4, 0, 0, 0, 0, out _, 0);

    [LibraryImport("kernel32.dll", SetLastError = true)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool DeviceIoControl(SafeHandle h, uint code, nint i, uint il, nint o, uint ol, out uint n, nint ov);
}
