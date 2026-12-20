import Foundation

// MARK: - PreviewFolding
// プレビュー（変更後のツリー）で、同じフォルダに入るものを 1 つにまとめる。
//
// macOS の既定の APFS は大文字小文字（と Unicode の正規化の違い）を区別しないため、
// メーカー名が `SONY`（ソニーのカメラ）と `Sony`（Xperia）のように違っても、実際には
// 同じフォルダに入る。以前のプレビューは 2 つのフォルダを並べていた
// （formal/Imanage/PreviewTree.lean の `counterexample_case_merge`）。
//
// 移動先は変えず、表示だけを揃える。表示する名前は、出力先に既にあるフォルダの名前、
// 無ければ plan の順で最初に現れた名前（FileOrganizer が作るのはその名前）。
// 大文字小文字を区別するボリュームでは、まとめない。

enum PreviewFolding {

    /// 各 move の relativeDir（"/" 区切り）を、表示用のフォルダ名の列に直す（同じ順で返す）
    static func displayComponents(relativeDirs: [String], destRoot: URL) -> [[String]] {
        let insensitive = !isCaseSensitive(at: destRoot)
        // 親の表示パス + "\0" + 名前の比較キー → 表示する名前
        var chosen: [String: String] = [:]
        // 親の表示パス → 出力先に既にあるフォルダ名（読めなければ空）
        var existing: [String: [String]] = [:]
        // 同じ行き先の写真が多いので、結果は行き先ごとに使い回す
        var done: [String: [String]] = [:]
        return relativeDirs.map { rel in
            if let cached = done[rel] { return cached }
            var shown: [String] = []
            defer { done[rel] = shown }
            for c in rel.split(separator: "/").map(String.init) {
                guard insensitive else { shown.append(c); continue }
                let parent = shown.joined(separator: "/")
                let k = parent + "\u{0}" + key(c)
                if let name = chosen[k] {
                    shown.append(name)
                    continue
                }
                if existing[parent] == nil {
                    let dir = shown.reduce(destRoot) { $0.appendingPathComponent($1) }
                    existing[parent] = (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []
                }
                let name = existing[parent]!.first { key($0) == key(c) } ?? c
                chosen[k] = name
                shown.append(name)
            }
            return shown
        }
    }

    /// 大文字小文字・Unicode の正規化の違いを同一視した比較キー
    static func key(_ s: String) -> String {
        s.precomposedStringWithCanonicalMapping.folding(options: [.caseInsensitive], locale: nil)
    }

    /// destRoot（無ければ、ある所まで親をたどる）のボリュームが大文字小文字を区別するか。
    /// 分からなければ macOS の既定（区別しない）とみなす
    static func isCaseSensitive(at url: URL) -> Bool {
        var u = url.standardizedFileURL
        while !FileManager.default.fileExists(atPath: u.path), u.pathComponents.count > 1 {
            u = u.deletingLastPathComponent()
        }
        let v = try? u.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey])
        return v?.volumeSupportsCaseSensitiveNames ?? false
    }
}
