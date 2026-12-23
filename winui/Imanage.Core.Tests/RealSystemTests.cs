using Imanage.Core;

namespace Imanage.Core.Tests;

/// <summary>
/// 本物のゴミ箱と、ネットワーク経由のパス（\\localhost\C$）を使う確認。使い捨てのファイルだけを使うが、
/// ゴミ箱に残るので、環境変数 IMANAGE_REAL_SYSTEM=1 のときだけ動かす（管理用の共有を開ける権限が要る）。
/// </summary>
public class RealSystemTests : TempFolderTest
{
    private sealed class RealFactAttribute : FactAttribute
    {
        public RealFactAttribute()
        {
            if (Environment.GetEnvironmentVariable("IMANAGE_REAL_SYSTEM") != "1") Skip = "IMANAGE_REAL_SYSTEM=1 のときだけ";
        }
    }

    /// <summary>同じファイルを、ゴミ箱の無い別ボリュームとして見たパス</summary>
    private static string Unc(string path) => $@"\\localhost\{path[0]}$\{path[3..]}";

    [RealFact]
    public void ゴミ箱へ送る()
    {
        var file = Write("imanage-test-写真.jpg");
        File.SetAttributes(file, FileAttributes.ReadOnly);
        RecycleBin.Send(file);
        Assert.False(File.Exists(file));
        Directory.CreateDirectory(At("imanage-test-folder/sub"));
        RecycleBin.Send(At("imanage-test-folder"));
        Assert.False(Directory.Exists(At("imanage-test-folder")));
    }

    [RealFact]
    public void ゴミ箱の無い場所では消さずに残す()
    {
        var file = Write("keep.jpg", "photo");
        Directory.CreateDirectory(At("keep"));
        Assert.Throws<RecycleException>(() => RecycleBin.Send(Unc(file)));
        Assert.Throws<RecycleException>(() => RecycleBin.Send(Unc(At("keep"))));
        Assert.Equal("photo", Text(file));
        Assert.True(Directory.Exists(At("keep")));
    }

    [RealFact]
    public void 別ボリュームへの移動と取り消しで日時が変わらない()
    {
        var src = Write("S/a.jpg", "photo");
        File.SetCreationTimeUtc(src, new DateTime(2017, 7, 14, 0, 0, 0, DateTimeKind.Utc).AddTicks(1234567));
        var before = SafeFile.OriginOf(src);
        var dest = Unc(At("D/x/a.jpg"));
        Assert.NotEqual(0, Native.Rename(src, Unc(At("direct.jpg")))); // 名前の変更だけでは移せない
        var (result, journal) = new FileOrganizer().Execute(new(Unc(At("D")), [new(src, dest, FileCategory.Jpg, "x")]));
        Assert.Equal((1, 0), (result.MovedCount, result.Errors.Count));
        Assert.Equal((before, null), (SafeFile.OriginOf(dest), Text(src)));
        Assert.True(NoLeftovers);
        Assert.Equal(1, journal.ExecuteUndo().Success); // 作ったフォルダは、ゴミ箱が無いので残る
        Assert.Equal(before, SafeFile.OriginOf(src));
        Assert.True(Directory.Exists(At("D/x")));
    }
}
