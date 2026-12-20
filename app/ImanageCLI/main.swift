import Foundation

// MARK: - imanage コマンド
// アプリ（app/Imanage/Core・Models）と同じ処理を、端末やスクリプトから使う。
// 画面の代わりに、振り分け先の表示・確認・結果の出力だけをここで行う。

// MARK: 止める合図（Ctrl-C など）

/// 受け取った合図の数。合図の処理の中では、これを増やすことしかしない
nonisolated(unsafe) var stopSignals: sig_atomic_t = 0

/// 実行中の合図は「処理中の 1 件を終えてから止める」。2 回目はすぐに終わる
func installStopHandler() {
    for sig in [SIGINT, SIGTERM, SIGHUP] {
        var old = sigaction()
        sigaction(sig, nil, &old)
        // nohup などで無視するよう指定されている合図は、そのまま無視する
        if unsafeBitCast(old.__sigaction_u.__sa_handler, to: Int.self) == unsafeBitCast(SIG_IGN, to: Int.self) { continue }
        var new = sigaction()
        new.__sigaction_u.__sa_handler = { sig in
            if stopSignals > 0 { _exit(128 + sig) }
            stopSignals += 1
        }
        new.sa_flags = SA_RESTART  // 書き込みの途中のシステムコールを失敗させない
        sigaction(sig, &new, nil)
    }
}

// MARK: 出力

/// 端末への指示になりうる文字（制御文字と、文字の向きを変える文字）か。
/// ファイル名や写真のカメラ名は他人が自由に付けられるので、そのまま表示しない
func isUnsafe(_ c: Unicode.Scalar) -> Bool {
    c.properties.generalCategory == .control || c.properties.isBidiControl || ["\u{2028}", "\u{2029}"].contains(c)
}

/// パスなどを、端末に出してよい形にする
func shown(_ text: String, keepsNewlines: Bool = false) -> String {
    var out = String.UnicodeScalarView()
    for c in text.unicodeScalars {
        if isUnsafe(c), !(keepsNewlines && c == "\n") {
            out.append(contentsOf: "\\u{\(String(c.value, radix: 16))}".unicodeScalars)
        } else { out.append(c) }
    }
    return String(out)
}

/// JSON では、読み戻すと元のパスになる書き方（\uXXXX）にする。改行は整形のためのものだけ
func shownJSON(_ data: Data) -> String {
    var out = String.UnicodeScalarView()
    for c in String(decoding: data, as: UTF8.self).unicodeScalars {
        if isUnsafe(c), c != "\n" { out.append(contentsOf: String(format: "\\u%04x", c.value).unicodeScalars) } else { out.append(c) }
    }
    return String(out)
}

func note(_ text: String) { FileHandle.standardError.write(Data((shown(text, keepsNewlines: true) + "\n").utf8)) }

func finish(_ code: Int32, _ message: String, json: Bool, status: String, _ extra: [String: Any] = [:]) -> Never {
    if json {
        var d = extra
        d["status"] = status
        d["message"] = message
        let data = (try? JSONSerialization.data(withJSONObject: d, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])) ?? Data()
        FileHandle.standardOutput.write(Data((shownJSON(data) + "\n").utf8))
    } else if code == 0 {
        print(shown(message, keepsNewlines: true))
    } else {
        note(message)
    }
    exit(code)
}

/// 続けてよければ true。端末でなければ尋ねられないので false
func confirm(_ question: String) -> Bool {
    guard isatty(STDIN_FILENO) == 1 else { return false }
    FileHandle.standardError.write(Data((question + " [y/N]: ").utf8))
    return readLine()?.trimmingCharacters(in: .whitespaces).lowercased() == "y"
}

let needsYes = L("何も動かしていません。実行するには -y を付けてください", "Nothing was changed. Add -y to run")
let cancelled = L("中止しました。何も動かしていません", "Cancelled. Nothing was changed")

// MARK: 取り消し

func undo(_ o: Options) -> Never {
    func done(_ code: Int32, _ message: String, _ status: String, _ extra: [String: Any] = [:]) -> Never {
        finish(code, message, json: o.json, status: status, extra)
    }
    guard let op = journalFile.latestLive() else {
        done(0, String(localized: "取り消す操作がありません"), "nothing")
    }
    let photos = op.journal.actions.filter { $0.type == "move" || $0.type == "copy" }
    let list = photos.map { ["type": $0.type, "from": $0.dest ?? "", "to": $0.src ?? ""] }
    func skipOperation() -> Never {
        do { try journalFile.markUndone(op: op.id) } catch {
            done(1, String(localized: "操作の記録を書けないため、とばせませんでした"), "failed")
        }
        done(0, String(localized: "操作を 1 つとばしました。写真は動かしていません"), "skipped")
    }
    if let volume = op.journal.missingVolume() {
        if o.skip, !o.dryRun { skipOperation() }
        note(String(format: String(localized: "ディスク「%@」がつながっていないため、取り消せません。つないでから、もう一度お試しください"), volume))
        if !o.json, !o.dryRun, !o.yes, confirm(L("このディスクをもうつながない場合は、この操作をとばせます（写真は動かしません）。とばしますか？",
                                  "If you will not connect this disk again, you can skip this operation (no photos are moved). Skip it?")) {
            skipOperation()
        }
        done(1, L("もうつながない場合は: imanage --undo --skip", "If the disk is gone for good: imanage --undo --skip"),
             "blocked", ["missing_disk": volume])
    }
    if o.skip { done(2, L("使ったディスクはつながっています。--skip を外すと取り消せます", "The disk is connected. Remove --skip to undo"), "failed") }

    if !o.json {
        print(L("取り消す操作: 写真 \(photos.count) 件", "Operation to undo: \(photos.count) photo(s)"))
        for a in photos.prefix(5) {
            print(a.type == "copy" ? L("  ゴミ箱へ: \(shown(a.dest ?? ""))", "  To the Trash: \(shown(a.dest ?? ""))")
                                   : "  \(shown(a.dest ?? ""))\n    → \(shown(a.src ?? ""))")
        }
        if photos.count > 5 { print(L("  ほか \(photos.count - 5) 件", "  and \(photos.count - 5) more")) }
    }
    if o.dryRun { done(0, L("何も動かしていません（-n）", "Nothing was changed (-n)"), "planned", ["photos": list]) }
    if !o.yes {
        guard isatty(STDIN_FILENO) == 1, !o.json else { done(2, needsYes, "needs_confirmation", ["photos": list]) }
        guard confirm(L("取り消しますか？", "Undo it?")) else { done(0, cancelled, "cancelled") }
    }
    // 途中で終わっても印は付かないので、もう一度 --undo すれば続きから戻せる
    let r = op.journal.executeUndo()
    var message = ResultMessage.undone(r)
    if r.lostVolume == nil {
        do { try journalFile.markUndone(op: op.id) } catch {
            message += " / " + L("操作の記録を書けませんでした", "could not write the operation record")
        }
    }
    let isComplete = r.lostVolume == nil && r.skipped == 0
    done(isComplete ? 0 : 1, message, isComplete ? "done" : "incomplete", [
        "restored": r.success - r.trashedCopies, "trashed_copies": r.trashedCopies, "kept_copies": r.keptCopies,
        "skipped": r.skipped, "needs_manual_restore": r.needManualRestore, "kept_folders": r.keptDirectories,
    ])
}

// MARK: 振り分け

func organize(_ o: Options) -> Never {
    let fm = FileManager.default
    func done(_ code: Int32, _ message: String, _ status: String, _ extra: [String: Any] = [:]) -> Never {
        finish(code, message, json: o.json, status: status, extra)
    }
    let cwd = URL(fileURLWithPath: fm.currentDirectoryPath).standardizedFileURL
    let urls = (o.inputs.isEmpty ? ["."] : o.inputs).map {
        URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath).standardizedFileURL
    }
    for url in urls {
        guard fm.fileExists(atPath: url.path) else {
            done(2, L("見つかりません: \(shown(url.path))", "Not found: \(shown(url.path))"), "failed")
        }
        // 空フォルダの片付けまで行うので、広すぎる場所は受け付けない
        if ["/", "/Users", "/Volumes", fm.homeDirectoryForCurrentUser.standardizedFileURL.path].contains(url.path) {
            done(2, L("\(url.path) 全体は振り分けられません。写真のあるフォルダを指定してください",
                      "Refusing to organize all of \(url.path). Choose the folder that contains your photos"), "failed")
        }
    }
    let dest = o.destination.map { URL(fileURLWithPath: ($0 as NSString).expandingTildeInPath).standardizedFileURL }

    // 読み取り。途中で Ctrl-C を押されても、まだ何も動かしていない
    let calculator = PathCalculator(config: o.config)
    let groups = InputCollector.removeDuplicates(InputCollector.splitIntoUnitGroups(urls), existing: []).groups
    let showsProgress = isatty(STDERR_FILENO) == 1
    @Sendable func progress(_ label: String, _ n: Int, _ total: Int) {
        guard showsProgress, n % max(1, total / 100) == 0 || n == total else { return }
        FileHandle.standardError.write(Data("\r\(label) \(n)/\(total)\(n == total ? "\n" : "")".utf8))
    }
    let units = groups.map { group in
        let scan = calculator.scanFiles(InputCollector.collectFiles(from: group.urls)) {
            progress(L("読み取り", "Reading"), $0, $1)
        }
        return (group: group, scan: scan, root: InputCollector.computeRootURL(droppedURLs: group.urls))
    }
    let plan = calculator.buildPlan(from: units.map { ($0.scan, dest ?? $0.root) })

    // 表示
    var taken: Set<String> = []
    var counts = ["move": 0, "in_place": 0, "exists": 0]
    var perFolder: [String: Int] = [:]
    let photos = plan.moves.map { m -> [String: String] in
        let to = m.destination.standardizedFileURL.path
        let action = m.source.standardizedFileURL.path == to ? "in_place"
            : fm.fileExists(atPath: to) || !taken.insert(to).inserted ? "exists" : "move"
        counts[action]! += 1
        if action == "move" { perFolder[m.destination.deletingLastPathComponent().path, default: 0] += 1 }
        return ["from": m.source.path, "to": to, "action": action == "move" ? o.mode.rawValue : action]
    }
    let skipped = units.flatMap { $0.scan.skipped }
    let reasons: [(SkipReason, String, String)] = [
        (.unsupportedType, "unsupported_type", L("対象外の種類", "unsupported type")),
        (.noExif, "no_camera_exif", L("カメラの撮影情報なし", "no camera EXIF")),
        (.unreadable, "unreadable", L("読み取れない", "unreadable"))]
    var report: [String: Any] = [
        "mode": o.mode.rawValue, "photos": photos, "to_transfer": counts["move"]!,
        "already_in_place": counts["in_place"]!, "name_exists": counts["exists"]!,
        "left_as_is": skipped.map { s in ["path": s.url.path, "reason": reasons.first { $0.0 == s.reason }!.1] },
    ]
    if !o.json {
        for (dir, n) in perFolder.sorted(by: { $0.key < $1.key }) { print(L("  \(shown(dir))/  \(n) 件", "  \(shown(dir))/  \(n)")) }
        let total = counts["move"]!
        print(o.mode == .copy ? L("コピーする写真: \(total) 件", "Photos to copy: \(total)")
                              : L("移動する写真: \(total) 件", "Photos to move: \(total)"))
        if counts["in_place"]! > 0 { print(L("もう振り分け先にある: \(counts["in_place"]!) 件", "Already in place: \(counts["in_place"]!)")) }
        if counts["exists"]! > 0 { print(L("同じ名前のファイルがあるため残す: \(counts["exists"]!) 件", "Left because the name exists: \(counts["exists"]!)")) }
        for (reason, _, label) in reasons {
            let n = skipped.count { $0.reason == reason }
            if n > 0 { print(L("残す（\(label)）: \(n) 件", "Left (\(label)): \(n)")) }
        }
    }
    guard counts["move"]! > 0 else {
        done(0, o.mode == .copy ? L("コピーする写真はありません", "No photos to copy")
                                : L("動かす写真はありません", "No photos to move"), "nothing", report)
    }
    if o.dryRun { done(0, L("何も動かしていません（-n）", "Nothing was changed (-n)"), "planned", report) }
    if !o.yes {
        guard isatty(STDIN_FILENO) == 1, !o.json else { done(2, needsYes, "needs_confirmation", report) }
        guard confirm(L("実行しますか？", "Continue?")) else { done(0, cancelled, "cancelled") }
    }
    if o.mode == .copy, let s = CopySpace.shortage(for: plan) {
        done(1, String(format: String(localized: "空き容量が足りないため、コピーを始めませんでした（必要 %@ / 空き %@）"),
                       s.needed.formatted(.byteCount(style: .file)), s.available.formatted(.byteCount(style: .file))), "failed", report)
    }

    // 実行
    installStopHandler()
    let op: String
    do { op = try journalFile.begin() } catch {
        done(1, String(localized: "操作の記録を書けないため、振り分けを実行しませんでした"), "failed", report)
    }
    let (result, journal) = FileOrganizer(config: o.config, mode: o.mode).execute(
        plan: plan,
        record: { try journalFile.append(op: op, action: $0) },
        shouldStop: { stopSignals > 0 },
        progress: { progress(L("処理中", "Working"), $0, $1) })

    // 途中で止めたときは、それ以上何も動かさない。今いるフォルダ（とその親）は、空でも残す
    let removed = o.mode == .copy || result.stoppedAfter != nil ? 0 : EmptyDirCleaner.cleanup(
        folderRoots: units.filter(\.group.isFolder).map(\.root),
        trash: {
            if (cwd.path + "/").hasPrefix($0.standardizedFileURL.path + "/") { throw CocoaError(.fileWriteNoPermission) }
            try fm.trashItem(at: $0, resultingItemURL: nil)
        })

    for e in result.errors { note((e.file.map { shown($0.path) + ": " } ?? "") + shown(e.reason)) }
    let changed = journal.actions.contains { $0.type == "move" || $0.type == "copy" }
    report["photos"] = journal.actions.filter { $0.type == "move" || $0.type == "copy" }
        .map { ["from": $0.src ?? "", "to": $0.dest ?? "", "action": $0.type] }
    report["transferred"] = result.movedCount
    report["name_exists"] = result.skippedExisting.count - counts["in_place"]!
    report["errors"] = result.errors.map { ["path": $0.file?.path ?? "", "reason": $0.reason] }
    report["trashed_empty_folders"] = removed
    report["can_undo"] = changed
    if let after = result.stoppedAfter { report["unprocessed"] = plan.moveCount - after }
    if let v = result.lostVolume { report["missing_disk"] = v }

    var message = ResultMessage.organized(result, mode: o.mode, total: plan.moveCount,
                                          removedDirs: removed, leftBehind: plan.skipped.count)
    if changed, !o.json { message += "\n" + L("元に戻すには: imanage --undo", "To undo: imanage --undo") }
    let byUser = result.stoppedAfter != nil && result.lostVolume == nil
    let failed = result.lostVolume != nil || result.ranOutOfSpace || !result.errors.isEmpty
    done(byUser ? 130 : failed ? 1 : 0, message, byUser || result.lostVolume != nil || result.ranOutOfSpace ? "stopped" : failed ? "incomplete" : "done", report)
}

// MARK: 入口

/// リンク（~/.local/bin/imanage）から起動されると、実行ファイルの隣にある訳が見つからない。
/// 本体の場所から起動し直す
func relaunchFromRealPath() {
    var size: UInt32 = 0
    _NSGetExecutablePath(nil, &size)
    var buffer = [CChar](repeating: 0, count: Int(size))
    guard _NSGetExecutablePath(&buffer, &size) == 0, let real = realpath(buffer, nil) else { return }
    defer { free(real) }
    if strcmp(buffer, real) != 0 { execv(real, CommandLine.unsafeArgv) }  // 失敗したら、そのまま続ける
}
relaunchFromRealPath()

setvbuf(stdout, nil, _IOLBF, 0)
/// 操作の履歴。テストでは IMANAGE_STATE_DIR で別の場所にする
let journalFile = ProcessInfo.processInfo.environment["IMANAGE_STATE_DIR"].map {
    JournalFile(url: URL(fileURLWithPath: $0).appendingPathComponent("operations.jsonl"))
} ?? .shared

let arguments = Array(CommandLine.arguments.dropFirst())
do {
    // 設定ファイルが壊れていても、使い方は見られるようにする
    if arguments.contains(where: { ["-h", "--help"].contains($0) }) { print(Options.helpText); exit(0) }
    if arguments == ["--version"] { print("imanage \(imanageVersion)"); exit(0) }
    let options = try Options(arguments, settings: Settings.load())
    if options.version { print("imanage \(imanageVersion)"); exit(0) }
    if options.undo { undo(options) } else { organize(options) }
} catch {
    let message = (error as? UsageError)?.message ?? error.localizedDescription
    finish(2, message + "\n" + L("使い方: imanage --help", "Usage: imanage --help"), json: arguments.contains("--json"), status: "failed")
}
