using Imanage.Core;

namespace Imanage.Core.Tests;

public class PlanTests : TempFolderTest
{
    private static ScanResult Scan(ExifFields exif, params string[] paths) =>
        new(paths.Select(p => new ScannedFile(p, exif, FileCategory.Jpg, "jpg")).ToList(), []);
    private static readonly ExifFields Sony = new() { Maker = "SONY" };
    private static PathCalculator Calc(params string[] hierarchy) => new(new() { Hierarchy = hierarchy });

    [Fact]
    public void それぞれ自分の出力先に入る()
    {
        var plan = Calc("maker").BuildPlan((Scan(Sony, @"C:\x\small\a.jpg"), @"C:\x\small"), (Scan(Sony, @"C:\x\big\b.jpg", @"C:\x\big\c.jpg"), @"C:\x\big"));
        Assert.Equal([@"C:\x\small\SONY\a.jpg", @"C:\x\big\SONY\b.jpg", @"C:\x\big\SONY\c.jpg"], plan.Moves.Select(m => m.Destination));
        var trees = FolderTree.Destination(plan);
        Assert.Equal([@"C:\x\small", @"C:\x\big"], trees.Select(t => t.Root));
        Assert.NotEqual(trees[0].Nodes[0].Id, trees[1].Nodes[0].Id);
    }

    [Fact]
    public void 出力先が同じなら1つにまとまり_重なる入力は1回だけ動かす()
    {
        var plan = Calc("maker").BuildPlan((Scan(Sony, @"C:\x\a\1.jpg", @"C:\x\a\sub\2.jpg"), @"C:\out"), (Scan(Sony, @"C:\X\a\sub\2.jpg"), @"c:\OUT\"));
        Assert.Equal((1, 2), (plan.Sections.Count, plan.MoveCount));
    }

    [Fact]
    public void 値の中の区切りは階層になり_危ない値も出力先の中に収まる()
    {
        var exif = new ExifFields { Taken = new(2023, 8, 7), ShutterSpeed = "1/250s", Maker = @"..\..\Evil", Model = "NUL", Creator = ".." };
        var plan = Calc("date_b", "shutter_speed", "maker", "model", "creator", "imanage_pair").BuildPlan((Scan(exif, @"C:\s\a.jpg"), @"C:\out"));
        var move = plan.Moves.Single();
        Assert.Equal(@"C:\out\2023\08\07\1\250s\..-..-Evil\NUL_\Unknown\jpg\a.jpg", move.Destination);
        Assert.Equal(move.Destination, Path.GetFullPath(move.Destination));
        Assert.Equal("2023/08/07/1/250s/..-..-Evil/NUL_/Unknown/jpg", move.RelativeDir);
    }

    [Fact]
    public void 階層の項目はすべて値を引ける()
    {
        var exif = new ExifFields { Taken = DateTime.Now, Rating = "rating-1", Maker = "a", Model = "a", Creator = "a", Lens = "a", FocalLength = "a", FocalLength35mm = "a", ShutterSpeed = "a", FNumber = "a", Iso = "a" };
        Assert.Equal(24, HierarchyField.All.Count);
        Assert.All(HierarchyField.All.Where(f => f.Key != HierarchyField.Pairing), f => Assert.NotEqual("Unknown", exif.Value(f.Key)));
    }

    [Fact]
    public void 階層が空なら出力先そのものを見せる()
    {
        var tree = FolderTree.Destination(Calc().BuildPlan((Scan(Sony, @"C:\s\a.jpg"), @"C:\out"))).Single();
        Assert.Equal(["out", "a.jpg"], tree.VisibleRows(_ => true).Select(r => r.Folder?.Name ?? r.File!.Name));
    }

    [Fact]
    public void プレビューは大文字小文字だけ違うフォルダをまとめる()
    {
        Directory.CreateDirectory(At("D/Canon/jpg"));
        var shown = PreviewFolding.DisplayComponents(["SONY/a", "Sony/b", "CANON/JPG", "", "ガ", "\u30AB\u3099"], At("D"));
        Assert.Equal([["SONY", "a"], ["SONY", "b"], ["Canon", "jpg"], [], ["ガ"], ["\u30AB\u3099"]], shown);
    }

    [Fact]
    public void 開いている行だけが上から順に並ぶ()
    {
        var scan = new ScanResult(new[] { @"C:\r\z.jpg", @"C:\r\b\2.jpg", @"C:\r\a\1.jpg" }.Select(p => new ScannedFile(p, Sony, FileCategory.Jpg, "jpg")).ToList(),
            [new(@"C:\r\a\x.jpg", SkipReason.Unreadable)]);
        var tree = FolderTree.Source(scan, @"C:\r");
        var rows = tree.VisibleRows(_ => true);
        Assert.Equal([@"C:\r", @"C:\r\a", @"C:\r\a\1.jpg", @"C:\r\a\x.jpg", @"C:\r\b", @"C:\r\b\2.jpg", @"C:\r\z.jpg"], rows.Select(r => r.Id));
        Assert.Equal([0, 1, 2, 2, 1, 2, 1], rows.Select(r => r.Depth));
        Assert.Equal([@"C:\r"], tree.VisibleRows(_ => false).Select(r => r.Id));
        // 写真とサブフォルダの両方を持つフォルダでは、写真だけを隠せる
        Assert.Equal([@"C:\r", @"C:\r\a", @"C:\r\b"], tree.VisibleRows(n => n.Subfolders.Count > 0, _ => false).Select(r => r.Id));
    }

    [Fact]
    public void 入力を組に分け_重複を除き_隠しやライブラリの中は集めない()
    {
        string[] files = [Write("in/a.jpg"), Write("in/sub/b.jpg"), Write("loose/c.jpg"), Write("loose/d.jpg")];
        Write("in/.git/x.jpg");
        Write("in/P.photoslibrary/y.jpg");
        File.SetAttributes(Write("in/hidden.jpg"), FileAttributes.Hidden);
        var groups = InputCollector.Split([At("in") + "\\", files[2], files[3], files[2], At("none")]);
        Assert.Equal([(At("in"), true, 1), (At("loose"), false, 3)], groups.Select(g => (g.Folder, g.IsFolder, g.Paths.Count)));
        var (kept, repeated) = InputCollector.RemoveDuplicates(groups, [files[3].ToUpperInvariant()]);
        Assert.Equal((1, 2), (kept[1].Paths.Count, repeated.Count));
        Assert.Equal(files[..2], InputCollector.CollectFiles([At("in")]).Order());
    }
}

public class ScanBoardTests
{
    [Fact]
    public void 解析中に追加しても合計が正しい()
    {
        var board = new ScanBoard();
        var big = board.Begin();
        board.SetTotal(big, 20000);
        board.Advance(big, 15893);
        board.Advance(big, 3); // 遅れて届いた通知
        var small = board.Begin();
        Assert.Equal((15893, 20000), (board.Done, board.Total));
        board.SetTotal(small, 1);
        board.Finish(small);
        Assert.Equal((15894, 20001, 1), (board.Done, board.Total, board.ActiveCount));
        board.Advance(big, 99999);
        Assert.Equal(20001, board.Done);
        board.Finish(big);
        board.Advance(big, 5);
        Assert.Equal((0, 0, false), (board.Done, board.Total, board.IsActive));
    }
}
