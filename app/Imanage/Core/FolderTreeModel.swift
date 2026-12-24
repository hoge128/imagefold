import Foundation

// MARK: - FolderNode
// Before/After 表示用のフォルダツリーモデル。
// directCount は「第一階層のみ」の件数（直下のサブフォルダ + 直下のファイル）。

struct FolderNode: Identifiable, Sendable {
    let id: String
    let name: String
    var subfolders: [FolderNode]
    var files: [FileLeaf]

    /// 直下にファイルを持つフォルダ（= 末端カテゴリフォルダ）
    var containsFiles: Bool { !files.isEmpty }

    /// 第一階層のみの件数（直下の子の数）
    var directCount: Int { subfolders.count + files.count }
}

struct FileLeaf: Identifiable, Sendable {
    let id: String
    let name: String
    let category: FileCategory?
    /// 振り分け対象外の理由（nil = 対象）
    var skipReason: SkipReason? = nil
}

/// 組み立て済みのツリー。参照型なのは、SwiftUI が「同じもの」と見分けて
/// 再描画を省けるようにするため（2 万件のツリーを比べたり作り直したりしない）。
final class FolderTree: Identifiable, Sendable {
    let rootURL: URL
    let nodes: [FolderNode]
    var id: String { rootURL.path }

    init(rootURL: URL, nodes: [FolderNode]) {
        self.rootURL = rootURL
        self.nodes = nodes
    }
}

// MARK: - 表示行
// 入れ子のビューでは見えない行まで全部作られ、2 万件で画面が固まる。
// 開いているフォルダだけを 1 列の行に直し、LazyVStack が見える行だけを作れるようにする。

struct TreeRow: Identifiable, Sendable {
    enum Content: Sendable {
        case folder(FolderNode, isExpanded: Bool)
        case file(FileLeaf)
    }
    let id: String
    let depth: Int
    let content: Content
}

extension FolderTree {
    /// いま見えるべき行を上から順に並べる（フォルダ → その中のサブフォルダ → ファイル）
    /// showsFiles が false のフォルダは、開いていてもサブフォルダだけを見せる
    func visibleRows(isExpanded: (FolderNode) -> Bool,
                     showsFiles: (FolderNode) -> Bool = { _ in true }) -> [TreeRow] {
        var rows: [TreeRow] = []
        func visit(_ node: FolderNode, depth: Int) {
            let expanded = isExpanded(node)
            rows.append(TreeRow(id: node.id, depth: depth,
                                content: .folder(node, isExpanded: expanded)))
            guard expanded else { return }
            for sub in node.subfolders { visit(sub, depth: depth + 1) }
            guard showsFiles(node) else { return }
            for leaf in node.files {
                rows.append(TreeRow(id: leaf.id, depth: depth + 1, content: .file(leaf)))
            }
        }
        for node in nodes { visit(node, depth: 0) }
        return rows
    }
}

// MARK: - ツリー構築

enum FolderTreeBuilder {

    /// 変更後（To-be）: 出力先ごとに 1 つのツリーを組む
    static func buildDestination(_ plan: OrganizePlan) -> [FolderTree] {
        plan.sections.map {
            FolderTree(rootURL: $0.destRoot, nodes: buildSection($0))
        }
    }

    /// 1 つの出力先について、moves の relativeDir を辿ってツリーを組む
    private static func buildSection(_ plan: PlanSection) -> [FolderNode] {
        let root = MNode(name: "")
        var hasFlatFiles = false  // 空階層 → destRoot 直下に置くファイルがある
        // SONY と Sony のように、実際には同じフォルダに入るものは 1 つにまとめて表示する
        let shown = PreviewFolding.displayComponents(
            relativeDirs: plan.moves.map(\.relativeDir), destRoot: plan.destRoot)
        for (move, components) in zip(plan.moves, shown) {
            if components.isEmpty { hasFlatFiles = true }
            var node = root
            for c in components {
                node = node.child(c)
            }
            node.files.append(FileLeaf(
                id: move.id.uuidString,
                name: move.fileName,
                category: move.category))
        }
        // 空階層: destRoot 直下にファイルが並ぶので destRoot を 1 ノードとして表示する
        if hasFlatFiles {
            let converted = root.toNode(path: plan.destRoot.path)
            let name = plan.destRoot.lastPathComponent.isEmpty ? "/" : plan.destRoot.lastPathComponent
            return [FolderNode(id: plan.destRoot.path, name: name,
                               subfolders: converted.subfolders, files: converted.files)]
        }
        return root.toForest(path: plan.destRoot.path)
    }

    /// 入力ユニットの「現在」ツリー。rootURL（ドラッグしたフォルダ／ファイルの親）を
    /// ルートとし、その配下の実ディスク構造をそのまま表示する。
    static func buildSourceTree(scan: ScanResult, rootURL: URL) -> FolderTree {
        var entries: [(url: URL, category: FileCategory?, skipReason: SkipReason?)] =
            scan.scanned.map { ($0.source.standardizedFileURL, $0.category, nil) }
        entries += scan.skipped.map { ($0.url.standardizedFileURL, nil, $0.reason) }

        let rootComps = Array(rootURL.standardizedFileURL.pathComponents)
        let rootName = rootURL.lastPathComponent.isEmpty ? "/" : rootURL.lastPathComponent
        let root = MNode(name: rootName)
        for entry in entries {
            let parentComps = Array(entry.url.deletingLastPathComponent().pathComponents)
            let rel = parentComps.count >= rootComps.count
                ? Array(parentComps.dropFirst(rootComps.count)) : []
            var node = root
            for c in rel { node = node.child(c) }
            node.files.append(FileLeaf(
                id: entry.url.path, name: entry.url.lastPathComponent,
                category: entry.category, skipReason: entry.skipReason))
        }
        return FolderTree(rootURL: rootURL, nodes: [root.toNode(path: rootURL.path)])
    }

    // 構築用の可変ノード
    private final class MNode {
        let name: String
        var subdirs: [String: MNode] = [:]
        var files: [FileLeaf] = []
        init(name: String) { self.name = name }

        func child(_ key: String) -> MNode {
            if let n = subdirs[key] { return n }
            let n = MNode(name: key)
            subdirs[key] = n
            return n
        }

        func toForest(path: String) -> [FolderNode] {
            subdirs.keys.sorted().map { key in
                subdirs[key]!.toNode(path: path + "/" + key)
            }
        }

        func toNode(path: String) -> FolderNode {
            FolderNode(
                id: path,
                name: name,
                subfolders: toForest(path: path),
                files: files.sorted { $0.name < $1.name })
        }
    }
}
