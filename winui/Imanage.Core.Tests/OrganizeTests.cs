using Imanage.Core;

namespace Imanage.Core.Tests;

/// <summary>振り分け（移動とコピー）と、その取り消し</summary>
public class OrganizeTests : TempFolderTest
{
    private static readonly DateTime Born = new DateTime(2017, 7, 14, 2, 40, 0, DateTimeKind.Utc).AddTicks(1234567);
    private string Src => At("S/a.jpg");
    private string Dest => At("D/SONY/jpg/a.jpg");
    private OrganizePlan Plan => new(At("D"), [new(Src, Dest, FileCategory.Jpg, "SONY/jpg")]);

    private (OrganizeResult Result, Journal Journal) Run(TransferMode mode, OrganizePlan? plan = null) => new FileOrganizer(mode).Execute(plan ?? Plan);

    private string Photo(string rel = "S/a.jpg", string text = "photo")
    {
        var path = Write(rel, text);
        File.SetCreationTimeUtc(path, Born);
        return path;
    }

    [Theory, InlineData(TransferMode.Move), InlineData(TransferMode.Copy)]
    public void 日時を保って振り分け_取り消すと元に戻る(TransferMode mode)
    {
        Photo();
        var before = SafeFile.OriginOf(Src);
        for (var i = 0; i < 3; i++)
        {
            var (result, journal) = Run(mode);
            Assert.Equal((1, 0), (result.MovedCount, result.Errors.Count));
            Assert.Equal(before, SafeFile.OriginOf(Dest));
            Assert.Equal(mode == TransferMode.Copy ? before : null, SafeFile.OriginOf(Src));
            Assert.Equal(["mkdir", "mkdir", "mkdir", mode == TransferMode.Copy ? "copy" : "move"], journal.Actions.Select(a => a.Type));
            var undone = journal.ExecuteUndo(FakeTrash);
            Assert.Equal((1, mode == TransferMode.Copy ? 1 : 0), (undone.Success, undone.TrashedCopies));
            Assert.Equal(before, SafeFile.OriginOf(Src));
            Assert.False(Directory.Exists(At("D")));
        }
        Assert.True(NoLeftovers);
    }

    [Fact]
    public void 直前に空いた名前へ移しても前のファイルの作成日時にならない()
    {
        Photo();
        var old = Write("D/SONY/jpg/a.jpg", "old");
        File.SetCreationTimeUtc(old, new(2001, 1, 1, 0, 0, 0, DateTimeKind.Utc));
        File.Move(old, At("elsewhere.jpg"));
        Run(TransferMode.Move);
        Assert.Equal(Born, SafeFile.BirthTime(Dest));
    }

    [Theory, InlineData(TransferMode.Move), InlineData(TransferMode.Copy)]
    public void 同名ファイルは上書きしない(TransferMode mode)
    {
        Photo(text: "new");
        Write("D/sony/JPG/A.JPG", "old");
        var (result, journal) = Run(mode);
        Assert.Equal((0, 1, 0), (result.MovedCount, result.SkippedExisting.Count, journal.Actions.Count));
        Assert.Equal(("old", "new"), (Text(Dest), Text(Src)));
        Assert.True(NoLeftovers);
    }

    [Theory, InlineData(TransferMode.Move), InlineData(TransferMode.Copy)]
    public void 読み取り専用の写真も印を保って振り分ける(TransferMode mode)
    {
        Photo();
        File.SetAttributes(Src, FileAttributes.ReadOnly);
        var (result, journal) = Run(mode);
        Assert.Equal(1, result.MovedCount);
        Assert.True(File.GetAttributes(Dest).HasFlag(FileAttributes.ReadOnly));
        Assert.Equal(Born, SafeFile.BirthTime(Dest));
        Assert.Equal(1, journal.ExecuteUndo(FakeTrash).Success);
        Assert.True(File.GetAttributes(Src).HasFlag(FileAttributes.ReadOnly));
    }

    [Theory, InlineData(TransferMode.Move), InlineData(TransferMode.Copy)]
    public void 無くなった写真は失敗として知らせる(TransferMode mode)
    {
        var (result, journal) = Run(mode);
        Assert.Equal((OrganizeErrorKind.Transfer, Src), (result.Errors.Single().Kind, result.Errors[0].File));
        Assert.All(journal.Actions, a => Assert.Equal("mkdir", a.Type));
        Assert.True(NoLeftovers);
    }

    [Fact]
    public void 使用中の写真は動かさず元のまま残す()
    {
        Photo();
        using (new FileStream(Src, FileMode.Open, FileAccess.Read, FileShare.Read))
            Assert.Single(Run(TransferMode.Move).Result.Errors);
        Assert.Equal("photo", Text(Src));
        Assert.False(File.Exists(Dest));
    }

    [Fact]
    public void 長いパスでも振り分けと取り消しができる()
    {
        Photo();
        var deep = string.Join('/', Enumerable.Repeat(new string('x', 60), 6));
        var plan = new OrganizePlan(At("D"), [new(Src, At("D", deep, "a.jpg"), FileCategory.Jpg, deep)]);
        var (result, journal) = Run(TransferMode.Move, plan);
        Assert.Equal(1, result.MovedCount);
        Assert.Equal(1, journal.ExecuteUndo(FakeTrash).Success);
        Assert.Equal("photo", Text(Src));
    }

    [Fact]
    public void 元が無いか内容が変わったコピーは残す()
    {
        Photo();
        var journal = Run(TransferMode.Copy).Journal;
        File.Move(Src, Src + ".gone");
        Assert.Equal(1, journal.ExecuteUndo(FakeTrash).KeptCopies);
        File.Move(Src + ".gone", Src);
        Thread.Sleep(10);
        File.WriteAllText(Src, "PHOTO"); // 大きさは同じ
        Assert.Equal(1, journal.ExecuteUndo(FakeTrash).KeptCopies);
        Assert.Equal("photo", Text(Dest));

        // 大きさなどの記録が無いコピーも残す
        var unknown = new Journal();
        unknown.Add(new() { Type = "copy", Src = Src, Dest = Dest });
        Assert.Equal(1, unknown.ExecuteUndo(FakeTrash).KeptCopies);
    }

    [Fact]
    public void ゴミ箱へ送れないコピーは残して数える()
    {
        Photo();
        var undone = Run(TransferMode.Copy).Journal.ExecuteUndo(_ => throw new RecycleException("無い"));
        Assert.Equal((0, 1, 1), (undone.Success, undone.Skipped, undone.UntrashableCopies));
        Assert.Equal("photo", Text(Dest));
    }

    [Theory, InlineData(10_000_000), InlineData(1_000_000_000), InlineData(2_000_000_000)]
    public void 日時の端数が落ちるディスクを経由しても戻せる(long unit)
    {
        Photo();
        var before = SafeFile.OriginOf(Src)!.Value;
        var journal = Run(TransferMode.Move).Journal;
        File.SetLastWriteTimeUtc(Dest, SafeFile.FromNanoseconds(before.Modified - before.Modified % unit));
        File.SetCreationTimeUtc(Dest, SafeFile.FromNanoseconds(before.Birth - before.Birth % unit));
        Assert.Equal(1, journal.ExecuteUndo(FakeTrash).Success);
        Assert.Equal(before, SafeFile.OriginOf(Src));
    }

    [Fact]
    public void 移動の後に編集した写真の更新日時は変えない()
    {
        Photo();
        var journal = Run(TransferMode.Move).Journal;
        File.AppendAllText(Dest, "!");
        var edited = SafeFile.OriginOf(Dest);
        journal.ExecuteUndo(FakeTrash);
        Assert.Equal(edited, SafeFile.OriginOf(Src));
    }

    // MARK: 別のディスクへの移動（仮の名前を経る）

    [Fact]
    public void 仮の名前を経ても日時が変わらない()
    {
        Photo();
        Directory.CreateDirectory(Path.GetDirectoryName(Dest)!);
        var before = SafeFile.OriginOf(Src);
        Assert.True(SafeFile.MoveViaPartial(Src, Dest));
        Assert.Equal((before, null), (SafeFile.OriginOf(Dest), Text(Src)));
        Assert.True(NoLeftovers);
    }

    [Fact]
    public void 移す間に同名ファイルができたら元へ戻す()
    {
        Photo();
        Write("D/SONY/jpg/a.jpg", "other");
        var before = SafeFile.OriginOf(Src);
        Assert.False(SafeFile.MoveViaPartial(Src, Dest));
        Assert.Equal((before, "other"), (SafeFile.OriginOf(Src), Text(Dest)));
        Assert.True(NoLeftovers);
    }

    [Fact]
    public void 移せなければ元のまま残す()
    {
        Photo();
        Assert.ThrowsAny<IOException>(() => SafeFile.MoveViaPartial(Src, Dest)); // 移動先のフォルダが無い
        Assert.Equal("photo", Text(Src));
    }

    // MARK: 途中で止める・ディスクが外れる・記録できない

    /// <summary>2 つの出力先に 3 件と 2 件</summary>
    private OrganizePlan FivePhotos() => new(new[] { ("D1", 0, 3), ("D2", 3, 2) }.Select(s => new PlanSection(At(s.Item1),
        Enumerable.Range(s.Item2, s.Item3).Select(i =>
            new PlannedMove(Photo($"S/{i}.jpg", $"photo{i}"), At(s.Item1, $"dir{i}", $"{i}.jpg"), FileCategory.Jpg, $"dir{i}")).ToList())).ToList(), []);

    public static IEnumerable<object[]> StopPoints() =>
        from mode in Enum.GetValues<TransferMode>() from at in Enumerable.Range(0, 6) select new object[] { mode, at };

    [Theory, MemberData(nameof(StopPoints))]
    public void 途中で止めると残りに触れず_済んだ分は取り消せる(TransferMode mode, int stopAt)
    {
        var plan = FivePhotos();
        var (asked, recorded) = (0, 0);
        var (result, journal) = new FileOrganizer(mode).Execute(plan, _ => recorded++, () => asked++ == stopAt);
        Assert.Equal((stopAt < 5 ? stopAt : (int?)null, stopAt, 0), (result.StoppedAfter, result.MovedCount, result.Errors.Count));
        Assert.Equal(journal.Actions.Count, recorded);
        foreach (var (move, i) in plan.Moves.Select((m, i) => (m, i)))
        {
            Assert.Equal(i < stopAt ? $"photo{i}" : null, Text(move.Destination));
            Assert.Equal(mode == TransferMode.Move && i < stopAt ? null : $"photo{i}", Text(move.Source));
            Assert.Equal(i < stopAt, Directory.Exists(Path.GetDirectoryName(move.Destination)));
        }
        Assert.Equal(plan.Moves.Take(stopAt), plan.Prefix(stopAt).Moves);
        journal.ExecuteUndo(FakeTrash);
        Assert.All(plan.Moves.Select((m, i) => (m, i)), x => Assert.Equal($"photo{x.i}", Text(x.m.Source)));
        Assert.False(Directory.Exists(At("D1")) || Directory.Exists(At("D2")));
    }

    [Fact]
    public void 記録を書けなくなったらそれ以上移動しない()
    {
        var plan = FivePhotos();
        var moves = 0;
        var (result, _) = new FileOrganizer().Execute(plan, a =>
        {
            if (a.Type == "move" && moves++ == 1) throw new IOException("容量不足");
        });
        Assert.Equal((2, OrganizeErrorKind.JournalUnwritable), (result.MovedCount, result.Errors.Single().Kind));
        Assert.Equal("photo2", Text(At("S/2.jpg")));
    }

    [Theory, InlineData(TransferMode.Move), InlineData(TransferMode.Copy)]
    public void ディスクが外れたら残りに触れずに止め_つなぎ直せば戻せる(TransferMode mode)
    {
        var volumes = new FakeVolumes(At("Volumes"));
        var plan = new OrganizePlan(At("D"), Enumerable.Range(0, 4).Select(i =>
            new PlannedMove(Photo($"Volumes/E/{i}.jpg", $"photo{i}"), At($"D/x/{i}.jpg"), FileCategory.Jpg, "x")).ToList());
        var asked = 0;
        var (result, journal) = new FileOrganizer(mode, volumes).Execute(plan, shouldStop: () =>
        {
            if (asked++ == 2) Directory.Move(At("Volumes/E"), At("Volumes/gone"));
            return false;
        });
        Assert.Equal(("E", 2, 2, 0), (result.LostVolume, result.StoppedAfter, result.MovedCount, result.Errors.Count));
        Assert.Equal("E", journal.MissingVolume(volumes));

        // 別のディスクが同じ名前（ドライブ文字）でつながっても、取り消しを始めない
        Directory.CreateDirectory(At("Volumes/E"));
        volumes.Serials["E"] = 2;
        Assert.Equal("E", journal.MissingVolume(volumes));
        Assert.Equal(("E", 0), (journal.ExecuteUndo(FakeTrash, volumes) is var u ? u.LostVolume : null, Directory.GetFiles(At("Volumes/E")).Length));

        FakeTrash(At("Volumes/E"));
        Directory.Move(At("Volumes/gone"), At("Volumes/E"));
        volumes.Serials["E"] = 1;
        Assert.Null(journal.MissingVolume(volumes));
        Assert.Equal(2, journal.ExecuteUndo(FakeTrash, volumes).Success);
        Assert.All(plan.Moves.Select((m, i) => (m, i)), x => Assert.Equal($"photo{x.i}", Text(x.m.Source)));
    }

    [Fact]
    public void 空き容量が足りるときと足りないとき()
    {
        Photo();
        Assert.Null(CopySpace.Check(Plan));
        var free = new DriveInfo(Root).AvailableFreeSpace;
        var huge = At("S/huge.jpg");
        using (var s = new FileStream(huge, FileMode.Create))
            Assert.True(FsUtil.MakeSparse(s) && SetLength(s, free + (1L << 36)));
        var shortage = CopySpace.Check(new(At("D"), [new(huge, At("D/huge.jpg"), FileCategory.Jpg, "")]));
        Assert.True(shortage!.Needed > shortage.Available);
        using (var s = new FileStream(huge, FileMode.Open)) s.SetLength(0);

        static bool SetLength(FileStream s, long n) { s.SetLength(n); return true; }
    }
}
