import Foundation
import Testing

/// コピーでの振り分けと、その取り消しのテスト。formal/Imanage/Copy.lean の性質を実ファイルで確かめる。
/// 取り消しのゴミ箱は作業フォルダ内の trash/ で代用する。
@Suite struct CopyModeTests {
    let fm = FileManager.default
    let root: URL
    let trashDir: URL

    init() throws {
        root = fm.temporaryDirectory.appendingPathComponent("imanage-copy-\(UUID().uuidString)")
        trashDir = root.appendingPathComponent("trash")
        try fm.createDirectory(at: trashDir, withIntermediateDirectories: true)
    }

    func fakeTrash(_ url: URL) throws {
        try fm.moveItem(at: url, to: trashDir.appendingPathComponent("\(UUID().uuidString)-\(url.lastPathComponent)"))
    }

    var src: URL { root.appendingPathComponent("S/a.jpg") }
    var dest: URL { root.appendingPathComponent("D/SONY/jpg/a.jpg") }

    func write(_ text: String, _ url: URL) throws {
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: false, encoding: .utf8)
    }

    func text(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }

    func plan() -> OrganizePlan {
        OrganizePlan(destRoot: root.appendingPathComponent("D"),
                     moves: [PlannedMove(source: src, destination: dest, category: .jpg, relativeDir: "SONY/jpg")],
                     skipped: [])
    }

    func copy(record: (Journal.Action) throws -> Void = { _ in }) -> (OrganizeResult, Journal) {
        FileOrganizer(config: .default, mode: .copy).execute(plan: plan(), record: record) { _, _ in }
    }

    /// 書きかけのファイルが残っていない
    func noLeftovers() -> Bool {
        let names = (fm.enumerator(atPath: root.path)?.allObjects as? [String]) ?? []
        return !names.contains { $0.hasSuffix(".partial") }
    }

    @Test func 元の写真を残し_作成日時も揃える() throws {
        try write("photo", src)
        let taken = timespec(tv_sec: 1_500_000_000, tv_nsec: 123_456_789)
        try BTimeUtils.setBirthTime(atPath: src.path, to: taken)
        let before = BTimeUtils.stamp(atPath: src.path)

        let (result, journal) = copy()

        #expect(result.movedCount == 1 && result.errors.isEmpty)
        #expect(text(src) == "photo" && text(dest) == "photo")
        #expect(BTimeUtils.stamp(atPath: src.path) == before)
        for url in [src, dest] {
            let b = try #require(BTimeUtils.getBirthTime(atPath: url.path))
            #expect(b.tv_sec == taken.tv_sec && b.tv_nsec == taken.tv_nsec)
        }
        #expect(journal.actions.map(\.type) == ["mkdir", "mkdir", "mkdir", "copy"])
        #expect(noLeftovers())
    }

    @Test func 同名ファイルは上書きしない() throws {
        try write("new", src)
        try write("old", dest)
        let (result, journal) = copy()
        #expect(result.movedCount == 0 && result.skippedExisting == [src])
        #expect(text(dest) == "old" && text(src) == "new")
        #expect(journal.actions.isEmpty)
        #expect(noLeftovers())
    }

    @Test func 同じコピーを二度しても増えない() throws {
        try write("photo", src)
        _ = copy()
        let (second, _) = copy()
        #expect(second.movedCount == 0 && second.skippedExisting.count == 1)
    }

    @Test func ロックされた写真もロックしたままコピーする() throws {
        try write("photo", src)
        chflags(src.path, UInt32(UF_IMMUTABLE))
        defer { chflags(src.path, 0); chflags(dest.path, 0) }
        let (result, journal) = copy()
        #expect(result.movedCount == 1)
        var st = stat()
        #expect(lstat(dest.path, &st) == 0 && st.st_flags & UInt32(UF_IMMUTABLE) != 0)
        #expect(noLeftovers())
        // ゴミ箱へ送れなければ、ロックしたまま残す
        struct Failed: Error {}
        #expect(journal.executeUndo(trash: { _ in throw Failed() }).skipped == 1)
        #expect(lstat(dest.path, &st) == 0 && st.st_flags & UInt32(UF_IMMUTABLE) != 0)
        // 取り消しではコピーだけが動き、元はロックされたまま
        #expect(journal.executeUndo(trash: fakeTrash).trashedCopies == 1)
        #expect(!fm.fileExists(atPath: dest.path))
        #expect(lstat(src.path, &st) == 0 && st.st_flags & UInt32(UF_IMMUTABLE) != 0)
    }

    @Test func 失敗しても書きかけを残さない() throws {
        try write("photo", src)
        try fm.takeAway(src)  // 元が途中で無くなった
        let (result, journal) = copy()
        #expect(result.errors.count == 1 && result.movedCount == 0)
        // どの写真が、なぜ失敗したかを残す
        #expect(result.errors.first?.file == src && result.errors.first?.reason.isEmpty == false)
        #expect(!journal.actions.contains { $0.type == "copy" })
        #expect(noLeftovers())
    }

    @Test func 取り消すとコピーだけをゴミ箱へ送る() throws {
        try write("photo", src)
        let (_, journal) = copy()
        let r = journal.executeUndo(trash: fakeTrash)
        #expect(r.success == 1 && r.trashedCopies == 1 && r.keptCopies == 0)
        #expect(text(src) == "photo")
        #expect(!fm.fileExists(atPath: root.appendingPathComponent("D").path))
    }

    @Test func 元の写真が無ければコピーを残す() throws {
        try write("photo", src)
        let (_, journal) = copy()
        try fm.takeAway(src)
        let r = journal.executeUndo(trash: fakeTrash)
        #expect(r.keptCopies == 1 && r.trashedCopies == 0 && r.success == 0)
        #expect(text(dest) == "photo")
    }

    @Test func コピーを編集していれば残す() throws {
        try write("photo", src)
        let (_, journal) = copy()
        try write("photo+rating", dest)
        let r = journal.executeUndo(trash: fakeTrash)
        #expect(r.keptCopies == 1 && text(dest) == "photo+rating" && text(src) == "photo")
    }

    @Test func 元を編集していればコピーを残す() throws {
        try write("photo", src)
        let (_, journal) = copy()
        Thread.sleep(forTimeInterval: 0.01)
        try write("PHOTO", src)  // 大きさは同じ
        let r = journal.executeUndo(trash: fakeTrash)
        #expect(r.keptCopies == 1 && text(dest) == "photo")
    }

    @Test func 履歴ファイルから読み戻しても取り消せる() throws {
        try write("photo", src)
        let file = JournalFile(url: root.appendingPathComponent("state/operations.jsonl"))
        let op = try file.begin()
        _ = copy { try file.append(op: op, action: $0) }
        let journal = try #require(file.latestLive()).journal
        #expect(journal.copyRoots.map(\.lastPathComponent) == ["D"])
        #expect(journal.undoTargetDirectories.isEmpty)
        let r = journal.executeUndo(trash: fakeTrash)
        #expect(r.trashedCopies == 1 && text(src) == "photo")
    }

    @Test func 確かめられないコピーは残す() throws {
        // 大きさなどの記録が無い
        try write("photo", src)
        try write("photo", dest)
        var j = Journal()
        j.append(Journal.Action(type: "copy", src: src.path, dest: dest.path, path: nil))
        #expect(j.executeUndo(trash: fakeTrash).keptCopies == 1)
    }

    @Test func 実行と取り消しを繰り返しても同じ結果になる() throws {
        try write("photo", src)
        for _ in 0..<3 {
            let (r, journal) = copy()
            #expect(r.movedCount == 1 && r.errors.isEmpty && text(dest) == "photo")
            #expect(journal.executeUndo(trash: fakeTrash).trashedCopies == 1)
            #expect(text(src) == "photo" && !fm.fileExists(atPath: root.appendingPathComponent("D").path))
        }
    }

    @Test func リンクはリンク先の写真をコピーする() throws {
        try write("photo", root.appendingPathComponent("S/real.jpg"))
        try fm.createSymbolicLink(atPath: src.path, withDestinationPath: "real.jpg")
        let (r, journal) = copy()
        #expect(r.movedCount == 1 && text(dest) == "photo")
        #expect(try fm.attributesOfItem(atPath: dest.path)[.type] as? FileAttributeType == .typeRegular)
        #expect(journal.executeUndo(trash: fakeTrash).trashedCopies == 1)
        #expect(text(src) == "photo")
    }

    @Test func リンク先が無ければ失敗として知らせる() throws {
        try write("other", root.appendingPathComponent("S/other.jpg"))
        try fm.createSymbolicLink(atPath: src.path, withDestinationPath: "nothing.jpg")
        let (r, _) = copy()
        #expect(r.movedCount == 0 && r.errors.count == 1 && noLeftovers())
        #expect(!fm.fileExists(atPath: dest.path))
    }

    @Test(arguments: [10_000_000, 1_000_000_000, 2_000_000_000] as [Int64])
    func 別の形式のディスクで時刻の端数が落ちても取り消せる(unit: Int64) throws {
        try write("photo", src)
        let (_, journal) = copy()
        // 別のディスクへ移して戻したときのように、元の更新日時の端数を切り捨てる
        let modified = try #require(BTimeUtils.stamp(atPath: src.path)).modified
        setModified(modified - modified % unit, src)
        let r = journal.executeUndo(trash: fakeTrash)
        #expect(r.trashedCopies == 1 && r.keptCopies == 0 && text(src) == "photo")
    }

    /// 2 つの出力先に 3 件と 2 件
    private func stopPlan() throws -> OrganizePlan {
        let sections = try [("D1", 0..<3), ("D2", 3..<5)].map { name, range in
            let destRoot = root.appendingPathComponent(name)
            return PlanSection(destRoot: destRoot, moves: try range.map { i in
                let from = root.appendingPathComponent("S/\(i).jpg")
                try write("photo\(i)", from)
                return PlannedMove(source: from, destination: destRoot.appendingPathComponent("dir\(i)/\(i).jpg"),
                                   category: .jpg, relativeDir: "dir\(i)")
            })
        }
        return OrganizePlan(sections: sections, skipped: [])
    }

    @Test(arguments: [TransferMode.copy, .move], 0...5)
    func 途中で止めると残りに触れず_済んだ分は取り消せる(mode: TransferMode, stopAt: Int) throws {
        let plan = try stopPlan()
        var asked = 0
        var recorded: [Journal.Action] = []
        let (result, journal) = FileOrganizer(config: .default, mode: mode).execute(
            plan: plan, record: { recorded.append($0) },
            shouldStop: { defer { asked += 1 }; return asked == stopAt }) { _, _ in }

        // 5 件すべて終わった後では、止めたことにならない
        #expect(result.stoppedAfter == (stopAt < 5 ? stopAt : nil))
        #expect(result.movedCount == stopAt && result.errors.isEmpty)
        #expect(recorded.count == journal.actions.count)
        for (i, move) in plan.moves.enumerated() {
            #expect(text(move.destination) == (i < stopAt ? "photo\(i)" : nil))
            #expect(text(move.source) == (mode == .move && i < stopAt ? nil : "photo\(i)"))
            // 手を付けていない分のフォルダも作らない
            #expect(fm.fileExists(atPath: move.destination.deletingLastPathComponent().path) == (i < stopAt))
        }
        #expect(noLeftovers())

        // 画面に見せる分は、処理した分と一致する
        let shown = plan.prefix(stopAt)
        #expect(shown.moves == Array(plan.moves.prefix(stopAt)) && shown.moveCount == stopAt)
        #expect(shown.destRoots.count == (stopAt == 0 ? 0 : stopAt <= 3 ? 1 : 2))

        _ = journal.executeUndo(trash: fakeTrash)
        for (i, move) in plan.moves.enumerated() {
            #expect(text(move.source) == "photo\(i)")
            #expect(!fm.fileExists(atPath: move.destination.path))
        }
        #expect(!fm.fileExists(atPath: root.appendingPathComponent("D1").path))
        #expect(!fm.fileExists(atPath: root.appendingPathComponent("D2").path))
    }

    @Test(arguments: [TransferMode.copy, .move])
    func ディスクが外れたら残りに触れずに止める(mode: TransferMode) throws {
        let volumes = root.appendingPathComponent("Volumes")
        let sd = volumes.appendingPathComponent("SD"), d = root.appendingPathComponent("D")
        let moves = try (0..<4).map { i in
            let from = sd.appendingPathComponent("\(i).jpg")
            try write("photo\(i)", from)
            return PlannedMove(source: from, destination: d.appendingPathComponent("x/\(i).jpg"),
                               category: .jpg, relativeDir: "x")
        }
        var asked = 0
        let (result, journal) = FileOrganizer(config: .default, mode: mode, volumesDirectory: volumes.path).execute(
            plan: OrganizePlan(destRoot: d, moves: moves, skipped: []),
            shouldStop: {
                defer { asked += 1 }
                if asked == 2 { try? fm.takeAway(sd) }
                return false
            }) { _, _ in }
        #expect(result.lostVolume == "SD" && result.stoppedAfter == 2 && result.movedCount == 2)
        #expect(result.errors.isEmpty && asked == 3)
        #expect(journal.missingVolume(volumesDirectory: volumes.path) == "SD")
        // つなぎ直せば、済んだ分を取り消せる
        try fm.moveItem(at: sd.appendingPathExtension("gone"), to: sd)
        #expect(journal.executeUndo(trash: fakeTrash).success == 2)
        for (i, move) in moves.enumerated() {
            #expect(text(move.source) == "photo\(i)" && text(move.destination) == nil)
        }
    }

    // MARK: 別のディスクへの移動

    @Test func 別のディスクへは隠しファイルを経て移す() throws {
        try write("photo", src)
        try fm.createDirectory(at: dest.deletingLastPathComponent(), withIntermediateDirectories: true)
        let before = try #require(BTimeUtils.origin(atPath: src.path))
        #expect(try BTimeUtils.moveViaPartial(from: src, to: dest))
        #expect(text(dest) == "photo" && text(src) == nil && noLeftovers())
        #expect(BTimeUtils.origin(atPath: dest.path) == before)
    }

    @Test func 移す間に同名ファイルができたら元へ戻す() throws {
        try write("photo", src)
        try write("other", dest)
        let before = BTimeUtils.origin(atPath: src.path)
        #expect(try !BTimeUtils.moveViaPartial(from: src, to: dest))
        #expect(text(dest) == "other" && text(src) == "photo" && noLeftovers())
        #expect(BTimeUtils.origin(atPath: src.path) == before)
    }

    @Test func 移せなければ元のまま残す() throws {
        try write("photo", src)
        #expect(throws: (any Error).self) {  // 移動先のフォルダが無い
            try BTimeUtils.moveViaPartial(from: src, to: dest)
        }
        #expect(text(src) == "photo" && text(dest) == nil && noLeftovers())
    }

    // MARK: 取り消した後の日時

    private let born: Int64 = 1_600_000_000_987_654_321
    private let changed: Int64 = 1_700_000_000_123_456_789

    /// 移動し、移動先で端数が切り捨てられた状態を作る（ExFAT と同じ）。履歴ファイルから読み直した記録を返す
    private func moveWithTruncatedTimes() throws -> Journal {
        try write("photo", src)
        setModified(changed, src)
        try BTimeUtils.setBirthTime(atPath: src.path, to: timespec(tv_sec: 1_600_000_000, tv_nsec: 987_654_321))
        let file = JournalFile(url: root.appendingPathComponent("log/operations.jsonl"))
        let op = try file.begin()
        _ = FileOrganizer(config: .default).execute(plan: plan(), record: { try file.append(op: op, action: $0) }) { _, _ in }
        setModified(changed - changed % 10_000_000, dest)
        try BTimeUtils.setBirthTime(atPath: dest.path, to: timespec(tv_sec: 1_600_000_000, tv_nsec: 0))
        return try #require(file.latestLive()).journal
    }

    @Test func 移動の取り消しで日時の端数まで戻す() throws {
        #expect(try moveWithTruncatedTimes().executeUndo(trash: fakeTrash).success == 1)
        #expect(BTimeUtils.origin(atPath: src.path) == BTimeUtils.Origin(size: 5, modified: changed, birth: born))
    }

    @Test func 移動の後に編集した写真の更新日時は変えない() throws {
        let journal = try moveWithTruncatedTimes()
        let handle = try FileHandle(forWritingTo: dest)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("!".utf8))
        try handle.close()
        let edited = try #require(BTimeUtils.origin(atPath: dest.path)).modified
        #expect(journal.executeUndo(trash: fakeTrash).success == 1)
        #expect(BTimeUtils.origin(atPath: src.path) == BTimeUtils.Origin(size: 6, modified: edited, birth: born))
    }

    @Test func 日時の記録が無い古い履歴も取り消せる() throws {
        try write("photo", dest)
        let before = BTimeUtils.origin(atPath: dest.path)
        var j = Journal()
        j.recordMove(src: src.path, dest: dest.path)
        #expect(j.executeUndo(trash: fakeTrash).success == 1 && text(src) == "photo")
        #expect(BTimeUtils.origin(atPath: src.path) == before)
    }

    @Test func 止めた後にもう一度実行すると残りだけが進む() throws {
        let plan = try stopPlan()
        var asked = 0
        let organizer = FileOrganizer(config: .default, mode: .copy)
        _ = organizer.execute(plan: plan, shouldStop: { defer { asked += 1 }; return asked == 2 }) { _, _ in }
        let (second, _) = organizer.execute(plan: plan) { _, _ in }
        #expect(second.movedCount == 3 && second.skippedExisting.count == 2 && second.stoppedAfter == nil)
    }

    @Test func 端数の切り捨てでない変化は編集とみなす() {
        let base: Int64 = 1_797_735_065_662_493_961
        let s = { BTimeUtils.Stamp(size: 5, modified: $0) }
        #expect(s(base).matches(size: 5, modified: base))
        #expect(s(1_797_735_065_660_000_000).matches(size: 5, modified: base))
        #expect(!s(base + 10_000_000).matches(size: 5, modified: base))
        #expect(!s(base - 500_000_000).matches(size: 5, modified: base))
        #expect(!s(base).matches(size: 6, modified: base))
    }

    @Test func 外れているディスクを見つける() throws {
        let volumes = root.appendingPathComponent("Volumes").path
        try fm.createDirectory(atPath: volumes + "/SD", withIntermediateDirectories: true)
        var j = Journal()
        j.recordMove(src: volumes + "/SD/a.jpg", dest: "/Users/u/a.jpg")
        #expect(j.missingVolume(volumesDirectory: volumes) == nil)
        j.recordMove(src: volumes + "/SD/b.jpg", dest: volumes + "/Backup/b.jpg")
        #expect(j.missingVolume(volumesDirectory: volumes) == "Backup")
    }

    @Test func 取り消しの途中でディスクが外れたら残りに触れずに止める() throws {
        let volumes = root.appendingPathComponent("Volumes"), disk = volumes.appendingPathComponent("SD")
        let photo = disk.appendingPathComponent("a.jpg"), empty = root.appendingPathComponent("empty")
        try write("photo", photo)
        try fm.createDirectory(at: empty, withIntermediateDirectories: true)
        var j = Journal()
        j.recordMove(src: root.appendingPathComponent("home/a.jpg").path, dest: photo.path)
        j.recordMkdir(path: empty.path)
        // 最初の取り消し（フォルダをゴミ箱へ）の間に外れる
        let r = j.executeUndo(volumesDirectory: volumes.path) { _ in try fm.takeAway(disk) }
        #expect(r.lostVolume == "SD" && r.success == 0 && r.skipped == 0)
        #expect(!fm.fileExists(atPath: root.appendingPathComponent("home").path))
    }

    private func setModified(_ ns: Int64, _ url: URL) {
        let t = timespec(tv_sec: Int(ns / 1_000_000_000), tv_nsec: Int(ns % 1_000_000_000))
        #expect(utimensat(AT_FDCWD, url.path, [t, t], 0) == 0)
    }

    @Test func 同じAPFSの中なら空き容量は問わない() throws {
        try write("photo", src)
        #expect(CopySpace.shortage(for: plan()) == nil)
    }
}

private extension FileManager {
    /// テストの作業フォルダの中だけで使う: 写真が無くなった状態を作る（別名へ移す）
    func takeAway(_ url: URL) throws {
        try moveItem(at: url, to: url.appendingPathExtension("gone"))
    }
}
