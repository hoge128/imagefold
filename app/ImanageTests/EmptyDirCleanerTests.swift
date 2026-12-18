import Foundation
import Testing

/// 空フォルダの後片付け（EmptyDirCleaner.cleanup）のテスト。
/// formal/Imanage/Cleanup.lean の反例（写真ライブラリや .git の中の空フォルダを消す）と、
/// 修正版の性質（パッケージ・隠しフォルダの中には触らない）を実ファイルで確かめる。
/// 本物のゴミ箱は使わず、作業フォルダの外側の trash/ へ移す。
@Suite struct EmptyDirCleanerTests {
    let fm = FileManager.default
    let base: URL
    let root: URL
    let trashDir: URL

    init() throws {
        base = fm.temporaryDirectory.appendingPathComponent("imanage-tests-\(UUID().uuidString)")
        root = base.appendingPathComponent("drop")
        trashDir = base.appendingPathComponent("trash")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        try fm.createDirectory(at: trashDir, withIntermediateDirectories: true)
    }

    func fakeTrash(_ url: URL) throws {
        try fm.moveItem(at: url, to: trashDir.appendingPathComponent("\(UUID().uuidString)-\(url.lastPathComponent)"))
    }

    func mkdir(_ rel: String) throws {
        try fm.createDirectory(at: root.appendingPathComponent(rel), withIntermediateDirectories: true)
    }

    func write(_ rel: String) throws {
        let u = root.appendingPathComponent(rel)
        try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try "x".write(to: u, atomically: false, encoding: .utf8)
    }

    func exists(_ rel: String) -> Bool { fm.fileExists(atPath: root.appendingPathComponent(rel).path) }

    @Test func 普通の空フォルダはゴミ箱へ送る() throws {
        try mkdir("a/b")
        try write("c/photo.jpg")
        try write("d/.DS_Store")
        let n = EmptyDirCleaner.cleanup(folderRoots: [root], trash: fakeTrash)
        #expect(!exists("a"))
        #expect(!exists("d"))
        #expect(exists("c/photo.jpg"))
        #expect(n == 3)  // a/b、a、d
    }

    @Test func 写真ライブラリの中の空フォルダには触らない() throws {
        try mkdir("Photos Library.photoslibrary/database/search")
        try mkdir("Photos Library.photoslibrary/resources")
        let n = EmptyDirCleaner.cleanup(folderRoots: [root], trash: fakeTrash)
        #expect(exists("Photos Library.photoslibrary/database/search"))
        #expect(exists("Photos Library.photoslibrary/resources"))
        #expect(n == 0)
    }

    @Test func gitの中の空フォルダには触らない() throws {
        // git は refs/tags などの空フォルダが無いとリポジトリと認識しない
        try mkdir("project/.git/refs/tags")
        try mkdir("project/.git/objects/info")
        try write("project/.git/HEAD")
        _ = EmptyDirCleaner.cleanup(folderRoots: [root], trash: fakeTrash)
        #expect(exists("project/.git/refs/tags"))
        #expect(exists("project/.git/objects/info"))
    }

    @Test func 空のパッケージや隠しフォルダそのものも残す() throws {
        try mkdir("Empty.lrdata")
        try mkdir(".hidden")
        let n = EmptyDirCleaner.cleanup(folderRoots: [root], trash: fakeTrash)
        #expect(exists("Empty.lrdata"))
        #expect(exists(".hidden"))
        #expect(n == 0)
    }

    @Test func 隠しフォルダだけが入ったフォルダは空ではない() throws {
        try mkdir("project/.git/refs")
        _ = EmptyDirCleaner.cleanup(folderRoots: [root], trash: fakeTrash)
        #expect(exists("project/.git/refs"))
        #expect(exists("project"))
    }
}
