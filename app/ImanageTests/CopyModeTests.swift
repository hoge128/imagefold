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
