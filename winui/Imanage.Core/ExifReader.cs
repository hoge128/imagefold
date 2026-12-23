using System.Globalization;
using System.Text.RegularExpressions;
using MetadataExtractor;
using MetadataExtractor.Formats.Exif;
using MetadataExtractor.Formats.Xmp;
using MdDirectory = MetadataExtractor.Directory;

namespace Imanage.Core;

public static partial class ExifReader
{
    private static readonly string[] RetouchKeywords =
        ["Lightroom", "Photoshop", "Capture One", "DxO", "Luminar", "ON1", "Darktable", "RawTherapee", "GIMP", "Affinity"];

    /// <summary>EXIF を読む。読めない項目は "Unknown"。壊れたファイルでも例外を出さない。</summary>
    /// <returns>項目と、レタッチ済みか（Software タグで判定）</returns>
    public static (ExifFields Fields, bool IsRetouched) Read(string path, ImanageConfig config)
    {
        var dirs = Load(path);
        var maker = FolderName.Sanitize(Text(dirs, ExifDirectoryBase.TagMake));
        var model = FolderName.Sanitize(Text(dirs, ExifDirectoryBase.TagModel));
        var taken = ParseExifDate(Text(dirs, ExifDirectoryBase.TagDateTimeOriginal))
            ?? ParseExifDate(Text(dirs, ExifDirectoryBase.TagDateTimeDigitized));
        var software = Text(dirs, ExifDirectoryBase.TagSoftware);

        var fields = new ExifFields
        {
            HasCameraExif = taken is not null || maker != ExifFields.Unknown || model != ExifFields.Unknown,
            Maker = maker,
            Model = model,
            Creator = FolderName.Sanitize(Text(dirs, ExifDirectoryBase.TagArtist)),
            Lens = FolderName.Sanitize(Text(dirs, ExifDirectoryBase.TagLensModel)),
            FocalLength = Suffixed(Number(dirs, ExifDirectoryBase.TagFocalLength), "mm"),
            FocalLength35mm = Suffixed(Positive(Number(dirs, ExifDirectoryBase.Tag35MMFilmEquivFocalLength)), "mm"),
            ShutterSpeed = Shutter(Number(dirs, ExifDirectoryBase.TagExposureTime)),
            FNumber = Aperture(Number(dirs, ExifDirectoryBase.TagFNumber)),
            Iso = ExactInt(Positive(Number(dirs, ExifDirectoryBase.TagIsoEquivalent))) is { } iso ? $"ISO{iso}" : ExifFields.Unknown,
            Rating = ReadRating(path, dirs),
            Taken = taken ?? FileDate(path),
            DateFormat = config.DateFormat,
        };
        return (fields, software is not null
            && RetouchKeywords.Any(k => software.Contains(k, StringComparison.OrdinalIgnoreCase)));
    }

    private static IReadOnlyList<MdDirectory> Load(string path)
    {
        try
        {
            return ImageMetadataReader.ReadMetadata(path);
        }
        catch (Exception e) when (e is not OutOfMemoryException)
        {
            // 1 枚の壊れたファイルで全体を止めない。開けないのか EXIF が無いのかは PathCalculator が見分ける
            return [];
        }
    }

    /// <summary>主画像の IFD から探す。縮小画像の値は使わない</summary>
    private static MdDirectory? Holder(IReadOnlyList<MdDirectory> dirs, int tag) =>
        dirs.Where(d => d is ExifIfd0Directory && d.ContainsTag(tag)).FirstOrDefault()
        ?? dirs.Where(d => d is ExifSubIfdDirectory && d.ContainsTag(tag)).FirstOrDefault();

    private static string? Text(IReadOnlyList<MdDirectory> dirs, int tag) => Holder(dirs, tag)?.GetString(tag);

    private static double? Number(IReadOnlyList<MdDirectory> dirs, int tag) =>
        Holder(dirs, tag) is { } d && d.TryGetDouble(tag, out var v)
        // 0/0 は「不明」の意味だが、ライブラリは 0 と読む（Samsung EX1 の焦点距離）
        && !(d.TryGetRational(tag, out var r) && r.Denominator == 0) ? v : null;

    private static double? Positive(double? v) => v > 0 ? v : null;

    /// <summary>0 に向けて切り捨てる。無限大・NaN・大きすぎる値は null</summary>
    internal static long? ExactInt(double? v) => v is > -1e15 and < 1e15 ? (long)v : null;

    private static string Suffixed(double? v, string unit) =>
        ExactInt(v) is { } n ? n.ToString(CultureInfo.InvariantCulture) + unit : ExifFields.Unknown;

    internal static string Shutter(double? v)
    {
        // 露出時間 0 では 1/v が無限大になる
        if (v is not > 0) return ExifFields.Unknown;
        if (v >= 1) return Suffixed(v, "s");
        return ExactInt(Math.Round(1.0 / v.Value, MidpointRounding.AwayFromZero)) is { } n ? $"1/{n}s" : ExifFields.Unknown;
    }

    internal static string Aperture(double? value)
    {
        if (value is not > 0 || ExactInt(value) is not { } n) return ExifFields.Unknown;
        var v = value.Value;
        if (v == Math.Round(v)) return $"F{n}";
        // Mac 版（C の %.1f）はちょうど中間の値を偶数側へ丸める。中間を正確に表せるのは x.25 と x.75 だけ
        var quarters = v * 4;
        if (quarters == Math.Floor(quarters) && quarters % 2 == 1)
            v = Math.Round((decimal)v, 1, MidpointRounding.ToEven) is var r ? (double)r : v;
        return "F" + v.ToString("F1", CultureInfo.InvariantCulture);
    }

    internal static DateTime? ParseExifDate(string? s) =>
        s is { Length: >= 19 } && DateTime.TryParseExact(s[..19], "yyyy:MM:dd HH:mm:ss",
            CultureInfo.InvariantCulture, DateTimeStyles.None, out var d) ? d : null;

    /// <summary>撮影日時が無いときに使う日付。Windows のコピーは作成日時を現在にし、更新日時を残すので、
    /// 作成日時だけを見る Mac 版と違い、早い方を使う</summary>
    private static DateTime? FileDate(string path)
    {
        try
        {
            var info = new FileInfo(path);
            if (!info.Exists) return null;
            return info.CreationTime < info.LastWriteTime ? info.CreationTime : info.LastWriteTime;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            return null;
        }
    }

    /// <summary>星評価。.xmp 自身または同名のサイドカー、無ければ埋め込みの XMP</summary>
    private static string ReadRating(string path, IReadOnlyList<MdDirectory> dirs)
    {
        try
        {
            var sidecar = Path.ChangeExtension(path, ".xmp");
            if (File.Exists(sidecar) && RatingPattern().Match(File.ReadAllText(sidecar)) is { Success: true } m
                && int.TryParse(m.Groups[1].Success ? m.Groups[1].ValueSpan : m.Groups[2].ValueSpan,
                    CultureInfo.InvariantCulture, out var n))
                return $"rating-{n}";
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }

        foreach (var xmp in dirs.OfType<XmpDirectory>())
            if (xmp.GetXmpProperties().TryGetValue("xmp:Rating", out var text)
                && double.TryParse(text, NumberStyles.Float, CultureInfo.InvariantCulture, out var v)
                && ExactInt(v) is { } r)
                return $"rating-{r}";
        return ExifFields.Unknown;
    }

    [GeneratedRegex("""xmp:Rating="(-?[0-9]+)"|<xmp:Rating>\s*(-?[0-9]+)""")]
    private static partial Regex RatingPattern();
}
