namespace Imanage.Core;

/// <summary>
/// プレビューで、実際には同じフォルダに入るもの（SONY と Sony）を 1 つにまとめる。移動先は変えず、表示だけを揃える。
/// 表示する名前は、出力先に既にあるフォルダの名前、無ければ最初に現れた名前（実際に作られる名前）。
///
/// NTFS は大文字小文字を区別しないが、Mac の APFS と違い Unicode の正規化の違い（NFC/NFD）は区別するので、
/// 正規化はしない。フォルダ単位で大文字小文字を区別する設定（WSL 用）は考えない（表示がまとまるだけ）。
/// </summary>
public static class PreviewFolding
{
    /// <summary>各 relativeDir（"/" 区切り）を、表示用のフォルダ名の列に直す（同じ順で返す）</summary>
    public static List<string[]> DisplayComponents(IEnumerable<string> relativeDirs, string destRoot)
    {
        var chosen = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        var existing = new Dictionary<string, Dictionary<string, string>>(StringComparer.OrdinalIgnoreCase);
        // 出力先に既にあるフォルダ。親が無ければ子も無いので、ディスクを見に行かない（NAS では 1 回ごとに待たされる）
        var real = new HashSet<string>(StringComparer.OrdinalIgnoreCase) { "" };
        var done = new Dictionary<string, string[]>();
        return relativeDirs.Select(rel =>
        {
            if (done.TryGetValue(rel, out var cached)) return cached;
            var parent = "";
            var shown = new List<string>();
            foreach (var part in rel.Split('/', StringSplitOptions.RemoveEmptyEntries))
            {
                var key = parent + "/" + part;
                if (!chosen.TryGetValue(key, out var name))
                {
                    name = part;
                    if (real.Contains(parent))
                    {
                        if (!existing.TryGetValue(parent, out var names))
                            existing[parent] = names = Names(Path.Combine([destRoot, .. shown]));
                        if (names.TryGetValue(part, out var found))
                        {
                            name = found;
                            real.Add(key);
                        }
                    }
                    chosen[key] = name;
                }
                shown.Add(name);
                parent += "/" + name;
            }
            return done[rel] = [.. shown];
        }).ToList();
    }

    private static Dictionary<string, string> Names(string directory)
    {
        var names = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
        try
        {
            if (Directory.Exists(directory))
                foreach (var entry in Directory.EnumerateDirectories(directory)) names.TryAdd(Path.GetFileName(entry), Path.GetFileName(entry));
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
        return names;
    }
}
