namespace Imanage.Core;

/// <summary>EXIF 読み取り済みの中間表現（階層に依存しない）</summary>
/// <param name="DirName">末端フォルダ名（jpg/raw/retouch、XMP の行き先も解決済み）</param>
public sealed record ScannedFile(string Source, ExifFields Exif, FileCategory Category, string DirName);

public enum SkipReason
{
    /// <summary>対応していない種類（動画・PNG・書類など）</summary>
    UnsupportedType,
    /// <summary>カメラ EXIF を持たない（スクリーンショット・Web 画像など）</summary>
    NoExif,
    /// <summary>ファイルを開けない。EXIF の有無は分からない</summary>
    Unreadable,
}

public sealed record SkippedFile(string Path, SkipReason Reason);

public sealed record ScanResult(IReadOnlyList<ScannedFile> Scanned, IReadOnlyList<SkippedFile> Skipped);

/// <summary>
/// ドロップされたファイルから振り分け計画を作る。
/// 1. ScanFiles: EXIF を読む（重い）  2. BuildPlan: 階層を当てはめる（軽い。階層を変えたらこれだけやり直す）
/// </summary>
public sealed class PathCalculator(ImanageConfig config)
{
    public ScanResult ScanFiles(IReadOnlyList<string> files, Action<int, int>? progress = null,
                                CancellationToken cancel = default)
    {
        var skipped = new List<SkippedFile>();
        var tagged = new List<(string Path, FileCategory Category)>();
        foreach (var path in files)
        {
            if (Path.GetFileName(path).StartsWith('.')) continue;
            if (ImanageExtensions.Category(path) is not { } category)
                skipped.Add(new(path, SkipReason.UnsupportedType));
            // 末尾に "." の付くフォルダの中など、Windows が別の場所と読み替えるパスには触らない
            else if (Path.GetFullPath(path) != path)
                skipped.Add(new(path, SkipReason.Unreadable));
            else
                tagged.Add((path, category));
        }
        // JPG → RAW → XMP の順。RAW と XMP が同名 JPG の EXIF を参照できるようにする
        var ordered = tagged.OrderBy(t => t.Category switch { FileCategory.Jpg => 0, FileCategory.Raw => 1, _ => 2 })
            .ThenBy(t => Path.GetFileName(t.Path), StringComparer.Ordinal).ToList();

        // (グループ, stem) → EXIF。stem だけをキーにすると、別フォルダの同名 JPG の EXIF を使ってしまう
        // （formal/Imanage/Chips.lean・ScanOrder.lean の反例）
        var cache = new Dictionary<string, ExifFields>();
        var scanned = new List<ScannedFile>();
        var done = files.Count - ordered.Count;
        foreach (var (path, category) in ordered)
        {
            cancel.ThrowIfCancellationRequested();
            var key = ExifCacheKey(path);
            if (category == FileCategory.Jpg)
            {
                var (fields, retouched) = ExifReader.Read(path, config);
                // カメラで撮影された静止画だけを対象にする。Unknown を同名の RAW へ広げないよう、キャッシュにも入れない
                if (!fields.HasCameraExif) skipped.Add(new(path, ReasonForMissingExif(path)));
                else
                {
                    cache[key] = fields;
                    scanned.Add(retouched
                        ? new(path, fields, FileCategory.Retouch, config.RetouchDirName)
                        : new(path, fields, FileCategory.Jpg, config.JpgDirName));
                }
            }
            else
            {
                if (!cache.TryGetValue(key, out var fields)) fields = ExifReader.Read(path, config).Fields;
                if (category == FileCategory.Raw)
                {
                    // RAW はカメラが作るものなので常に対象。ただし開けないものを Unknown フォルダへ入れない
                    if (!fields.HasCameraExif && !CanOpen(path)) skipped.Add(new(path, SkipReason.Unreadable));
                    else
                    {
                        cache.TryAdd(key, fields);
                        scanned.Add(new(path, fields, FileCategory.Raw, config.RawDirName));
                    }
                }
                // ペアの EXIF を引けない XMP は、ペアと離れて Unknown へ行くので対象外にする
                else if (!fields.HasCameraExif) skipped.Add(new(path, ReasonForMissingExif(path)));
                else scanned.Add(new(path, fields, FileCategory.Xmp, XmpDirName));
            }
            progress?.Invoke(++done, files.Count);
        }
        return new(scanned, skipped);
    }

    /// <summary>入力ごとの出力先で計画を作る。出力先が同じ入力は 1 つの組にまとめる。</summary>
    public OrganizePlan BuildPlan(params IReadOnlyList<(ScanResult Scan, string DestRoot)> inputs)
    {
        var sections = new List<(string Root, List<PlannedMove> Moves, Dictionary<string, (string Rel, string Dir)> Dirs)>();
        var indexByRoot = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);
        // "A" と "A\sub" のように重なる入力では同じファイルが 2 回現れる。先に入れた方だけを残す
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach (var (scan, destRoot) in inputs)
        {
            var root = Path.TrimEndingDirectorySeparator(Path.GetFullPath(destRoot));
            if (!indexByRoot.TryGetValue(root, out var index))
            {
                indexByRoot[root] = index = sections.Count;
                sections.Add((root, [], []));
            }
            var (_, moves, dirs) = sections[index];
            foreach (var file in scan.Scanned)
            {
                if (!seen.Add(file.Source)) continue;
                var raw = string.Join('/', config.Hierarchy.Select(f =>
                    f == HierarchyField.Pairing ? PairDirName(file) : file.Exif.Value(f)));
                if (!dirs.TryGetValue(raw, out var dest)) dirs[raw] = dest = Resolve(root, raw);
                moves.Add(new(file.Source, Path.Combine(dest.Dir, Path.GetFileName(file.Source)), file.Category, dest.Rel));
            }
        }
        return new(sections.Where(s => s.Moves.Count > 0).Select(s => new PlanSection(s.Root, s.Moves)).ToList(),
                   inputs.SelectMany(i => i.Scan.Skipped.Select(s => s.Path)).ToList());
    }

    /// <summary>XMP の行き先は、読み取った後に設定を変えても反映する</summary>
    private string PairDirName(ScannedFile file) => file.Category == FileCategory.Xmp ? XmpDirName : file.DirName;
    private string XmpDirName => config.XmpPairIsJpg ? config.JpgDirName : config.RawDirName;

    /// <summary>"/" で区切った要素を 1 つずつ安全な名前にしてつなぐ。
    /// 値は読み取り時にも無害化しているが、設定のフォルダ名なども通るここで必ず行う（2 回通しても変わらない）。</summary>
    private static (string Rel, string Dir) Resolve(string root, string raw)
    {
        var parts = raw.Split('/', StringSplitOptions.RemoveEmptyEntries).Select(FolderName.Sanitize).ToArray();
        var dir = Path.Combine([root, .. parts]);
        // Windows.lean の winDestDir_sanitize を、実行時にも確かめる
        if (Path.GetFullPath(dir) != dir)
            throw new InvalidOperationException($"安全でないフォルダ名です: {raw}");
        return (string.Join('/', parts), dir);
    }

    private static SkipReason ReasonForMissingExif(string path) => CanOpen(path) ? SkipReason.NoExif : SkipReason.Unreadable;

    private static bool CanOpen(string path)
    {
        try
        {
            using var _ = File.OpenHandle(path, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete);
            return true;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            return false;
        }
    }

    /// <summary>EXIF を使い回す単位。基本はフォルダと stem。jpg/・raw/・retouch/ にあるファイルは親フォルダを
    /// 1 グループとみなし、整理済みの "撮影\jpg\X.JPG" と "撮影\raw\X.ARW" をペアとして扱う。</summary>
    internal string ExifCacheKey(string path)
    {
        var dir = Path.GetDirectoryName(path) ?? path;
        string[] pairs = [config.JpgDirName, config.RawDirName, config.RetouchDirName];
        if (pairs.Contains(Path.GetFileName(dir), StringComparer.OrdinalIgnoreCase))
            dir = Path.GetDirectoryName(dir) ?? dir;
        return dir.ToUpperInvariant() + "\0" + Path.GetFileNameWithoutExtension(path);
    }
}
