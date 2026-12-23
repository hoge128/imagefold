namespace Imanage.Core;

/// <param name="Folder">フォルダならそれ自身、ファイルなら親フォルダ</param>
public sealed record DropGroup(string Folder, bool IsFolder, IReadOnlyList<string> Paths);

/// <summary>渡されたフォルダ・ファイルから、振り分けの入力を作る</summary>
public static class InputCollector
{
    /// <summary>フォルダは 1 つで 1 組、ファイルは親フォルダごとに 1 組。順はドロップの順</summary>
    public static List<DropGroup> Split(IEnumerable<string> paths)
    {
        var groups = new List<(string Folder, bool IsFolder, List<string> Paths)>();
        var loose = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);
        foreach (var path in paths.Select(p => Path.TrimEndingDirectorySeparator(Path.GetFullPath(p))))
        {
            if (Directory.Exists(path)) groups.Add((path, true, [path]));
            else if (File.Exists(path))
            {
                var parent = Path.GetDirectoryName(path)!;
                if (loose.TryGetValue(parent, out var i)) groups[i].Paths.Add(path);
                else
                {
                    loose[parent] = groups.Count;
                    groups.Add((parent, false, [path]));
                }
            }
        }
        return groups.Select(g => new DropGroup(g.Folder, g.IsFolder, g.Paths)).ToList();
    }

    /// <summary>追加済みのもの（同じドロップの中の重複も）を除く</summary>
    public static (List<DropGroup> Groups, List<string> Repeated) RemoveDuplicates(
        IEnumerable<DropGroup> groups, IEnumerable<string> existing)
    {
        var seen = existing.ToHashSet(StringComparer.OrdinalIgnoreCase);
        var repeated = new List<string>();
        var result = new List<DropGroup>();
        foreach (var group in groups)
        {
            var kept = new List<string>();
            foreach (var path in group.Paths) (seen.Add(path) ? kept : repeated).Add(path);
            if (kept.Count > 0) result.Add(group with { Paths = kept });
        }
        return (result, repeated);
    }

    /// <summary>対象の候補を集める。フォルダは中まで辿る（隠し・システム・リンク・写真ライブラリの中は除く）</summary>
    public static List<string> CollectFiles(IEnumerable<string> paths)
    {
        var files = new List<string>();
        foreach (var path in paths)
        {
            if (Directory.Exists(path)) Walk(new DirectoryInfo(path), files);
            else if (File.Exists(path)) files.Add(path);
        }
        return files;
    }

    private static void Walk(DirectoryInfo dir, List<string> files)
    {
        FileSystemInfo[] entries;
        try
        {
            entries = dir.GetFileSystemInfos();
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            SafeFile.Warn?.Invoke($"フォルダを読めませんでした: {dir.FullName} — {e.Message}");
            return;
        }
        foreach (var entry in entries)
        {
            if (entry.Name.StartsWith('.') || (entry.Attributes & (FileAttributes.Hidden | FileAttributes.System)) != 0
                || EmptyFolders.IsLink(entry)) continue;
            if (entry is FileInfo) files.Add(entry.FullName);
            else if (entry is DirectoryInfo sub && !EmptyFolders.PackageExtensions.Contains(sub.Extension)) Walk(sub, files);
        }
    }
}
