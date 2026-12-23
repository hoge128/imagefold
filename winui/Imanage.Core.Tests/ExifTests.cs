using Imanage.Core;

namespace Imanage.Core.Tests;

public class FolderNameTests
{
    [Theory]
    [InlineData("SONY", "SONY")]
    [InlineData("ILCE-7M4..x", "ILCE-7M4..x")]
    [InlineData(" NIKON CORPORATION ", "NIKON_CORPORATION")]
    [InlineData("SONY.", "SONY")]
    [InlineData("..", "Unknown")]
    [InlineData(" .. ", "Unknown")]
    [InlineData("", "Unknown")]
    [InlineData(null, "Unknown")]
    [InlineData(@"..\Evil", "..-Evil")]
    [InlineData(@"C:\Users", "C--Users")]
    [InlineData("nul", "nul_")]
    [InlineData("NUL.txt", "NUL_.txt")]
    [InlineData("COM1", "COM1_")]
    [InlineData("CONTAX", "CONTAX")]
    [InlineData("A/B*C?", "A-B-C-")]
    [InlineData("リコー", "リコー")]
    public void 安全な名前になる(string? value, string expected) => Assert.Equal(expected, FolderName.Sanitize(value));
}

public class ExifTests : TempFolderTest
{
    private static ExifFields Read(string path) => ExifReader.Read(path, new()).Fields;

    [Fact]
    public void すべての項目を読む()
    {
        var f = Read(Jpeg("a.jpg", "SONY", "ILCE-7M4", "John Doe", null, "2023:08:07 12:34:56", "FE 24-70mm F2.8 GM",
            (1, 250), (28, 10), (35, 1), 400, 52));
        Assert.True(f.HasCameraExif);
        string[] keys = ["maker", "model", "creator", "lens", "shutter_speed", "f_number", "focal_length", "focal_length_35mm", "iso", "rating"];
        Assert.Equal(["SONY", "ILCE-7M4", "John_Doe", "FE_24-70mm_F2.8_GM", "1/250s", "F2.8", "35mm", "52mm", "ISO400", "Unknown"],
            keys.Select(f.Value));
        string[] dates = ["date", "date_a", "date_b", "date_year", "date_month", "date_day", "date_ym", "date_ym_a", "date_ym_b", "date_md", "date_md_a", "date_md_b"];
        Assert.Equal(["20230807", "2023-08-07", "2023/08/07", "2023", "08", "07", "202308", "2023-08", "2023/08", "0807", "08-07", "08/07"],
            dates.Select(f.Value));
    }

    [Theory]
    [InlineData(0u, 1u, "Unknown")]
    [InlineData(1u, 0u, "Unknown")]
    [InlineData(2u, 1u, "2s")]
    [InlineData(1u, 250u, "1/250s")]
    [InlineData(10u, 13u, "1/1s")]
    public void 露出時間(uint n, uint d, string expected) =>
        Assert.Equal(expected, Read(Jpeg("a.jpg", "T", exposure: (n, d))).ShutterSpeed);

    [Fact]
    public void 不明を表す値は0としない() => Assert.Equal("Unknown", Read(Jpeg("a.jpg", "T", focal: (0, 0))).FocalLength);

    [Theory]
    [InlineData(4.0, "F4")]
    [InlineData(2.8, "F2.8")]
    [InlineData(0.95, "F0.9")] // C の %.1f と同じ
    [InlineData(1.25, "F1.2")]
    [InlineData(1.75, "F1.8")]
    [InlineData(0.0, "Unknown")]
    public void F値はMac版と同じ丸め(double v, string expected) => Assert.Equal(expected, ExifReader.Aperture(v));

    [Theory]
    [InlineData("<x:xmpmeta xmp:Rating=\"3\"/>", "rating-3", "★3")]
    [InlineData("<xmp:Rating>5</xmp:Rating>", "rating-5", "★5")]
    [InlineData("<x/>", "Unknown", "Unknown")]
    public void サイドカーの評価(string xmp, string rating, string star)
    {
        var jpg = Jpeg("a.jpg", "T");
        Write("a.xmp", xmp);
        var f = Read(jpg);
        Assert.Equal((rating, star), (f.Value("rating"), f.Value("rating_a")));
    }

    [Fact]
    public void レタッチ済みを見分ける()
    {
        Assert.True(ExifReader.Read(Jpeg("a.jpg", "T", software: "Adobe photoshop 25"), new()).IsRetouched);
        Assert.False(ExifReader.Read(Jpeg("b.jpg", "T", software: "ILCE-7M4 v2.00"), new()).IsRetouched);
    }

    [Fact]
    public void 撮影日時が無ければ作成日時と更新日時の早い方()
    {
        var path = Jpeg("a.jpg", "T");
        File.SetLastWriteTime(path, new(2020, 1, 2));
        Assert.Equal("20200102", Read(path).Value("date"));
    }

    [Fact]
    public void 壊れたファイルでも例外を出さない() => Assert.False(Read(Write("a.jpg", "broken")).HasCameraExif);
}

public class ScanTests : TempFolderTest
{
    private readonly PathCalculator _calc = new(new());

    private static string Maker(ScanResult r, string path) => r.Scanned.Single(f => f.Source == path).Exif.Maker;

    [Fact]
    public void 別フォルダの同名JPGのEXIFを使わず読み込み順にもよらない()
    {
        var (a, b) = (Jpeg("A/DSC1.JPG", "SONY"), Jpeg("B/DSC1.JPG", "FUJIFILM"));
        var (ra, rb) = (Write("A/DSC1.ARW"), Write("B/DSC1.ARW"));
        foreach (var order in new[] { new[] { a, b, ra, rb }, [b, a, rb, ra], [rb, ra, b, a], [ra, b, rb, a] })
        {
            var r = _calc.ScanFiles(order);
            Assert.Equal(("SONY", "FUJIFILM"), (Maker(r, ra), Maker(r, rb)));
        }
    }

    [Fact]
    public void 整理済みのjpgとrawはペアのまま()
    {
        var (j, r, other) = (Jpeg("shoot/JPG/DSC1.JPG", "SONY"), Write("shoot/raw/DSC1.ARW"), Jpeg("other/DSC1.JPG", "FUJIFILM"));
        Assert.Equal("SONY", Maker(_calc.ScanFiles([other, j, r]), r));
        Assert.Equal("SONY", Maker(_calc.ScanFiles([j, other, r]), r));
    }

    [Fact]
    public void 種類と対象外の理由()
    {
        var locked = Jpeg("locked.jpg", "SONY");
        string[] files = [Jpeg("a.jpg", "SONY"), Write("a.xmp"), Write("lonely.xmp"), Write("shot.jpg"), Write("movie.mp4"),
            Jpeg("edit.jpg", "SONY", software: "GIMP"), Write(".hidden.jpg"), Write("b.nef"), locked, At("SONY.", "c.jpg")];
        using var hold = new FileStream(locked, FileMode.Open, FileAccess.ReadWrite, FileShare.None);
        var progress = new List<int>();
        var r = _calc.ScanFiles(files, (done, total) => { progress.Add(done); Assert.Equal(files.Length, total); });
        Assert.Equal([("a.jpg", "jpg"), ("a.xmp", "raw"), ("b.nef", "raw"), ("edit.jpg", "retouch")],
            r.Scanned.Select(f => (Path.GetFileName(f.Source), f.DirName)).Order());
        Assert.Equal([("c.jpg", SkipReason.Unreadable), ("locked.jpg", SkipReason.Unreadable), ("lonely.xmp", SkipReason.NoExif),
            ("movie.mp4", SkipReason.UnsupportedType), ("shot.jpg", SkipReason.NoExif)],
            r.Skipped.Select(f => (Path.GetFileName(f.Path), f.Reason)).Order());
        Assert.Equal(files.Length, progress[^1]);
    }
}
