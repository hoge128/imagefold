import Foundation

// MARK: - FileOrganizer
// core.py の date_organize() (行 1027-1052) 移動実行部の移植。
// ポリシー: ファイル削除は絶対に FileManager.removeItem を使わず、
//           必ず BTimeUtils.safeMove または trashItem を使うこと。

struct FileOrganizer: Sendable {
    let config: ImanageConfig
    var mode: TransferMode = .move

    // MARK: - 実行

    /// plan を実行する。進捗は progress(完了数, 総数) で通知。
    /// 戻り値: (結果, ジャーナル)。ジャーナルには mkdir / move（コピーなら copy）を記録済み。
    /// - Parameter record: 行った操作を 1 件ずつ、その場でファイルへ書く（JournalFile.append）。
    ///   書けなければ、それ以上は移動しない（取り消せない移動を増やさないため）。
    func execute(plan: OrganizePlan,
                 record: (Journal.Action) throws -> Void = { _ in },
                 progress: @Sendable (Int, Int) -> Void) -> (OrganizeResult, Journal) {
        var result  = OrganizeResult()
        var journal = Journal()
        let total   = plan.moveCount

        let stopMessage = { (error: Error) in
            String(localized: "操作の記録を書けないため中止しました: \(error.localizedDescription)")
        }
        // 移動ごとに、その移動が属する出力先のルートを使う（出力先は複数ありうる）
        let steps = plan.sections.flatMap { section in section.moves.map { (section.destRoot, $0) } }
        moves: for (index, (destRoot, move)) in steps.enumerated() {
            let destDir = move.destination.deletingLastPathComponent()

            // 新規作成するディレクトリを destRoot から親→子の順ですべて記録する。
            // undo は逆順（子→親）に処理するため空になった階層が順にゴミ箱へ移動できる。
            // （CLI 版は leaf のみ記録するが、ジャーナル形式は互換）
            let newDirs = Self.uncreatedAncestors(of: destDir, upTo: destRoot)
            do {
                try FileManager.default.createDirectory(
                    at: destDir,
                    withIntermediateDirectories: true,
                    attributes: nil
                )
            } catch {
                result.errors.append(String(localized: "ディレクトリ作成失敗: \(destDir.path): \(error.localizedDescription)"))
                progress(index + 1, total)
                continue
            }
            for dir in newDirs {
                journal.recordMkdir(path: dir.path)
                do {
                    try record(journal.actions[journal.actions.count - 1])
                } catch {
                    result.errors.append(stopMessage(error))
                    break moves
                }
            }

            // btime 保持で移動（またはコピー）
            let moved: Bool
            do {
                moved = switch mode {
                case .move: try BTimeUtils.safeMove(from: move.source, to: move.destination)
                case .copy: try BTimeUtils.safeCopy(from: move.source, to: move.destination)
                }
            } catch {
                result.errors.append(mode == .copy
                    ? String(localized: "コピー失敗: \(move.source.path): \(error.localizedDescription)")
                    : String(localized: "移動失敗: \(move.source.path): \(error.localizedDescription)"))
                progress(index + 1, total)
                // 空きがなければ残りも失敗するだけなので、そこで止める
                if Self.isOutOfSpace(error) {
                    result.ranOutOfSpace = true
                    break moves
                }
                continue
            }
            if moved {
                switch mode {
                case .move:
                    journal.recordMove(src: move.source.path, dest: move.destination.path)
                case .copy:
                    journal.recordCopy(src: move.source.path, dest: move.destination.path,
                                       destRoot: destRoot.path)
                }
                result.movedCount += 1
                do {
                    try record(journal.actions[journal.actions.count - 1])
                } catch {
                    result.errors.append(stopMessage(error))
                    progress(index + 1, total)
                    break moves
                }
            } else {
                // 移動先に同名ファイルが存在 → スキップ
                result.skippedExisting.append(move.source)
            }

            progress(index + 1, total)
        }

        return (result, journal)
    }

    private static func isOutOfSpace(_ error: Error) -> Bool {
        let e = error as NSError
        if e.domain == NSCocoaErrorDomain, e.code == NSFileWriteOutOfSpaceError { return true }
        if e.domain == NSPOSIXErrorDomain, e.code == Int(ENOSPC) { return true }
        return (e.userInfo[NSUnderlyingErrorKey] as? Error).map(isOutOfSpace) ?? false
    }

    /// destDir から root まで遡り、まだ存在しないディレクトリを親→子の順で返す。
    /// root の外側へは遡らない。
    private static func uncreatedAncestors(of destDir: URL, upTo root: URL) -> [URL] {
        var missing: [URL] = []
        var current = destDir.standardizedFileURL
        let rootPath = root.standardizedFileURL.path
        while !FileManager.default.fileExists(atPath: current.path) {
            missing.append(current)
            let parent = current.deletingLastPathComponent()
            // root に到達、またはこれ以上遡れない場合は終了
            if current.path == rootPath || parent.path == current.path { break }
            current = parent
        }
        return missing.reversed()
    }
}
