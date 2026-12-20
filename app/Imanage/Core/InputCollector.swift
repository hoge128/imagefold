import Foundation

// MARK: - InputCollector
// 渡されたフォルダ・ファイルから、振り分けの入力を作る（アプリとコマンドで共通）。

enum InputCollector {

    /// ドロップされた URL 群を入力ユニット単位に分割する。
    /// フォルダ → 1 フォルダで 1 グループ / ファイル → 親フォルダごとに 1 グループ。
    /// グループ順はドロップ順（初出順）を保つ。
    static func splitIntoUnitGroups(_ urls: [URL]) -> [DropGroup] {
        let fm = FileManager.default
        var groups: [DropGroup] = []
        var looseIndexByParent: [URL: Int] = [:]

        for url in urls {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                groups.append(DropGroup(folder: url.standardizedFileURL, isFolder: true, urls: [url]))
            } else {
                let parent = url.standardizedFileURL.deletingLastPathComponent()
                if let i = looseIndexByParent[parent] {
                    groups[i].urls.append(url)
                } else {
                    looseIndexByParent[parent] = groups.count
                    groups.append(DropGroup(folder: parent, isFolder: false, urls: [url]))
                }
            }
        }
        return groups
    }

    /// 追加済みの項目（同じドロップの中の重複も含む）を除く。
    /// - Returns: 残った組と、除いた URL
    static func removeDuplicates(
        _ groups: [DropGroup], existing: Set<String>
    ) -> (groups: [DropGroup], repeated: [URL]) {
        var seen = existing
        var repeated: [URL] = []
        var result: [DropGroup] = []
        for var group in groups {
            let urls = group.urls
            group.urls = urls.filter { seen.insert($0.standardizedFileURL.path).inserted }
            if group.urls.count < urls.count {
                let kept = Set(group.urls)
                repeated += urls.filter { !kept.contains($0) }
            }
            if !group.urls.isEmpty { result.append(group) }
        }
        return (result, repeated)
    }

    /// ドロップされた URL 群から「現在」表示のルートを決める。
    /// 単一フォルダ → そのフォルダ自身、それ以外 → 先頭項目の親フォルダ。
    static func computeRootURL(droppedURLs: [URL]) -> URL {
        if droppedURLs.count == 1 {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: droppedURLs[0].path, isDirectory: &isDir),
               isDir.boolValue {
                return droppedURLs[0].standardizedFileURL
            }
        }
        return droppedURLs.first?.standardizedFileURL.deletingLastPathComponent()
            ?? URL(fileURLWithPath: "/")
    }

    /// ドロップされた URL 群から対象ファイルを収集する。
    /// ディレクトリはサブフォルダまで再帰的に辿る（隠しファイル・パッケージ内部は除外）。
    static func collectFiles(from urls: [URL]) -> [URL] {
        var files: [URL] = []
        let fm = FileManager.default
        for url in urls {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                guard let en = fm.enumerator(
                    at: url,
                    includingPropertiesForKeys: [.isRegularFileKey],
                    options: [.skipsHiddenFiles, .skipsPackageDescendants]
                ) else { continue }
                while let child = en.nextObject() as? URL {
                    let isRegular = (try? child.resourceValues(
                        forKeys: [.isRegularFileKey]))?.isRegularFile ?? false
                    if isRegular { files.append(child) }
                }
            } else {
                files.append(url)
            }
        }
        return files
    }
}
