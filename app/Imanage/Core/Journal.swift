import Foundation

// MARK: - Journal
// journal.py の移植。1 回の操作（振り分け 1 回）の記録と、その取り消し。
// ファイルへの書き方は下の JournalFile（CLI と同じ形式）。
// ポリシー: ファイル削除は絶対に FileManager.removeItem を使わず、
//           必ず FileManager.default.trashItem を使うこと。

// MARK: - UndoResult

struct UndoResult: Sendable {
    var success = 0
    var skipped = 0
    /// trash アクションの件数（ゴミ箱から手動復元が必要）
    var needManualRestore = 0
    /// 作ったフォルダだが、後からファイルが入っていたためゴミ箱へ送らずに残したもの。
    /// ファイルが直接入っているフォルダだけを入れる。中に残したフォルダしか無いために
    /// 残った親フォルダ（jpg/ を残したので残った 20260601/ など）は数えない。
    var keptDirectories: [String] = []
    /// ゴミ箱へ送ったコピーの件数（success にも含まれる）
    var trashedCopies = 0
    /// 残したコピーの件数。元の写真がもう無いか、コピーの後にどちらかの内容が変わっているもの
    var keptCopies = 0
    /// 取り消しの途中で外れたディスクの名前。残りは戻していない
    var lostVolume: String?
}

// MARK: - ConnectedVolumes

/// 振り分けを始めたときにつながっていたディスク。途中で外れたかどうかを見分ける。
/// 外れた直後は /Volumes に空のフォルダがしばらく残るので、有無だけでなくディスクの番号も比べる。
struct ConnectedVolumes: Sendable {
    private let directory: String
    private let devices: [String: dev_t]

    init(paths: some Sequence<String>, directory: String) {
        var devices: [String: dev_t] = [:]
        for name in Set(paths.lazy.compactMap { Self.name(of: $0, in: directory) }) {
            devices[name] = Self.device(of: name, in: directory).device
        }
        self.directory = directory
        self.devices = devices
    }

    /// paths のあるディスクのうち、外れたものの名前
    func lost(in paths: [String]) -> String? {
        paths.lazy.compactMap { Self.name(of: $0, in: directory) }.first { name in
            let now = Self.device(of: name, in: directory)
            // 権限が無くて調べられないだけのものは、外れたとはみなさない
            return now.isMissing || (now.device != nil && now.device != devices[name])
        }
    }

    /// path のあるディスクの名前。内蔵ディスクなど、directory の外なら nil
    static func name(of path: String, in directory: String) -> String? {
        guard path.hasPrefix(directory + "/") else { return nil }
        let name = path.dropFirst(directory.count + 1).prefix { $0 != "/" }
        return name.isEmpty ? nil : String(name)
    }

    private static func device(of name: String, in directory: String) -> (device: dev_t?, isMissing: Bool) {
        var st = stat()
        if stat(directory + "/" + name, &st) == 0 { return (st.st_dev, false) }
        return (nil, errno == ENOENT)
    }
}

// MARK: - Journal

struct Journal: Sendable {

    struct Action: Codable, Sendable {
        var type: String   // "move" | "copy" | "trash" | "sidecar_created" | "mkdir"
        var src: String?
        var dest: String?
        var path: String?  // "copy" では出力先のルート
        // "copy" だけ: コピーした直後の大きさと更新日時（ナノ秒）。
        // 取り消すとき、元の写真とコピーのどちらも変わっていないことを確かめる
        var size: Int64? = nil
        var modified: Int64? = nil
        var srcModified: Int64? = nil
        // "move" だけ: 動かす前の作成日時（ナノ秒）。"move" では size と srcModified も動かす前の値。
        // 取り消すとき、ExFAT などで切り捨てられた日時の端数を戻すのに使う
        var srcBirth: Int64? = nil

        /// 動かす前の日時（"move" で、記録があるときだけ）
        var origin: BTimeUtils.Origin? {
            guard type == "move", let size, let srcModified, let srcBirth else { return nil }
            return BTimeUtils.Origin(size: size, modified: srcModified, birth: srcBirth)
        }
    }

    private(set) var actions: [Action] = []

    // MARK: - 記録

    /// - Parameter origin: 動かす前に調べた日時（動かした後では分からない）
    mutating func recordMove(src: String, dest: String, origin: BTimeUtils.Origin? = nil) {
        actions.append(Action(type: "move",
                              src: (src as NSString).standardizingPath,
                              dest: (dest as NSString).standardizingPath,
                              path: nil,
                              size: origin?.size, srcModified: origin?.modified, srcBirth: origin?.birth))
    }

    mutating func recordCopy(src: String, dest: String, destRoot: String) {
        let from = BTimeUtils.stamp(atPath: src)
        let to = BTimeUtils.stamp(atPath: dest)
        actions.append(Action(type: "copy",
                              src: (src as NSString).standardizingPath,
                              dest: (dest as NSString).standardizingPath,
                              path: (destRoot as NSString).standardizingPath,
                              size: to?.size, modified: to?.modified, srcModified: from?.modified))
    }

    /// ファイルから読んだアクションを足す（JournalFile.operations 用）
    mutating func append(_ action: Action) { actions.append(action) }

    mutating func recordMkdir(path: String) {
        actions.append(Action(type: "mkdir",
                              src: nil,
                              dest: nil,
                              path: (path as NSString).standardizingPath))
    }

    // MARK: - Undo 実行

    /// 操作を逆順に取り消す。journal.py execute_undo と同じロジック。
    /// - move: dest が無い→skip / src が既に有る→skip / それ以外は btime 保持で戻す
    /// - copy: コピーをゴミ箱へ。ただし元の写真がもう無いか、どちらかの内容が変わっていれば残す
    /// - trash: 手動復元が必要な件数としてカウントのみ
    /// - sidecar_created: ファイルが有れば trashItem でゴミ箱へ
    /// - mkdir: 空のディレクトリ（.DS_Store だけのものを含む）なら trashItem でゴミ箱へ（失敗は無視）。
    ///          中にファイルが残っていれば触らない。知らせるのは reportableKept で絞ったものだけ
    /// - Parameter trash: ゴミ箱へ送る処理。テストでは本物のゴミ箱を使わないよう差し替える。
    /// - Parameter volumesDirectory: ディスクがつながる場所（テストで差し替える）
    func executeUndo(
        volumesDirectory: String = "/Volumes",
        trash: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }
    ) -> UndoResult {
        var result = UndoResult()
        var kept: [String] = []
        let paths = actions.flatMap { [$0.src, $0.dest, $0.path] }.compactMap { $0 }
        let volumes = ConnectedVolumes(paths: paths, directory: volumesDirectory)
        for action in actions.reversed() {
            // 外れたまま進めると、戻っていない写真まで「取り消し済み」になる
            if let name = volumes.lost(in: [action.src, action.dest, action.path].compactMap { $0 }) {
                result.lostVolume = name
                break
            }
            switch action.type {
            case "move":
                guard let srcPath  = action.src,
                      let destPath = action.dest else { break }
                let destURL = URL(fileURLWithPath: destPath)
                let srcURL  = URL(fileURLWithPath: srcPath)
                // dest が存在しない → スキップ
                guard FileManager.default.fileExists(atPath: destPath) else {
                    result.skipped += 1
                    break
                }
                // src が既に存在する → スキップ
                guard !FileManager.default.fileExists(atPath: srcPath) else {
                    result.skipped += 1
                    break
                }
                // 親ディレクトリを作成
                let srcDir = srcURL.deletingLastPathComponent()
                try? FileManager.default.createDirectory(at: srcDir,
                                                         withIntermediateDirectories: true)
                do {
                    let moved = try BTimeUtils.safeMove(from: destURL, to: srcURL)
                    if moved {
                        if let origin = action.origin {
                            BTimeUtils.restoreTimes(atPath: srcPath, to: origin)
                        }
                        result.success += 1
                    } else {
                        result.skipped += 1
                    }
                } catch {
                    result.skipped += 1
                }

            case "copy":
                guard let srcPath = action.src, let destPath = action.dest else { break }
                guard FileManager.default.fileExists(atPath: destPath) else {
                    result.skipped += 1
                    break
                }
                guard Self.isUntouchedCopy(action, src: srcPath, dest: destPath) else {
                    result.keptCopies += 1
                    break
                }
                // ポリシー: removeItem 禁止。必ず trashItem を使う。
                // ロックされた写真はコピーにもロックが付き、そのままではゴミ箱へ送れない。
                // 元の写真が残っていることは確かめたので、コピーのロックだけを外す。
                do {
                    try BTimeUtils.withoutLock(atPath: destPath) {
                        try trash(URL(fileURLWithPath: destPath))
                    }
                    result.success += 1
                    result.trashedCopies += 1
                } catch {
                    result.skipped += 1
                }

            case "trash":
                // ゴミ箱に移動済みのファイルは手動復元が必要
                result.needManualRestore += 1

            case "sidecar_created":
                guard let p = action.path else { break }
                let url = URL(fileURLWithPath: p)
                if FileManager.default.fileExists(atPath: p) {
                    // ポリシー: removeItem 禁止。必ず trashItem を使う。
                    if (try? trash(url)) != nil {
                        result.success += 1
                    } else {
                        result.skipped += 1
                    }
                } else {
                    result.skipped += 1
                }

            case "mkdir":
                guard let p = action.path else { break }
                let url = URL(fileURLWithPath: p)
                var isDir: ObjCBool = false
                guard FileManager.default.fileExists(atPath: p, isDirectory: &isDir),
                      isDir.boolValue else { break }
                // 作ったフォルダでも、後から写真などが入っていればゴミ箱へ送らない
                guard Self.isEffectivelyEmpty(directory: p) else {
                    kept.append(p)
                    break
                }
                // ポリシー: removeItem 禁止。必ず trashItem を使う。
                try? trash(url)
                // 失敗は無視（Python 版と同じ）

            default:
                break
            }
        }
        // 最後の 1 件の途中で外れた場合
        if result.lostVolume == nil { result.lostVolume = volumes.lost(in: paths) }
        result.keptDirectories = Self.reportableKept(kept)
        return result
    }

    /// 元の写真が残っていて、元もコピーもコピーした直後のままか。
    /// 確かめられないとき（記録が無い、読めない）は false にして、コピーを残す。
    private static func isUntouchedCopy(_ action: Action, src: String, dest: String) -> Bool {
        guard let size = action.size, let modified = action.modified,
              let srcModified = action.srcModified,
              let from = BTimeUtils.stamp(atPath: src),
              let to = BTimeUtils.stamp(atPath: dest) else { return false }
        return from.matches(size: size, modified: srcModified)
            && to.matches(size: size, modified: modified)
    }

    /// 残したフォルダのうち、知らせるもの（ファイルが直接入っているもの）だけを返す。
    /// 中身が「.DS_Store」と「同じく残したフォルダ」だけのものは、子を残した結果
    /// 空にならなかっただけなので除く。読めないフォルダは念のため知らせる。
    static func reportableKept(_ kept: [String]) -> [String] {
        let keptSet = Set(kept)
        return kept.filter { p in
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: p) else {
                return true
            }
            return names.contains { name in
                !ignorableNames.contains(name)
                    && !keptSet.contains((p as NSString).appendingPathComponent(name))
            }
        }
    }

    /// undo で書き戻す先のディレクトリ（move の src の親）を重複なく返す。
    /// サンドボックス下ではここへの書き込み権限が要るため、実行前に確認する。
    var undoTargetDirectories: [URL] {
        var seen = Set<String>()
        return actions.compactMap { action -> URL? in
            guard action.type == "move", let src = action.src else { return nil }
            let dir = URL(fileURLWithPath: src).deletingLastPathComponent()
            return seen.insert(dir.path).inserted ? dir : nil
        }
    }

    /// この操作で使ったディスクのうち、いま外れているものの名前。
    /// 外れたまま取り消すと、何も戻らないのに「取り消し済み」になり、つなぎ直しても戻せなくなる。
    func missingVolume(volumesDirectory: String = "/Volumes") -> String? {
        var seen = Set<String>()
        for path in actions.flatMap({ [$0.src, $0.dest, $0.path] }).compactMap({ $0 }) {
            guard let name = ConnectedVolumes.name(of: path, in: volumesDirectory),
                  seen.insert(name).inserted else { continue }
            var st = stat()
            // 権限が無くて調べられないだけのものは、外れているとはみなさない
            if stat(volumesDirectory + "/" + name, &st) != 0, errno == ENOENT { return name }
        }
        return nil
    }

    /// コピーの出力先のルート（重複なし）。取り消しでゴミ箱へ送るための書き込み権限が要る
    var copyRoots: [URL] {
        var seen = Set<String>()
        return actions.compactMap { action in
            guard action.type == "copy", let root = action.path, seen.insert(root).inserted
            else { return nil }
            return URL(fileURLWithPath: root)
        }
    }

    /// コピー元のフォルダのうち、権限が無くて元の写真を確かめられないもの（重複なし）。
    /// 写真が無いだけのもの（ENOENT）は含まない。
    var unreadableCopySourceDirectories: [URL] {
        var seen = Set<String>()
        return actions.compactMap { action in
            guard action.type == "copy", let src = action.src else { return nil }
            let dir = URL(fileURLWithPath: src).deletingLastPathComponent()
            guard !seen.contains(dir.path) else { return nil }
            var st = stat()
            guard stat(src, &st) != 0, errno == EPERM || errno == EACCES else { return nil }
            seen.insert(dir.path)
            return dir
        }
    }

    /// Finder が作るだけのファイル。これしか無いフォルダは空とみなす
    private static let ignorableNames: Set<String> = [".DS_Store"]

    /// フォルダの中身が無い（.DS_Store だけの場合も含む）なら true。読めなければ false。
    static func isEffectivelyEmpty(directory path: String) -> Bool {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: path) else {
            return false
        }
        return names.allSatisfy { ignorableNames.contains($0) }
    }
}

// MARK: - JournalFile

/// 操作の履歴ファイル（JSON Lines、1 行 1 記録、追記のみ）。CLI の journal.py と同じ形式。
///
/// - 振り分けを始める **前に** `begin()` で操作の開始を書く。書けなければ実行しない。
/// - 移動・フォルダ作成は、行うたびに `append` で追記する。途中で落ちても、そこまでの記録は残る。
/// - 取り消したら、その操作にだけ `markUndone` で印を付ける。
/// - 取り消すのは「まだ取り消していない操作のうち最新のもの」（`latestLive()`）。
///
/// 以前は全件の移動が終わってから 1 つのファイル（last_operation.json）に上書き保存していたため、
/// 途中終了・保存失敗の後の取り消しが 1 つ前の操作を取り消していた
/// （formal/Imanage/JournalFlow.lean・AppFlow.lean の反例。修正後のモデルは `stepFix`・`stepH`）。
///
/// 行の形: {"t":"begin","op":ID,"at":日時} / {"t":"action","op":ID,"type":…,"src":…,"dest":…,"path":…}
///         （"copy" には "size"・"modified"・"srcModified" も付く。コピーはアプリだけの機能。
///           "move" には、動かす前の "size"・"srcModified"・"srcBirth" も付く。CLI は無視する）
///         / {"t":"undone","op":ID}
struct JournalFile: Sendable {
    let url: URL

    /// 既定の場所: ~/.local/state/imanage/operations.jsonl
    /// App Sandbox 下では homeDirectoryForCurrentUser がアプリのコンテナを返すため、
    /// 実体はコンテナ内に置かれ、CLI とは別のファイルになる。
    static let shared = JournalFile(url: FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent(".local/state/imanage/operations.jsonl"))

    /// 古い形式（1 操作だけを上書き保存していたファイル）
    var legacyURL: URL { url.deletingLastPathComponent().appendingPathComponent("last_operation.json") }

    /// 履歴に残す操作の数。これを超えたら古いものから捨てる（新しい操作を始めるときに整理する）
    static let keepOperations = 30

    struct Operation: Sendable {
        let id: String
        var journal = Journal()
        var undone = false
    }

    enum JournalError: Error { case cannotWrite(String) }

    // MARK: 書く

    /// 操作の開始を書き、その操作の ID を返す。書けなければ throw（呼び出し側は実行しない）。
    func begin() throws -> String {
        migrateLegacyIfNeeded()
        compactIfNeeded()
        let id = UUID().uuidString
        try appendLine(["t": "begin", "op": id, "at": ISO8601DateFormatter().string(from: Date())])
        return id
    }

    func append(op: String, action: Journal.Action) throws {
        var d: [String: Any] = ["t": "action", "op": op, "type": action.type]
        if let v = action.src  { d["src"]  = v }
        if let v = action.dest { d["dest"] = v }
        if let v = action.path { d["path"] = v }
        if let v = action.size { d["size"] = v }
        if let v = action.modified { d["modified"] = v }
        if let v = action.srcModified { d["srcModified"] = v }
        if let v = action.srcBirth { d["srcBirth"] = v }
        try appendLine(d)
    }

    func markUndone(op: String) throws {
        try appendLine(["t": "undone", "op": op])
    }

    // MARK: 読む

    /// すべての操作（古い順）。壊れた行（書きかけで落ちた最後の行など）は読み飛ばす。
    func operations() -> [Operation] {
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        var ops: [Operation] = []
        var index: [String: Int] = [:]
        for line in text.split(separator: "\n") {
            guard let data = line.data(using: .utf8),
                  let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let t = d["t"] as? String, let op = d["op"] as? String
            else { continue }
            switch t {
            case "begin":
                index[op] = ops.count
                ops.append(Operation(id: op))
            case "action":
                guard let i = index[op], let type = d["type"] as? String else { continue }
                ops[i].journal.append(Journal.Action(
                    type: type, src: d["src"] as? String, dest: d["dest"] as? String,
                    path: d["path"] as? String,
                    size: (d["size"] as? NSNumber)?.int64Value,
                    modified: (d["modified"] as? NSNumber)?.int64Value,
                    srcModified: (d["srcModified"] as? NSNumber)?.int64Value,
                    srcBirth: (d["srcBirth"] as? NSNumber)?.int64Value))
            case "undone":
                if let i = index[op] { ops[i].undone = true }
            default:
                continue
            }
        }
        return ops
    }

    /// まだ取り消していない操作のうち最新のもの。何も記録していない操作
    /// （すべてスキップされた・開始直後に終わった）は、取り消すものが無いので飛ばす
    func latestLive() -> Operation? {
        migrateLegacyIfNeeded()
        return operations().last { !$0.undone && !$0.journal.actions.isEmpty }
    }

    // MARK: 内部

    private func appendLine(_ obj: [String: Any]) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        var data = try JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys])
        data.append(0x0A)
        if !fm.fileExists(atPath: url.path) {
            guard fm.createFile(atPath: url.path, contents: nil) else {
                throw JournalError.cannotWrite(url.path)
            }
        }
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: data)
        try handle.synchronize()
    }

    /// 古い形式のファイルが残っていれば、未取り消しの操作を履歴へ移し、古いファイルは名前を変えて残す
    private func migrateLegacyIfNeeded() {
        let fm = FileManager.default
        guard fm.fileExists(atPath: legacyURL.path) else { return }
        if let data = try? Data(contentsOf: legacyURL),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           obj["undone"] as? Bool != true,
           let raw = obj["actions"] as? [[String: Any]], !raw.isEmpty {
            let id = "legacy-" + UUID().uuidString
            do {
                // 既存の履歴より前の操作なので、先頭に置く
                let old = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
                var lines = [try Self.line(["t": "begin", "op": id, "at": "legacy"])]
                for a in raw {
                    var d = a
                    d["t"] = "action"; d["op"] = id
                    lines.append(try Self.line(d))
                }
                try (lines.joined() + old).write(to: url, atomically: true, encoding: .utf8)
            } catch {
                return  // 移せなければ古いファイルはそのまま残す（次回また試す）
            }
        }
        let moved = legacyURL.appendingPathExtension("migrated")
        if fm.fileExists(atPath: moved.path) {
            try? fm.trashItem(at: moved, resultingItemURL: nil)
        }
        try? fm.moveItem(at: legacyURL, to: moved)
    }

    /// 操作が多くなったら、新しい keepOperations 件だけを残して書き直す
    private func compactIfNeeded() {
        let ops = operations()
        guard ops.count > Self.keepOperations else { return }
        let keep = Set(ops.suffix(Self.keepOperations).map(\.id))
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return }
        let kept = text.split(separator: "\n").filter { line in
            guard let data = line.data(using: .utf8),
                  let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let op = d["op"] as? String else { return false }
            return keep.contains(op)
        }
        try? (kept.joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    private static func line(_ obj: [String: Any]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys])
        return String(decoding: data, as: UTF8.self) + "\n"
    }
}
