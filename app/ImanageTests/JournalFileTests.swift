import Foundation
import Testing

/// 操作の履歴ファイル（JournalFile）のテスト。
/// 以前は全件の移動が終わってから 1 つのファイルに上書き保存していたため、途中で落ちると
/// 次の取り消しが 1 つ前の操作を取り消していた（formal/Imanage/JournalFlow.lean の反例）。
@Suite struct JournalFileTests {
    let fm = FileManager.default
    let root: URL
    let file: JournalFile

    init() throws {
        root = fm.temporaryDirectory.appendingPathComponent("imanage-journal-\(UUID().uuidString)")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        file = JournalFile(url: root.appendingPathComponent("state/operations.jsonl"))
    }

    func move(_ s: String, _ d: String) -> Journal.Action {
        Journal.Action(type: "move", src: s, dest: d, path: nil)
    }

    @Test func 取り消すのは未取り消しのうち最新の操作() throws {
        let a = try file.begin()
        try file.append(op: a, action: move("/s/1.jpg", "/d/1.jpg"))
        let b = try file.begin()
        try file.append(op: b, action: move("/s/2.jpg", "/d/2.jpg"))
        #expect(file.latestLive()?.id == b)
        try file.markUndone(op: b)
        #expect(file.latestLive()?.id == a)
        #expect(file.latestLive()?.journal.actions.first?.src == "/s/1.jpg")
        try file.markUndone(op: a)
        #expect(file.latestLive() == nil)
    }

    @Test func 途中で落ちた操作も取り消しの対象になる() throws {
        let a = try file.begin()
        try file.append(op: a, action: move("/s/1.jpg", "/d/1.jpg"))
        // 2 回目の操作: 開始と 1 件目の移動だけ書いたところで落ちた（完了の記録は無い）
        let b = try file.begin()
        try file.append(op: b, action: move("/s/2.jpg", "/d/2.jpg"))
        // 以前の方式では、ここで取り消すと 1 回目の操作（a）が取り消されていた
        #expect(file.latestLive()?.id == b)
        #expect(file.latestLive()?.journal.actions.count == 1)
    }

    @Test func 何も記録していない操作は飛ばす() throws {
        let a = try file.begin()
        try file.append(op: a, action: move("/s/1.jpg", "/d/1.jpg"))
        _ = try file.begin()  // すべてスキップされた操作
        #expect(file.latestLive()?.id == a)
    }

    @Test func 書きかけの行は読み飛ばす() throws {
        let a = try file.begin()
        try file.append(op: a, action: move("/s/1.jpg", "/d/1.jpg"))
        let h = try FileHandle(forWritingTo: file.url)
        try h.seekToEnd()
        try h.write(contentsOf: Data(#"{"t":"action","op":"#.utf8))  // 落ちて途中で切れた行
        try h.close()
        #expect(file.latestLive()?.id == a)
        #expect(file.latestLive()?.journal.actions.count == 1)
    }

    @Test func 古い形式のジャーナルを引き継ぐ() throws {
        try fm.createDirectory(at: file.legacyURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let legacy: [String: Any] = ["version": 1, "undone": false,
                                     "actions": [["type": "move", "src": "/s/old.jpg", "dest": "/d/old.jpg"]]]
        try JSONSerialization.data(withJSONObject: legacy).write(to: file.legacyURL)
        #expect(file.latestLive()?.journal.actions.first?.src == "/s/old.jpg")
        #expect(!fm.fileExists(atPath: file.legacyURL.path))
        #expect(fm.fileExists(atPath: file.legacyURL.appendingPathExtension("migrated").path))
        // 新しい操作の方が新しい
        let b = try file.begin()
        try file.append(op: b, action: move("/s/new.jpg", "/d/new.jpg"))
        #expect(file.latestLive()?.id == b)
        try file.markUndone(op: b)
        #expect(file.latestLive()?.journal.actions.first?.src == "/s/old.jpg")
    }

    @Test func 取り消し済みの古い形式は引き継がない() throws {
        try fm.createDirectory(at: file.legacyURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let legacy: [String: Any] = ["version": 1, "undone": true,
                                     "actions": [["type": "move", "src": "/s/old.jpg", "dest": "/d/old.jpg"]]]
        try JSONSerialization.data(withJSONObject: legacy).write(to: file.legacyURL)
        #expect(file.latestLive() == nil)
    }

    @Test func 操作が多くなったら古いものから整理する() throws {
        var ids: [String] = []
        for i in 0..<(JournalFile.keepOperations + 5) {
            let id = try file.begin()
            try file.append(op: id, action: move("/s/\(i).jpg", "/d/\(i).jpg"))
            ids.append(id)
        }
        let ops = file.operations()
        #expect(ops.count <= JournalFile.keepOperations + 1)
        #expect(ops.last?.id == ids.last)
    }

    @Test func 記録を書けなくなったらそれ以上移動しない() throws {
        let src = root.appendingPathComponent("src")
        let dst = root.appendingPathComponent("dst")
        try fm.createDirectory(at: src, withIntermediateDirectories: true)
        var moves: [PlannedMove] = []
        for i in 1...3 {
            let u = src.appendingPathComponent("\(i).jpg")
            try Data("\(i)".utf8).write(to: u)
            moves.append(PlannedMove(source: u, destination: dst.appendingPathComponent("D/\(i).jpg"),
                                     category: .jpg, relativeDir: "D"))
        }
        let plan = OrganizePlan(destRoot: dst, moves: moves, skipped: [])
        struct Full: Error {}
        var movesRecorded = 0
        let (result, _) = FileOrganizer(config: ImanageConfig()).execute(plan: plan, record: { a in
            // フォルダ作成と 1 件目の移動までは書けて、2 件目の移動の記録で容量不足になった
            guard a.type == "move" else { return }
            if movesRecorded >= 1 { throw Full() }
            movesRecorded += 1
        }) { _, _ in }
        #expect(result.movedCount == 2)  // 2 件目の移動は行ったが記録できず、そこで止まる
        #expect(fm.fileExists(atPath: src.appendingPathComponent("3.jpg").path))
        #expect(!result.errors.isEmpty)
    }
}
