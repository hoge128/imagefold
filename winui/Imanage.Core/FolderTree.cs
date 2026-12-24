namespace Imanage.Core;

/// <param name="Id">ツリーの中で一意（フォルダはそのパス）。開閉の状態を覚えるのに使う</param>
public sealed record FolderNode(string Id, string Name, IReadOnlyList<FolderNode> Subfolders, IReadOnlyList<FileLeaf> Files)
{
    /// <summary>直下の子の数</summary>
    public int DirectCount => Subfolders.Count + Files.Count;
}

/// <param name="SkipReason">対象外の理由。対象なら null</param>
public sealed record FileLeaf(string Id, string Name, FileCategory? Category, SkipReason? SkipReason = null);

/// <summary>いま見えるべき 1 行。Folder と File のどちらか一方だけが入る</summary>
public sealed record TreeRow(string Id, int Depth, FolderNode? Folder, bool IsExpanded, FileLeaf? File);

public sealed record FolderTree(string Root, IReadOnlyList<FolderNode> Nodes)
{
    /// <summary>開いているところだけを上から順に並べる（2 万件でも、画面側は見える行だけ作ればよい）</summary>
    /// <param name="showsFiles">false を返すフォルダは、開いていてもサブフォルダだけを見せる。null ならいつも見せる</param>
    public List<TreeRow> VisibleRows(Func<FolderNode, bool> isExpanded, Func<FolderNode, bool>? showsFiles = null)
    {
        var rows = new List<TreeRow>();
        void Visit(FolderNode node, int depth)
        {
            var expanded = isExpanded(node);
            rows.Add(new(node.Id, depth, node, expanded, null));
            if (!expanded) return;
            foreach (var sub in node.Subfolders) Visit(sub, depth + 1);
            if (showsFiles?.Invoke(node) == false) return;
            foreach (var file in node.Files) rows.Add(new(file.Id, depth + 1, null, false, file));
        }
        foreach (var node in Nodes) Visit(node, 0);
        return rows;
    }

    /// <summary>変更後: 出力先ごとに 1 つのツリー</summary>
    public static List<FolderTree> Destination(OrganizePlan plan) => plan.Sections.Select(section =>
    {
        var root = new Builder("");
        var shown = PreviewFolding.DisplayComponents(section.Moves.Select(m => m.RelativeDir), section.DestRoot);
        foreach (var (move, parts) in section.Moves.Zip(shown))
            root.Descend(parts).Files.Add(new(move.Source, move.FileName, move.Category));
        var node = root.Build(section.DestRoot, NameOf(section.DestRoot));
        // 階層が空なら出力先の直下に並ぶので、出力先そのものを 1 つのフォルダとして見せる
        return new FolderTree(section.DestRoot, node.Files.Count > 0 ? [node] : node.Subfolders);
    }).ToList();

    /// <summary>現在: ドロップしたフォルダ（ファイルなら親）から下の、実際の並び</summary>
    public static FolderTree Source(ScanResult scan, string rootPath)
    {
        var root = new Builder("");
        var leaves = scan.Scanned.Select(f => new FileLeaf(f.Source, Path.GetFileName(f.Source), f.Category))
            .Concat(scan.Skipped.Select(f => new FileLeaf(f.Path, Path.GetFileName(f.Path), null, f.Reason)));
        foreach (var leaf in leaves)
        {
            var rel = Path.GetRelativePath(rootPath, Path.GetDirectoryName(leaf.Id)!);
            root.Descend(rel == "." ? [] : rel.Split('\\')).Files.Add(leaf);
        }
        return new(rootPath, [root.Build(rootPath, NameOf(rootPath))]);
    }

    /// <summary>ドライブの直下なら "E:\" をそのまま使う</summary>
    private static string NameOf(string path) => Path.GetFileName(path) is { Length: > 0 } name ? name : path;

    private sealed class Builder(string name)
    {
        private readonly SortedDictionary<string, Builder> _children = new(StringComparer.Ordinal);
        public List<FileLeaf> Files { get; } = [];

        public Builder Descend(IEnumerable<string> parts)
        {
            var node = this;
            foreach (var part in parts)
            {
                if (!node._children.TryGetValue(part, out var child)) node._children[part] = child = new(part);
                node = child;
            }
            return node;
        }

        public FolderNode Build(string path, string? displayName = null) => new(path, displayName ?? name,
            _children.Select(c => c.Value.Build(Path.Join(path, c.Key))).ToList(),
            Files.OrderBy(f => f.Name, StringComparer.Ordinal).ToList());
    }
}
