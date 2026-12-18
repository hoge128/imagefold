import Foundation

/// 振り分け後に、元フォルダに残った空フォルダ（中身が無い／.DS_Store のみ）をゴミ箱へ送る。
/// 深い階層から処理し、子が消えて空になった親も対象にする。
///
/// パッケージ（写真ライブラリ・.app・.bundle など）と隠しフォルダ（.git など）は、
/// それ自身も中身も対象にしない。中の空フォルダはアプリやツールが意味を持たせて
/// 置いているもので、消すと壊れる（formal/Imanage/Cleanup.lean の反例、実機で .git が壊れた）。
/// ポリシー: 削除は removeItem ではなく必ず trashItem（ゴミ箱）で行う。
enum EmptyDirCleaner {
    /// パッケージとして登録されていない環境でも、名前でパッケージとみなす拡張子
    static let packageExtensions: Set<String> = ["photoslibrary", "app", "bundle", "lrdata", "cocatalog"]

    /// パッケージ・隠しフォルダか（名前の先頭のドット、隠し属性、パッケージ属性、拡張子で判定）
    static func isOpaque(_ url: URL) -> Bool {
        if url.lastPathComponent.hasPrefix(".") { return true }
        if packageExtensions.contains(url.pathExtension.lowercased()) { return true }
        let v = try? url.resourceValues(forKeys: [.isPackageKey, .isHiddenKey])
        return v?.isPackage == true || v?.isHidden == true
    }

    /// - Parameter trash: ゴミ箱へ送る処理。テストでは本物のゴミ箱を使わないよう差し替える。
    /// - Returns: ゴミ箱へ送ったフォルダの数
    static func cleanup(
        folderRoots: [URL],
        trash: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }
    ) -> Int {
        let fm = FileManager.default
        var total = 0
        for root in folderRoots {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: root.path, isDirectory: &isDir), isDir.boolValue
            else { continue }

            // ルート配下のディレクトリを収集（ルート自身も含む）。
            // パッケージ・隠しフォルダは、それ自身を対象から外し、中へも降りない。
            var dirs: [URL] = [root.standardizedFileURL]
            let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .isHiddenKey]
            if let en = fm.enumerator(at: root, includingPropertiesForKeys: keys,
                                      options: [.skipsPackageDescendants]) {
                while let u = en.nextObject() as? URL {
                    guard (try? u.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
                    else { continue }
                    if isOpaque(u) {
                        en.skipDescendants()
                        continue
                    }
                    dirs.append(u.standardizedFileURL)
                }
            }
            // 深い順に処理（子を先に消して親を空にする）
            dirs.sort { $0.pathComponents.count > $1.pathComponents.count }
            for dir in dirs {
                let items = (try? fm.contentsOfDirectory(atPath: dir.path)) ?? ["(読めない)"]
                let meaningful = items.filter { $0 != ".DS_Store" }
                if meaningful.isEmpty {
                    if (try? trash(dir)) != nil { total += 1 }
                }
            }
        }
        return total
    }
}
