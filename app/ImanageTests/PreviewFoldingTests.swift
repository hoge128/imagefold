import Foundation
import Testing

/// プレビューで、実際には同じフォルダに入るもの（SONY と Sony）をまとめるテスト
/// （formal/Imanage/PreviewTree.lean の `counterexample_case_merge`）
@Suite struct PreviewFoldingTests {
    let fm = FileManager.default

    func tempDir() throws -> URL {
        let u = fm.temporaryDirectory.appendingPathComponent("imanage-fold-\(UUID().uuidString)")
        try fm.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    @Test func 大文字小文字だけ違うフォルダはまとめる() throws {
        let root = try tempDir()
        #expect(!PreviewFolding.isCaseSensitive(at: root))  // 既定の APFS
        let out = PreviewFolding.displayComponents(
            relativeDirs: ["SONY/ILCE-7M4/jpg", "Sony/XQ-DQ44/jpg", "SONY/ILCE-7M4/raw"], destRoot: root)
        #expect(out == [["SONY", "ILCE-7M4", "jpg"], ["SONY", "XQ-DQ44", "jpg"], ["SONY", "ILCE-7M4", "raw"]])
    }

    @Test func 出力先に既にあるフォルダの名前で表示する() throws {
        let root = try tempDir()
        try fm.createDirectory(at: root.appendingPathComponent("Sony/jpg"), withIntermediateDirectories: true)
        let out = PreviewFolding.displayComponents(relativeDirs: ["SONY/JPG", "Sony/jpg"], destRoot: root)
        #expect(out == [["Sony", "jpg"], ["Sony", "jpg"]])
    }

    @Test func 正規化の違いもまとめる() throws {
        let root = try tempDir()
        let nfc = "ガ"                    // U+30AC
        let nfd = "\u{30AB}\u{3099}"      // カ + 濁点
        let out = PreviewFolding.displayComponents(relativeDirs: [nfc, nfd], destRoot: root)
        #expect(out[0] == out[1])
    }

    @Test func 別の名前はまとめない() throws {
        let root = try tempDir()
        let out = PreviewFolding.displayComponents(relativeDirs: ["SONY/a", "Canon/a", ""], destRoot: root)
        #expect(out == [["SONY", "a"], ["Canon", "a"], []])
    }

    @Test func 出力先がまだ無くても親のボリュームで判断する() {
        let root = fm.temporaryDirectory.appendingPathComponent("imanage-none-\(UUID().uuidString)/x/y")
        #expect(!PreviewFolding.isCaseSensitive(at: root))
        let out = PreviewFolding.displayComponents(relativeDirs: ["SONY", "sony"], destRoot: root)
        #expect(out == [["SONY"], ["SONY"]])
    }
}
