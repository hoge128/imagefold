namespace Imanage.Core;

/// <summary>EXIF から解決したフィールド一式。取得できない値は "Unknown"。</summary>
public sealed record ExifFields
{
    public const string Unknown = "Unknown";

    /// <summary>カメラ EXIF（撮影日時または Make/Model）を持つか。
    /// false = スクリーンショットや Web 画像など「カメラで撮影された静止画」でない可能性が高い。</summary>
    public bool HasCameraExif { get; init; }
    public string Maker { get; init; } = Unknown;
    public string Model { get; init; } = Unknown;
    public string Creator { get; init; } = Unknown;
    public string Lens { get; init; } = Unknown;
    public string FocalLength { get; init; } = Unknown;
    public string FocalLength35mm { get; init; } = Unknown;
    public string ShutterSpeed { get; init; } = Unknown;
    public string FNumber { get; init; } = Unknown;
    public string Iso { get; init; } = Unknown;
    /// <summary>XMP の星評価。"rating-3" 形式。</summary>
    public string Rating { get; init; } = Unknown;
    /// <summary>撮影日時（現地時刻のまま）。表記違いはすべてここから作る。</summary>
    public DateTime? Taken { get; init; }
    public string DateFormat { get; init; } = "yyyyMMdd";

    /// <summary>階層のキー（"maker" など）から値を引く。値の中の "/" は階層を分ける。</summary>
    public string Value(string field) => field switch
    {
        "maker" => Maker,
        "model" => Model,
        "creator" => Creator,
        "lens" => Lens,
        "focal_length" => FocalLength,
        "focal_length_35mm" => FocalLength35mm,
        "shutter_speed" => ShutterSpeed,
        "f_number" => FNumber,
        "iso" => Iso,
        "rating" => Rating,
        "rating_a" => Rating == Unknown ? Unknown : Rating.Replace("rating-", "★"),
        "date" => Date(DateFormat),
        "date_a" => Date("yyyy-MM-dd"),
        "date_b" => Date("yyyy/MM/dd"),
        "date_year" => Date("yyyy"),
        "date_month" => Date("MM"),
        "date_day" => Date("dd"),
        "date_ym" => Date("yyyyMM"),
        "date_ym_a" => Date("yyyy-MM"),
        "date_ym_b" => Date("yyyy/MM"),
        "date_md" => Date("MMdd"),
        "date_md_a" => Date("MM-dd"),
        "date_md_b" => Date("MM/dd"),
        _ => Unknown,
    };

    private string Date(string format) =>
        Taken?.ToString(format, System.Globalization.CultureInfo.InvariantCulture) ?? Unknown;
}

public enum FileCategory { Jpg, Raw, Retouch, Xmp }

public enum TransferMode
{
    /// <summary>元の場所から移す</summary>
    Move,
    /// <summary>元の写真を残して複製する</summary>
    Copy,
}

/// <param name="RelativeDir">出力先からの相対フォルダ（"/" 区切り、例: "SONY/ILCE-7M4/20230807/raw"）</param>
public sealed record PlannedMove(string Source, string Destination, FileCategory Category, string RelativeDir)
{
    public string FileName { get; } = Path.GetFileName(Source);
}

/// <summary>1 つの出力先にまとめる移動の組</summary>
public sealed record PlanSection(string DestRoot, IReadOnlyList<PlannedMove> Moves);

/// <summary>振り分け計画。「ドロップ元と同じ場所」では、入力ごとに出力先が分かれる。</summary>
public sealed class OrganizePlan(IReadOnlyList<PlanSection> sections, IReadOnlyList<string> skipped)
{
    public OrganizePlan(string destRoot, IReadOnlyList<PlannedMove> moves)
        : this([new PlanSection(destRoot, moves)], []) { }

    /// <summary>出力先ごとの移動（出力先は重複しない。入力の順）</summary>
    public IReadOnlyList<PlanSection> Sections { get; } = sections;
    public IReadOnlyList<string> Skipped { get; } = skipped;
    public int MoveCount { get; } = sections.Sum(s => s.Moves.Count);
    public IEnumerable<PlannedMove> Moves => Sections.SelectMany(s => s.Moves);

    /// <summary>実行する順で、先頭から count 件だけの計画（途中で止めたとき、処理した分だけを見せるため）</summary>
    public OrganizePlan Prefix(int count)
    {
        var kept = new List<PlanSection>();
        foreach (var section in Sections)
        {
            if (count <= 0) break;
            var moves = section.Moves.Take(count).ToList();
            count -= moves.Count;
            if (moves.Count > 0) kept.Add(section with { Moves = moves });
        }
        return new OrganizePlan(kept, Skipped);
    }
}

public enum OrganizeErrorKind
{
    /// <summary>操作の記録を書けないため中止した</summary>
    JournalUnwritable,
    CreateDirectory,
    /// <summary>書き込み禁止などで元の場所から取り除けないため、移動しなかった</summary>
    SourceKept,
    Transfer,
}

/// <param name="File">失敗した写真。特定の写真によらない失敗では null</param>
/// <param name="LeftAt">途中のファイルが残っているなら、その場所</param>
public sealed record OrganizeError(OrganizeErrorKind Kind, string? File, string Reason, string? LeftAt = null);

public sealed class OrganizeResult
{
    /// <summary>移動（コピーのときはコピー）した件数</summary>
    public int MovedCount { get; internal set; }
    /// <summary>同名ファイルがあるため触らなかった写真</summary>
    public List<string> SkippedExisting { get; } = [];
    public List<OrganizeError> Errors { get; } = [];
    public bool RanOutOfSpace { get; internal set; }
    /// <summary>途中で止めたとき、それまでに処理した件数（スキップとエラーも含む）。最後まで進めば null</summary>
    public int? StoppedAfter { get; internal set; }
    /// <summary>途中で外れたディスクの名前</summary>
    public string? LostVolume { get; internal set; }
}
