import SwiftUI

// MARK: - 展開ポリシーと状態モデル

enum ExpandPolicy {
    case all         // ファイルまで表示
    case foldersOnly // フォルダだけ表示（ファイルは隠す）
    case none        // 折りたたむ
}

/// ツリーの展開状態を一元管理する。個別の開閉は overrides に記録し、
/// ポリシー切替（3 ボタン）で overrides をリセットする。
@MainActor
@Observable
final class TreeExpansionModel {
    private var overrides: [String: Bool] = [:]
    var policy: ExpandPolicy

    init(policy: ExpandPolicy) { self.policy = policy }

    func isExpanded(_ node: FolderNode) -> Bool {
        if let v = overrides[node.id] { return v }
        switch policy {
        case .all:         return true
        case .foldersOnly: return !node.subfolders.isEmpty
        case .none:        return false
        }
    }

    /// 個別に開いたフォルダは、「フォルダだけ表示」でもファイルを見せる
    func showsFiles(_ node: FolderNode) -> Bool {
        policy != .foldersOnly || overrides[node.id] == true
    }

    func toggle(_ node: FolderNode) {
        overrides[node.id] = !isExpanded(node)
    }

    func apply(_ p: ExpandPolicy) {
        policy = p
        overrides.removeAll()
    }
}

// MARK: - FolderTreeView
// 1 つのツリーを、見えている行だけ作って表示する。ScrollView の中に置くこと。

private let indentStep: CGFloat = 16
/// シェブロン（幅 12）の中央。縦ガイド線をこの x に揃える。
private let chevronCenter: CGFloat = 6

struct FolderTreeView: View {
    let tree: FolderTree
    let expansion: TreeExpansionModel

    var body: some View {
        // 縦のガイド線を連続させるため行間は 0
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(tree.visibleRows(isExpanded: expansion.isExpanded, showsFiles: expansion.showsFiles)) { row in
                TreeRowView(row: row, expansion: expansion)
            }
        }
    }
}

/// 深さに応じた明示的インデントで階層構造を表示する 1 行。
/// 子（サブフォルダ or ファイル）を持つフォルダはすべて開閉可能。
private struct TreeRowView: View {
    let row: TreeRow
    let expansion: TreeExpansionModel

    var body: some View {
        switch row.content {
        case .folder(let node, let isExpanded): folderRow(node, isExpanded: isExpanded)
        case .file(let leaf):                   fileRow(leaf)
        }
    }

    /// 各インデント階層に通しの縦ガイド線を depth 本ぶん描く（VSCode 風）。
    /// 線はその列に対応する親フォルダのシェブロン（下矢印）中央の x に揃える。
    @ViewBuilder
    private func rails(_ count: Int) -> some View {
        ForEach(Array(0..<max(count, 0)), id: \.self) { _ in
            ZStack(alignment: .leading) {
                Color.clear.frame(width: indentStep)
                Rectangle()
                    .fill(Color.secondary.opacity(0.3))
                    .frame(width: 1)
                    .padding(.leading, chevronCenter)
            }
        }
    }

    private func folderRow(_ node: FolderNode, isExpanded: Bool) -> some View {
        let hasChildren = node.directCount > 0
        return HStack(spacing: 0) {
            rails(row.depth)
            HStack(spacing: 4) {
                // 子を持つフォルダには開閉シェブロンを出す
                if hasChildren {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .frame(width: 12)
                } else {
                    Spacer().frame(width: 12)
                }
                Image(systemName: node.containsFiles ? "folder.fill" : "folder")
                    .foregroundStyle(.tint)
                Text(node.name)
                    .font(.callout.monospaced())
                Spacer()
                Text(String(format: String(localized: "%d 件"), node.directCount))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 3)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if hasChildren { expansion.toggle(node) }
        }
    }

    private func fileRow(_ leaf: FileLeaf) -> some View {
        HStack(spacing: 0) {
            rails(row.depth)
            HStack(spacing: 4) {
                Image(systemName: icon(for: leaf.category))
                    .foregroundStyle(leaf.skipReason != nil
                                     ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.secondary))
                Text(leaf.name)
                    .font(.callout.monospaced())
                    .foregroundStyle(leaf.skipReason != nil
                                     ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.secondary))
                if let reason = leaf.skipReason {
                    skipBadge(reason)
                }
                Spacer()
            }
            .padding(.vertical, 3)
        }
    }

    /// 対象外バッジ。その場に残ることを明示する。
    private func skipBadge(_ reason: SkipReason) -> some View {
        Text(badgeText(reason))
            .font(.caption2)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 1)
            .overlay(Capsule().strokeBorder(Color.secondary.opacity(0.4)))
            .help(String(localized: "振り分け対象外のため、その場に残ります"))
    }

    private func badgeText(_ reason: SkipReason) -> String {
        switch reason {
        case .noExif:          String(localized: "対象外 (EXIFなし)")
        case .unreadable:      String(localized: "対象外 (読み取れません)")
        case .unsupportedType: String(localized: "対象外")
        }
    }

    private func icon(for category: FileCategory?) -> String {
        switch category {
        case .jpg: "photo"
        case .raw: "camera.aperture"
        case .retouch: "paintbrush"
        case .xmp: "doc.badge.gearshape"
        case nil: "doc"
        }
    }
}
