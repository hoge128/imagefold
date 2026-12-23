namespace Imanage.Core;

public sealed record ImanageConfig
{
    public string JpgDirName { get; init; } = "jpg";
    public string RawDirName { get; init; } = "raw";
    public string RetouchDirName { get; init; } = "retouch";
    public string DateFormat { get; init; } = "yyyyMMdd";
    public IReadOnlyList<string> Hierarchy { get; init; } = ["maker", "model", "date", HierarchyField.Pairing];
    /// <summary>XMP サイドカーを jpg 側へ入れるか（既定は raw 側）</summary>
    public bool XmpPairIsJpg { get; init; }
}

public static class ImanageExtensions
{
    private static HashSet<string> Set(string s) => new(s.Split(' '), StringComparer.OrdinalIgnoreCase);

    /// <summary>heic/heif は iPhone カメラの標準形式のため jpg グループとして扱う</summary>
    private static readonly HashSet<string> Jpg = Set("jpg jpeg jpe jfif heic heif");
    private static readonly HashSet<string> Raw = Set(
        "arw srf sr2 raf cr3 cr2 crw nef nrw orf rw2 raw pef dng rwl srw x3f dcr k25 kdc erf mef 3fr iiq mos");

    /// <summary>対象の拡張子（"." 付き）</summary>
    public static IReadOnlyList<string> All { get; } = Jpg.Concat(Raw).Append("xmp").Select(e => "." + e).ToList();

    /// <summary>対象の種類。対象外なら null（Retouch は中身を見ないと分からないので、ここでは返さない）</summary>
    public static FileCategory? Category(string path)
    {
        var ext = Path.GetExtension(path).TrimStart('.');
        return Jpg.Contains(ext) ? FileCategory.Jpg
            : Raw.Contains(ext) ? FileCategory.Raw
            : ext.Equals("xmp", StringComparison.OrdinalIgnoreCase) ? FileCategory.Xmp
            : null;
    }
}

/// <summary>階層に使える項目。キーは Mac 版の設定・ExifFields.Value と同じ。表示名と説明は画面側の .resw に置く。</summary>
/// <param name="Example">フォルダ名の例。IsValueSet なら、とりうる値の一覧</param>
/// <param name="ExifKey">由来の EXIF タグ。EXIF 由来でなければ null</param>
public sealed record HierarchyField(string Key, string Example, string? ExifKey, bool IsValueSet = false)
{
    /// <summary>jpg / raw / retouch に分けるフォルダ。値は EXIF ではなくファイルの種類から決まる</summary>
    public const string Pairing = "imanage_pair";

    public static IReadOnlyList<HierarchyField> All { get; } =
    [
        new("maker", "SONY", "Make"),
        new("model", "ILCE-7M4", "Model"),
        new("date", "20230807", "DateTimeOriginal"),
        new("date_a", "2023-08-07", "DateTimeOriginal"),
        new("date_b", "2023/08/07", "DateTimeOriginal"),
        new("date_year", "2023", "DateTimeOriginal"),
        new("date_month", "[01 … 12]", "DateTimeOriginal", true),
        new("date_day", "[01 … 31]", "DateTimeOriginal", true),
        new("date_ym", "202607", "DateTimeOriginal"),
        new("date_ym_a", "2026-07", "DateTimeOriginal"),
        new("date_ym_b", "2026/07", "DateTimeOriginal"),
        new("date_md", "0701", "DateTimeOriginal"),
        new("date_md_a", "07-01", "DateTimeOriginal"),
        new("date_md_b", "07/01", "DateTimeOriginal"),
        new("creator", "John_Doe", "Artist"),
        new("lens", "FE_24-70mm", "LensModel"),
        new("focal_length", "35mm", "FocalLength"),
        new("focal_length_35mm", "52mm", "FocalLengthIn35mmFilm"),
        new("shutter_speed", "1/250s", "ExposureTime"),
        new("f_number", "F2.8", "FNumber"),
        new("iso", "ISO400", "ISOSpeedRatings"),
        new("rating", "[rating-0 … rating-5]", null, true),
        new("rating_a", "[★0 … ★5]", null, true),
        new(Pairing, "[jpg, raw, retouch]", null, true),
    ];
}
