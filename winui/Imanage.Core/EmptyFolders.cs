namespace Imanage.Core;

/// <summary>
/// 振り分け後に残った空フォルダをゴミ箱へ送る。深い階層から処理し、子が消えて空になった親も対象にする。
/// 隠しフォルダ（.git など）・写真ライブラリ・リンクは、それ自身にも中身にも触らない
/// （formal/Imanage/Cleanup.lean の反例と cleanupFixed_respects_packages）。
/// </summary>
public static class EmptyFolders
{
    internal static readonly HashSet<string> PackageExtensions =
        new([".photoslibrary", ".app", ".bundle", ".lrdata", ".cocatalog"], StringComparer.OrdinalIgnoreCase);

    /// <summary>OS が作るだけのファイル。これしか無いフォルダは空とみなす</summary>
    private static readonly HashSet<string> Ignorable =
        new(["desktop.ini", "Thumbs.db", ".DS_Store"], StringComparer.OrdinalIgnoreCase);

    /// <returns>ゴミ箱へ送ったフォルダの数</returns>
    public static int Cleanup(IEnumerable<string> roots, Action<string>? trash = null)
    {
        trash ??= RecycleBin.Send;
        return roots.Where(Directory.Exists).Sum(r => Clean(new DirectoryInfo(Path.GetFullPath(r)), trash, isRoot: true));
    }

    private static int Clean(DirectoryInfo dir, Action<string> trash, bool isRoot)
    {
        if (!isRoot && IsOpaque(dir)) return 0;
        var count = 0;
        try
        {
            foreach (var child in dir.GetDirectories()) count += Clean(child, trash, isRoot: false);
            // 「ピクチャ」などの特別なフォルダは、読み取り専用の印が付いている。空でも残す
            var special = (dir.Attributes & (FileAttributes.ReadOnly | FileAttributes.System | FileAttributes.Hidden)) != 0;
            if (dir.Parent is null || special || !IsEffectivelyEmpty(dir.FullName)) return count;
            trash(dir.FullName);
            return count + 1;
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            return count;
        }
    }

    private static bool IsOpaque(DirectoryInfo dir) =>
        dir.Name.StartsWith('.') || PackageExtensions.Contains(dir.Extension)
        || (dir.Attributes & (FileAttributes.Hidden | FileAttributes.System)) != 0 || IsLink(dir);

    internal static bool IsLink(FileSystemInfo info) =>
        info.Attributes.HasFlag(FileAttributes.ReparsePoint) && info.LinkTarget is not null;

    /// <summary>無視してよいファイルを除いた中身。読めなければ null</summary>
    internal static List<string>? MeaningfulEntries(string directory)
    {
        try
        {
            return Directory.EnumerateFileSystemEntries(directory).Where(e => !Ignorable.Contains(Path.GetFileName(e))).ToList();
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            return null;
        }
    }

    /// <summary>中身が無いか。読めなければ false（残す）</summary>
    internal static bool IsEffectivelyEmpty(string directory) => MeaningfulEntries(directory) is { Count: 0 };
}
