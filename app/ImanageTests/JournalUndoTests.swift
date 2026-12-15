import Foundation
import Testing

/// 取り消し（Journal.executeUndo）のテスト。
/// formal/Imanage/Undo.lean の反例（undo が写真の入ったフォルダごとゴミ箱へ送る）と、
/// 修正版 undoFixed の性質（ゴミ箱へ送るのは空のフォルダだけ）を実ファイルで確かめる。
/// 本物のゴミ箱は使わず、作業フォルダ内の trash/ へ移す。
@Suite struct JournalUndoTests {
    let fm = FileManager.default
    let root: URL
    let trashDir: URL

    init() throws {
        root = fm.temporaryDirectory.appendingPathComponent("imanage-tests-\(UUID().uuidString)")
        trashDir = root.appendingPathComponent("trash")
        try fm.createDirectory(at: trashDir, withIntermediateDirectories: true)
    }

    /// 作業フォルダ内の trash/ へ移すだけの「ゴミ箱」
    func fakeTrash(_ url: URL) throws {
        let dst = trashDir.appendingPathComponent("\(UUID().uuidString)-\(url.lastPathComponent)")
        try fm.moveItem(at: url, to: dst)
    }

    func write(_ text: String, _ url: URL) throws {
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: false, encoding: .utf8)
    }

    func trashedNames() throws -> [String] {
        try fm.contentsOfDirectory(atPath: trashDir.path)
    }

    /// S/a.jpg を D/2026/ へ振り分けたときのジャーナル（D/2026 は振り分けで作ったフォルダ）
    func organize() throws -> (src: URL, made: URL, journal: Journal) {
        let src = root.appendingPathComponent("S/a.jpg")
        let made = root.appendingPathComponent("D/2026")
        try write("1", src)
        try fm.createDirectory(at: made, withIntermediateDirectories: true)
        try fm.moveItem(at: src, to: made.appendingPathComponent("a.jpg"))
        var j = Journal()
        j.recordMkdir(path: made.path)
        j.recordMove(src: src.path, dest: made.appendingPathComponent("a.jpg").path)
        return (src, made, j)
    }

    @Test func 普通の取り消しでは作ったフォルダをゴミ箱へ送る() throws {
        let (src, made, j) = try organize()
        let r = j.executeUndo(trash: fakeTrash)
        #expect(r.success == 1)
        #expect(fm.fileExists(atPath: src.path))
        #expect(!fm.fileExists(atPath: made.path))
        #expect(r.keptDirectories.isEmpty)
        #expect(try trashedNames().count == 1)
    }

    @Test func 後から写真を入れたフォルダは残す() throws {
        let (src, made, j) = try organize()
        // 振り分けの後、ユーザーが同じフォルダへ別の写真を入れた
        let later = made.appendingPathComponent("b.jpg")
        try write("2", later)
        let r = j.executeUndo(trash: fakeTrash)
        #expect(fm.fileExists(atPath: src.path))
        #expect(fm.fileExists(atPath: later.path))
        #expect(try String(contentsOf: later, encoding: .utf8) == "2")
        #expect(r.keptDirectories == [(made.path as NSString).standardizingPath])
        #expect(try trashedNames().isEmpty)
    }

    @Test func 後から作られたサブフォルダがあれば残す() throws {
        let (_, made, j) = try organize()
        try fm.createDirectory(at: made.appendingPathComponent("selects"), withIntermediateDirectories: true)
        let r = j.executeUndo(trash: fakeTrash)
        #expect(fm.fileExists(atPath: made.path))
        #expect(r.keptDirectories.count == 1)
    }

    @Test func DS_Storeだけなら空とみなす() throws {
        let (_, made, j) = try organize()
        try write("finder", made.appendingPathComponent(".DS_Store"))
        let r = j.executeUndo(trash: fakeTrash)
        #expect(!fm.fileExists(atPath: made.path))
        #expect(r.keptDirectories.isEmpty)
    }

    @Test func 戻せなかった写真が残るフォルダも残す() throws {
        let (src, made, j) = try organize()
        // 元の場所に同名ファイルができていて戻せない → 写真は D/2026 に残る
        try write("other", src)
        let r = j.executeUndo(trash: fakeTrash)
        #expect(r.skipped == 1)
        #expect(fm.fileExists(atPath: made.appendingPathComponent("a.jpg").path))
        #expect(r.keptDirectories.count == 1)
        #expect(try trashedNames().isEmpty)
    }
    /// S/a.jpg を D/SONY/20260601/jpg/ へ振り分けたときのジャーナル（3 階層とも振り分けで作った）
    func organizeNested() throws -> (top: URL, mid: URL, leaf: URL, journal: Journal) {
        let src = root.appendingPathComponent("S/a.jpg")
        let top = root.appendingPathComponent("D/SONY")
        let mid = top.appendingPathComponent("20260601")
        let leaf = mid.appendingPathComponent("jpg")
        try write("1", src)
        try fm.createDirectory(at: leaf, withIntermediateDirectories: true)
        try fm.moveItem(at: src, to: leaf.appendingPathComponent("a.jpg"))
        var j = Journal()
        j.recordMkdir(path: top.path)
        j.recordMkdir(path: mid.path)
        j.recordMkdir(path: leaf.path)
        j.recordMove(src: src.path, dest: leaf.appendingPathComponent("a.jpg").path)
        return (top, mid, leaf, j)
    }

    func std(_ url: URL) -> String { (url.path as NSString).standardizingPath }

    @Test func 知らせるのは写真が直接残るフォルダだけ() throws {
        let (top, mid, leaf, j) = try organizeNested()
        try write("2", leaf.appendingPathComponent("b.jpg"))
        let r = j.executeUndo(trash: fakeTrash)
        // 3 階層とも残るが、知らせるのは写真が入っている jpg/ だけ
        #expect(fm.fileExists(atPath: leaf.appendingPathComponent("b.jpg").path))
        #expect(fm.fileExists(atPath: mid.path))
        #expect(fm.fileExists(atPath: top.path))
        #expect(r.keptDirectories == [std(leaf)])
        #expect(try trashedNames().isEmpty)
    }

    @Test func 途中のフォルダにもファイルがあればそれも知らせる() throws {
        let (top, mid, leaf, j) = try organizeNested()
        try write("2", leaf.appendingPathComponent("b.jpg"))
        try write("memo", top.appendingPathComponent("memo.txt"))
        let r = j.executeUndo(trash: fakeTrash)
        // mid は jpg/ を残したせいで残っただけなので知らせない
        #expect(r.keptDirectories == [std(leaf), std(top)])
        #expect(!r.keptDirectories.contains(std(mid)))
    }
}
