import Foundation
import Testing

/// 解析の進捗（ScanBoard）。追加のたびに件数を 0 に戻していて「15893 / 1」と表示された
@Suite struct ScanBoardTests {
    @Test func 解析中に追加しても合計が正しい() {
        var board = ScanBoard()
        let big = board.begin()
        board.setTotal(20000, for: big)
        board.advance(big, to: 15893)
        let small = board.begin()
        #expect((board.done, board.total) == (15893, 20000))  // ファイルを集めている途中
        board.setTotal(1, for: small)
        #expect((board.done, board.total) == (15893, 20001))
        // 追加分が先に終わっても、分母は減らない
        board.finish(small)
        #expect((board.done, board.total) == (15894, 20001))
        #expect(board.activeCount == 1 && board.isActive)
        board.finish(big)
        #expect(!board.isActive)
        #expect((board.done, board.total) == (0, 0))
    }

    @Test func 遅れて届いた通知で後退も超過もしない() {
        var board = ScanBoard()
        let a = board.begin()
        board.setTotal(10, for: a)
        board.advance(a, to: 8)
        board.advance(a, to: 3)
        #expect(board.done == 8)
        board.advance(a, to: 99)
        #expect(board.done == 10)
        let b = board.begin()
        board.finish(a)
        board.advance(a, to: 1)
        #expect(board.done == 10)
        board.finish(b)
        board.advance(a, to: 5)
        #expect(board.total == 0 && board.done == 0)
    }
}

/// どの親フォルダの許可をもらうか（FolderGrantPolicy）
@Suite struct FolderGrantPolicyTests {
    @Test func 少なければ確認しない() {
        #expect(FolderGrantPolicy.groupsNeedingFolder(counts: [200], held: 0).isEmpty)
        #expect(FolderGrantPolicy.groupsNeedingFolder(counts: [], held: 0).isEmpty)
    }

    @Test func 多いフォルダから順に収まるまで() {
        #expect(FolderGrantPolicy.groupsNeedingFolder(counts: [201], held: 0) == [0])
        #expect(FolderGrantPolicy.groupsNeedingFolder(counts: [50, 3000, 60], held: 0) == [1])
        #expect(FolderGrantPolicy.groupsNeedingFolder(counts: [150, 150, 150], held: 0) == [0, 1])
    }

    @Test func 前のドロップで持っている分も数える() {
        #expect(FolderGrantPolicy.groupsNeedingFolder(counts: [60], held: 150) == [0])
    }
}

/// 出力先が複数あるプランとツリー
@Suite struct MultiDestinationTests {
    let calc: PathCalculator
    init() {
        var config = ImanageConfig()
        config.hierarchy = ["maker"]
        calc = PathCalculator(config: config)
    }

    func scan(_ paths: [String], maker: String = "SONY") -> ScanResult {
        var exif = ExifFields()
        exif.maker = maker
        return ScanResult(scanned: paths.map {
            ScannedFile(source: URL(fileURLWithPath: $0), exif: exif, category: .jpg, dirName: "jpg")
        }, skipped: [])
    }

    @Test func それぞれ自分の出力先に入る() {
        let small = URL(fileURLWithPath: "/x/small"), big = URL(fileURLWithPath: "/x/big")
        let plan = calc.buildPlan(from: [(scan(["/x/small/a.jpg"]), small),
                                         (scan(["/x/big/b.jpg", "/x/big/c.jpg"]), big)])
        #expect(plan.destRoots == [small, big])
        #expect(plan.moveCount == 3)
        #expect(plan.moves.map(\.destination.path)
                == ["/x/small/SONY/a.jpg", "/x/big/SONY/b.jpg", "/x/big/SONY/c.jpg"])
        let trees = FolderTreeBuilder.buildDestination(plan)
        #expect(trees.map(\.rootURL) == [small, big])
        // 同じ名前のフォルダでも、開閉の状態を分けられるよう id は別になる
        #expect(trees[0].nodes[0].id != trees[1].nodes[0].id)
    }

    @Test func 出力先が同じなら1つにまとまる() {
        let plan = calc.buildPlan(from: [(scan(["/x/a/1.jpg"]), URL(fileURLWithPath: "/out")),
                                         (scan(["/x/b/2.jpg"]), URL(fileURLWithPath: "/out/"))])
        #expect(plan.sections.count == 1)
        #expect(plan.moveCount == 2)
    }

    @Test func 重なる入力でも同じファイルは1回だけ動かす() {
        let a = URL(fileURLWithPath: "/x/a"), sub = URL(fileURLWithPath: "/x/a/sub")
        let plan = calc.buildPlan(from: [(scan(["/x/a/1.jpg", "/x/a/sub/2.jpg"]), a),
                                         (scan(["/x/a/sub/2.jpg"]), sub)])
        #expect(plan.moves.map(\.destination.path) == ["/x/a/SONY/1.jpg", "/x/a/SONY/2.jpg"])
        #expect(plan.destRoots == [a])
    }

    /// 実ファイルで、2 つの出力先への振り分けと取り消し
    @Test func 実行と取り消しで元に戻る() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("imanage-multi-\(UUID().uuidString)").standardizedFileURL
        var inputs: [(scan: ScanResult, destRoot: URL)] = []
        var sources: [String] = []
        for name in ["small", "big"] {
            let dir = root.appendingPathComponent(name)
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            let file = dir.appendingPathComponent("same.jpg")
            try Data(name.utf8).write(to: file)
            sources.append(file.path)
            inputs.append((scan([file.path]), dir))
        }
        let births = sources.map { BTimeUtils.getBirthTime(atPath: $0)!.tv_nsec }
        let plan = calc.buildPlan(from: inputs)
        let (result, journal) = FileOrganizer(config: calc.config).execute(plan: plan) { _, _ in }
        #expect(result.movedCount == 2 && result.errors.isEmpty && result.skippedExisting.isEmpty)
        for name in ["small", "big"] {
            let moved = root.appendingPathComponent("\(name)/SONY/same.jpg").path
            #expect(fm.contents(atPath: moved) == Data(name.utf8))
        }
        // 作ったフォルダは、それぞれの出力先の中だけ
        let made = journal.actions.filter { $0.type == "mkdir" }.compactMap(\.path)
        #expect(made == ["small", "big"].map { root.appendingPathComponent("\($0)/SONY").path })
        let undone = journal.executeUndo()
        #expect(undone.success == 2)
        #expect(sources.map { BTimeUtils.getBirthTime(atPath: $0)!.tv_nsec } == births)
        #expect(zip(["small", "big"], sources).allSatisfy { fm.contents(atPath: $1) == Data($0.utf8) })
    }
}

/// 表示する行（入れ子のビューと同じ順で、開いているところだけ）
@Suite struct TreeRowTests {
    let tree: FolderTree = {
        let scan = ScanResult(
            scanned: ["/r/z.jpg", "/r/b/2.jpg", "/r/a/1.jpg"].map {
                ScannedFile(source: URL(fileURLWithPath: $0), exif: ExifFields(), category: .jpg, dirName: "jpg")
            },
            skipped: [SkippedFile(url: URL(fileURLWithPath: "/r/a/x.jpg"), reason: .unreadable)])
        return FolderTreeBuilder.buildSourceTree(scan: scan, rootURL: URL(fileURLWithPath: "/r"))
    }()

    @Test func 開いている行が上から順に並ぶ() {
        let rows = tree.visibleRows { _ in true }
        #expect(rows.map(\.id) == ["/r", "/r/a", "/r/a/1.jpg", "/r/a/x.jpg", "/r/b", "/r/b/2.jpg", "/r/z.jpg"])
        #expect(rows.map(\.depth) == [0, 1, 2, 2, 1, 2, 1])
    }

    @Test func 閉じたフォルダの中は作らない() {
        #expect(tree.visibleRows { _ in false }.map(\.id) == ["/r"])
        #expect(tree.visibleRows { $0.id != "/r/a" }.map(\.id) == ["/r", "/r/a", "/r/b", "/r/b/2.jpg", "/r/z.jpg"])
    }

    /// /r は写真とサブフォルダの両方を持つ。サブフォルダは見せ、写真だけを隠す
    @Test func 写真を隠してもサブフォルダは見せる() {
        let rows = tree.visibleRows(isExpanded: { !$0.subfolders.isEmpty }, showsFiles: { _ in false })
        #expect(rows.map(\.id) == ["/r", "/r/a", "/r/b"])
    }
}

/// 開けないファイルを「EXIF なし」と呼ばず、Unknown フォルダへも入れない
@Suite struct UnreadableTests {
    @Test func 開けないファイルは読み取れませんになる() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("imanage-unreadable-\(UUID().uuidString)")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        var urls: [URL] = []
        for (name, mode) in [("ok.jpg", 0o644), ("ng.jpg", 0), ("ng.arw", 0), ("ng.xmp", 0), ("ok.arw", 0o644)] {
            let url = root.appendingPathComponent(name)
            try Data("x".utf8).write(to: url)
            try fm.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path)
            urls.append(url)
        }
        let result = PathCalculator(config: ImanageConfig()).scanFiles(urls)
        let reasons = Dictionary(uniqueKeysWithValues: result.skipped.map { ($0.url.lastPathComponent, $0.reason) })
        #expect(reasons == ["ok.jpg": .noExif, "ng.jpg": .unreadable, "ng.arw": .unreadable, "ng.xmp": .unreadable])
        #expect(result.scanned.map(\.source.lastPathComponent) == ["ok.arw"])
    }
}
