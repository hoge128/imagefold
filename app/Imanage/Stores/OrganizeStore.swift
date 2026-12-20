import Foundation
import Observation

// MARK: - InputUnit
// N:1 入力の 1 ユニット。1 回のドロップ（フォルダ or ファイル群）に対応する。

struct InputUnit: Identifiable, Sendable {
    let id: UUID
    /// このユニットでドロップされた元の項目（出力先解決・ルート判定に使う）
    let droppedURLs: [URL]
    /// 「現在」表示のルート（ドラッグしたフォルダ自身、またはファイルの属する親フォルダ）
    let rootURL: URL
    /// EXIF スキャン済みファイル
    let scan: ScanResult
    /// 「現在」のツリー。画面を描くたびに組み直さないよう、スキャンと一緒に作っておく
    let tree: FolderTree

    /// 振り分け対象の件数（scanned のみ。対象外は含まない）
    var targetCount: Int { scan.scanned.count }
    /// 対象外（その場に残る）の件数
    var skippedCount: Int { scan.skipped.count }

    /// フォルダをドラッグした入力か（単一フォルダ → rootURL がそのフォルダ自身になる）。
    /// 空フォルダ掃除はこの場合のみ対象（ファイル直接ドロップ時に親フォルダを消さないため）。
    var isFolderInput: Bool {
        droppedURLs.count == 1 && droppedURLs[0].standardizedFileURL == rootURL
    }
}

// MARK: - OrganizeStore
// ドロップ → プレビュー → 実行 → undo のメイン状態管理。

@MainActor
@Observable
final class OrganizeStore {
    var settings: SettingsStore?

    private(set) var plan: OrganizePlan?
    /// 「変更後」のツリー（出力先ごと）。plan と同時に作り直す
    private(set) var destTrees: [FolderTree] = []
    /// 走っているスキャン（ドロップごとの Task）とその進捗。
    /// Bool 1 つだと、2 回続けてドロップしたとき先に終わったスキャンが false に戻し、
    /// 残りのスキャン中に実行できてしまう（formal/Imanage/AppFlow.lean の反例）
    private(set) var scans = ScanBoard()
    var isScanning: Bool { scans.isActive }
    private(set) var isExecuting = false
    /// 走っている振り分け（取り消しの間は nil）。止めるときに cancel する
    private var executeTask: Task<Void, Never>?
    /// 「止める」を押してから、処理中の 1 件が終わるまでの間
    private(set) var isStopping = false
    /// 止められるのは振り分けの間だけ。取り消しは途中で止めない
    var canStop: Bool { executeTask != nil && !isStopping }
    var isOrganizing: Bool { executeTask != nil }
    /// 実行完了後、結果（Before/After）を表示したまま undo を待つ状態
    private(set) var didExecute = false
    private(set) var lastResult: OrganizeResult?
    private(set) var progressDone = 0
    private(set) var progressTotal = 0
    private(set) var statusMessage: String?

    /// 使ったディスクが外れているため、取り消せない操作
    struct BlockedUndo: Equatable {
        let operationID: String
        let volume: String
    }
    /// nil でない間、つなぐか、とばすかを尋ねる
    var blockedUndo: BlockedUndo?

    /// 入力ユニット（N:1）。各ユニット = 1 回のドロップ。
    /// EXIF スキャン結果を保持するため、階層・出力先変更時は再読込せず再計算できる。
    private(set) var inputUnits: [InputUnit] = []

    /// 履歴ファイルに、まだ取り消していない操作があれば undo 可能（前回起動分も含む）。
    /// ボタンを描くたびに呼ばれる。履歴は 1 件の移動につき 1 行あり、2 万件の操作の後は
    /// 全部読むのに時間がかかるので、ファイルが変わっていなければ前の結果を使う。
    var canUndo: Bool {
        guard !isExecuting else { return false }  // 処理中は履歴が変わり続ける
        let stamp = Self.journalStamp()
        if let undoState, undoState.stamp == stamp { return undoState.live }
        let live = JournalFile.shared.latestLive() != nil
        undoState = (stamp, live)
        return live
    }
    @ObservationIgnored private var undoState: (stamp: [Int], live: Bool)?

    /// 履歴ファイルの大きさと更新時刻（無ければ空）
    nonisolated private static func journalStamp() -> [Int] {
        var st = stat()
        guard stat(JournalFile.shared.url.path, &st) == 0 else { return [] }
        return [Int(st.st_size), st.st_mtimespec.tv_sec, st.st_mtimespec.tv_nsec, Int(st.st_ino)]
    }

    /// 処理が終わったときに、main を止めずに canUndo の結果を用意しておく
    nonisolated private static func readUndoState() async -> (stamp: [Int], live: Bool) {
        let stamp = journalStamp()
        return (stamp, JournalFile.shared.latestLive() != nil)
    }

    // MARK: - Drop & Preview

    /// ドロップ受付。複数のファイル・フォルダに対応する。
    /// フォルダは 1 フォルダ = 1 入力ユニット、ルーズファイルは親フォルダごとに
    /// 1 ユニットにまとめる。ファイルを含むフォルダはサブフォルダまで再帰的に収集する。
    func handleDrop(_ urls: [URL]) {
        guard let settings, !isExecuting else { return }
        if didExecute { reset() }  // 完了後の新規ドロップは作り直し
        // 新規セッション（入力なし）の初回ドロップは既定の出力先を初期選択に反映する。
        // 既定未設定なら何もしない（現在の選択を維持）。同一セッションへの追加では発火しない。
        if inputUnits.isEmpty { settings.applyDefaultAsCurrent() }

        let config = settings.config
        // 許可の確認やファイル収集の間も解析中表示を出す
        let token = scans.begin()
        statusMessage = nil
        Task {
            defer { self.scans.finish(token) }
            // ファイル収集（再帰）・EXIF スキャンはディスク I/O のため main 外で実行
            let allGroups = await Self.splitIntoUnitGroups(urls)

            // 既に追加済みの項目（同一パス）は重複タブにしない
            let existing = Set(inputUnits.flatMap { unit in
                unit.droppedURLs.map { $0.standardizedFileURL.path }
            })
            let (groups, repeated) = await Self.removeDuplicates(allGroups, existing: existing)
            await SecurityScope.release(repeated)
            // サンドボックス下ではドロップで得た権限がその場限りなので、
            // スキャンへ渡す前に確保しておく。個別のファイルが多ければ親フォルダの許可を求める
            let denied = await SecurityScope.shared.acquire(groups)
            let deniedFolders = Set(denied.map(\.folder))

            // 先に全グループのファイルを収集し、進捗バーの分母（総数）を確定させる
            var pending: [(fresh: [URL], files: [URL])] = []
            for group in groups where !deniedFolders.contains(group.folder) {
                let files = await Self.collectFiles(from: group.urls)
                guard !files.isEmpty else { continue }
                pending.append((group.urls, files))
            }
            let total = pending.reduce(0) { $0 + $1.files.count }
            self.scans.setTotal(total, for: token)

            var offset = 0
            var added = 0
            var unreadable = 0
            // 1 件ごとに画面を更新すると 2 万回の再描画になるため、200 回程度に間引く
            let step = max(1, total / 200)
            for (fresh, files) in pending {
                let base = offset
                offset += files.count
                let unit = await Self.makeUnit(dropped: fresh, files: files, config: config) { done, count in
                    guard done % step == 0 || done == count else { return }
                    Task { @MainActor [weak self] in
                        self?.scans.advance(token, to: base + done)
                    }
                }
                unreadable += unit.scan.skipped.count { $0.reason == .unreadable }
                guard !unit.scan.scanned.isEmpty else { continue }
                self.inputUnits.append(unit)
                added += 1
            }

            var notes: [String] = []
            if !denied.isEmpty {
                notes.append(String(
                    format: String(localized: "フォルダへのアクセスが許可されなかったため、%d 件を追加しませんでした"),
                    denied.reduce(0) { $0 + $1.urls.count }))
            }
            if unreadable > 0 {
                notes.append(String(
                    format: String(localized: "読み取れないファイルが %d 件あります（そのまま残します）"), unreadable))
            }
            if added == 0, notes.isEmpty {
                if !repeated.isEmpty {
                    notes.append(String(localized: "既に追加済みの項目のためスキップしました"))
                } else {
                    notes.append(self.inputUnits.isEmpty
                        ? String(localized: "振り分け対象のファイルがありません（対象: カメラ EXIF のある JPG / HEIC / RAW / XMP）")
                        : String(localized: "追加分に振り分け対象のファイルがありません（対象: カメラ EXIF のある JPG / HEIC / RAW / XMP）"))
                }
            } else if !repeated.isEmpty {
                notes.append(String(
                    format: String(localized: "追加済みの %d 件をスキップしました"), repeated.count))
            }
            if !notes.isEmpty { self.statusMessage = notes.joined(separator: " / ") }
            if added > 0 { self.rebuildPlan() }
        }
    }

    /// ドロップされた URL 群を入力ユニット単位に分割する。
    /// フォルダ → 1 フォルダで 1 グループ / ファイル → 親フォルダごとに 1 グループ。
    /// グループ順はドロップ順（初出順）を保つ。
    nonisolated private static func splitIntoUnitGroups(_ urls: [URL]) async -> [DropGroup] {
        let fm = FileManager.default
        var groups: [DropGroup] = []
        var looseIndexByParent: [URL: Int] = [:]

        for url in urls {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                groups.append(DropGroup(folder: url.standardizedFileURL, isFolder: true, urls: [url]))
            } else {
                let parent = url.standardizedFileURL.deletingLastPathComponent()
                if let i = looseIndexByParent[parent] {
                    groups[i].urls.append(url)
                } else {
                    looseIndexByParent[parent] = groups.count
                    groups.append(DropGroup(folder: parent, isFolder: false, urls: [url]))
                }
            }
        }
        return groups
    }

    /// 追加済みの項目（同じドロップの中の重複も含む）を除く。
    /// - Returns: 残った組と、除いた URL
    nonisolated private static func removeDuplicates(
        _ groups: [DropGroup], existing: Set<String>
    ) async -> (groups: [DropGroup], repeated: [URL]) {
        var seen = existing
        var repeated: [URL] = []
        var result: [DropGroup] = []
        for var group in groups {
            let urls = group.urls
            group.urls = urls.filter { seen.insert($0.standardizedFileURL.path).inserted }
            if group.urls.count < urls.count {
                let kept = Set(group.urls)
                repeated += urls.filter { !kept.contains($0) }
            }
            if !group.urls.isEmpty { result.append(group) }
        }
        return (result, repeated)
    }

    /// 入力ユニットを削除する。
    func removeInput(_ id: UUID) {
        guard !isExecuting, !didExecute else { return }
        inputUnits.removeAll { $0.id == id }
        rebuildPlan()
        if inputUnits.isEmpty { statusMessage = nil }
    }

    /// 全入力ユニットから 1 つのプランを組み立てる。
    /// 「ドロップ元と同じ場所」では入力ごとに自分のフォルダの中へ、
    /// 出力先を選んでいればすべてそこへ振り分ける。
    func rebuildPlan() {
        guard let settings, !didExecute, !isExecuting else { return }
        guard !inputUnits.isEmpty else {
            plan = nil
            destTrees = []
            return
        }
        let inputs = inputUnits.compactMap { unit in
            settings.resolveDestRoot(droppedItems: unit.droppedURLs).map { (scan: unit.scan, destRoot: $0) }
        }
        let newPlan = PathCalculator(config: settings.config).buildPlan(from: inputs)
        plan = newPlan
        destTrees = FolderTreeBuilder.buildDestination(newPlan)
    }

    /// 階層・出力先が変わったときの再計算（EXIF 再読込なし）
    func recomputePlan() { rebuildPlan() }

    /// ドロップされた URL 群から「現在」表示のルートを決める。
    /// 単一フォルダ → そのフォルダ自身、それ以外 → 先頭項目の親フォルダ。
    nonisolated private static func computeRootURL(droppedURLs: [URL]) -> URL {
        if droppedURLs.count == 1 {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: droppedURLs[0].path, isDirectory: &isDir),
               isDir.boolValue {
                return droppedURLs[0].standardizedFileURL
            }
        }
        return droppedURLs.first?.standardizedFileURL.deletingLastPathComponent()
            ?? URL(fileURLWithPath: "/")
    }

    /// ドロップされた URL 群から対象ファイルを収集する。
    /// ディレクトリはサブフォルダまで再帰的に辿る（隠しファイル・パッケージ内部は除外）。
    nonisolated private static func collectFiles(from urls: [URL]) async -> [URL] {
        var files: [URL] = []
        let fm = FileManager.default
        for url in urls {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                guard let en = fm.enumerator(
                    at: url,
                    includingPropertiesForKeys: [.isRegularFileKey],
                    options: [.skipsHiddenFiles, .skipsPackageDescendants]
                ) else { continue }
                while let child = en.nextObject() as? URL {
                    let isRegular = (try? child.resourceValues(
                        forKeys: [.isRegularFileKey]))?.isRegularFile ?? false
                    if isRegular { files.append(child) }
                }
            } else {
                files.append(url)
            }
        }
        return files
    }

    nonisolated private static func makeUnit(
        dropped: [URL], files: [URL], config: ImanageConfig,
        progress: @escaping @Sendable (Int, Int) -> Void
    ) async -> InputUnit {
        let scan = PathCalculator(config: config).scanFiles(files, progress: progress)
        let root = computeRootURL(droppedURLs: dropped)
        return InputUnit(id: UUID(), droppedURLs: dropped, rootURL: root, scan: scan,
                         tree: FolderTreeBuilder.buildSourceTree(scan: scan, rootURL: root))
    }

    /// 初期画面（ドロップゾーン）へ戻す
    func reset() {
        plan = nil
        destTrees = []
        didExecute = false
        lastResult = nil
        statusMessage = nil
        inputUnits = []
        // 解析中のドロップがあれば、その許可はまだ使う
        if !isScanning { SecurityScope.shared.releaseSessionFiles() }
    }

    // MARK: - Execute

    func execute() {
        // スキャン中は実行しない。終わっていない入力が「完了」画面に入ってしまう
        guard let plan, let settings, !isExecuting, !isScanning else { return }
        // サンドボックス下では、ドロップで得られる権限はドロップされた項目自身に限られる。
        // 「ドロップ元と同じ場所」でファイル単体をドロップした場合、書き込み先はその親
        // フォルダになり権限がないため、ここで出力先ごとに一度だけユーザーに許可を求める。
        // 1 つでも断られたら、何も動かさずに中止する。
        for destRoot in plan.destRoots {
            guard SecurityScope.shared.ensureAccess(
                to: destRoot,
                message: String(localized: "このフォルダへ写真を振り分けるには、アクセスを許可してください。"))
            else {
                statusMessage = String(localized: "出力先フォルダへのアクセスが許可されなかったため中止しました")
                return
            }
        }
        let config = settings.config
        let mode = settings.transferMode
        // 実行後に空フォルダ掃除の対象にするルート（フォルダをドラッグした入力のみ）
        // コピーでは元のフォルダに触れないので、掃除もしない
        let folderRoots = mode == .copy ? [] : inputUnits.filter { $0.isFolderInput }.map { $0.rootURL }
        isExecuting = true
        progressDone = 0
        progressTotal = plan.moveCount

        executeTask = Task {
            defer {
                self.executeTask = nil
                self.isStopping = false
            }
            if mode == .copy, let shortage = await Self.copyShortage(plan) {
                self.isExecuting = false
                self.statusMessage = String(
                    format: String(localized: "空き容量が足りないため、コピーを始めませんでした（必要 %@ / 空き %@）"),
                    shortage.needed.formatted(.byteCount(style: .file)),
                    shortage.available.formatted(.byteCount(style: .file)))
                return
            }
            // 空き容量を調べている間に止められたら、何も始めない
            if Task.isCancelled {
                self.isExecuting = false
                self.statusMessage = Self.stoppedBeforeStartMessage
                return
            }
            // 始める前に操作の開始を履歴へ書く。書けなければ実行しない
            // （途中で落ちても、そこまでの分を取り消せるようにするため）
            let op: String
            do {
                op = try JournalFile.shared.begin()
            } catch {
                self.isExecuting = false
                self.statusMessage = String(localized: "操作の記録を書けないため、振り分けを実行しませんでした")
                return
            }
            let (result, _) = await Self.run(plan: plan, config: config, mode: mode, op: op) { done, total in
                Task { @MainActor [weak self] in
                    self?.progressDone = done
                    self?.progressTotal = total
                }
            }
            // 移動後、元フォルダ内に残った空フォルダをゴミ箱へ移動する。
            // 途中で止めたときは、それ以上何も動かさない
            let removedDirs = result.stoppedAfter == nil
                ? await Self.cleanupEmptyDirs(folderRoots: folderRoots) : 0
            self.undoState = await Self.readUndoState()
            self.isExecuting = false
            if let done = result.stoppedAfter {
                guard done > 0 else {
                    self.statusMessage = result.lostVolume.map {
                        String(format: String(localized: "ディスク「%@」が外れたため止めました。1 件も処理していません"), $0)
                    } ?? Self.stoppedBeforeStartMessage
                    return
                }
                // 移動先には、処理した分だけを見せる（残りは元の場所にある）
                let finished = plan.prefix(done)
                self.plan = finished
                self.destTrees = FolderTreeBuilder.buildDestination(finished)
            }
            // plan は残したまま完了状態にし、Before/After と undo を表示し続ける
            self.didExecute = true
            self.lastResult = result
            self.statusMessage = Self.summaryMessage(
                result, mode: mode, total: plan.moveCount,
                removedDirs: removedDirs, leftBehind: plan.skipped.count)
        }
    }

    /// 振り分けを途中で止める。処理中の 1 件は最後まで終え、残りには手を付けない。
    /// 済んだ分はそのまま残り、「元に戻す」で取り消せる。
    func stop() {
        guard canStop else { return }
        isStopping = true
        executeTask?.cancel()
    }

    private static var stoppedBeforeStartMessage: String {
        String(localized: "始める前に止めました。写真には触れていません")
    }

    nonisolated private static func copyShortage(_ plan: OrganizePlan) async -> CopySpace.Shortage? {
        CopySpace.shortage(for: plan)
    }

    /// 指定ルート配下の空フォルダをゴミ箱へ移動する（パッケージ・隠しフォルダには触らない）。
    nonisolated private static func cleanupEmptyDirs(folderRoots: [URL]) async -> Int {
        EmptyDirCleaner.cleanup(folderRoots: folderRoots)
    }

    nonisolated private static func run(
        plan: OrganizePlan, config: ImanageConfig, mode: TransferMode, op: String,
        progress: @escaping @Sendable (Int, Int) -> Void
    ) async -> (OrganizeResult, Journal) {
        let organizer = FileOrganizer(config: config, mode: mode)
        return organizer.execute(
            plan: plan,
            record: { try JournalFile.shared.append(op: op, action: $0) },
            shouldStop: { Task.isCancelled },
            progress: progress)
    }

    private static func summaryMessage(_ result: OrganizeResult, mode: TransferMode, total: Int,
                                       removedDirs: Int = 0, leftBehind: Int = 0) -> String {
        var parts = [String(format: mode == .copy
            ? String(localized: "%d 件をコピーしました")
            : String(localized: "%d 件を振り分けました"), result.movedCount)]
        if let done = result.stoppedAfter {
            parts.append(result.lostVolume.map {
                String(format: String(localized: "ディスク「%@」が外れたため途中で止めました（%d 件は未処理）"), $0, total - done)
            } ?? String(format: String(localized: "途中で止めました（%d 件は未処理）"), total - done))
        }
        if result.ranOutOfSpace {
            parts.append(String(localized: "空き容量が足りなくなったため途中で止めました"))
        }
        if !result.skippedExisting.isEmpty {
            parts.append(String(format: mode == .copy
                ? String(localized: "%d 件スキップ（コピー先に同名ファイル）")
                : String(localized: "%d 件スキップ（移動先に同名ファイル）"), result.skippedExisting.count))
        }
        if removedDirs > 0 {
            parts.append(String(format: String(localized: "空フォルダ %d 件をゴミ箱へ"), removedDirs))
        }
        if leftBehind > 0 {
            parts.append(String(format: String(localized: "対象外 %d 件はそのまま残しました"), leftBehind))
        }
        if !result.errors.isEmpty {
            parts.append(String(format: String(localized: "%d 件エラー"), result.errors.count))
        }
        return parts.joined(separator: " / ")
    }

    // MARK: - Undo

    /// 外れたディスクをもうつながないとき、その操作をとばして、それより前の操作を取り消せるようにする。
    /// 写真には触れない。
    func skipBlockedUndo(_ blocked: BlockedUndo) {
        blockedUndo = nil
        guard !isExecuting, JournalFile.shared.latestLive()?.id == blocked.operationID else { return }
        do {
            try JournalFile.shared.markUndone(op: blocked.operationID)
            statusMessage = String(localized: "操作を 1 つとばしました。写真は動かしていません")
        } catch {
            statusMessage = String(localized: "操作の記録を書けないため、とばせませんでした")
        }
    }

    func undo() {
        guard !isExecuting else { return }

        // 履歴のうち、まだ取り消していない最新の操作を取り消す（前回起動分も同じ扱い）
        guard let operation = JournalFile.shared.latestLive() else {
            statusMessage = String(localized: "取り消す操作がありません")
            return
        }
        let journal = operation.journal

        if let volume = journal.missingVolume() {
            statusMessage = String(format: String(localized: "ディスク「%@」がつながっていないため、取り消せません。つないでから、もう一度お試しください"), volume)
            blockedUndo = BlockedUndo(operationID: operation.id, volume: volume)
            return
        }

        // 書き戻し先の親フォルダに権限がないと移動が失敗する。fixed モードで
        // ファイル単体をドロップした場合など、元の場所の権限を持っていないことがある。
        for dir in journal.undoTargetDirectories where !SecurityScope.shared.hasAccess(to: dir) {
            guard SecurityScope.shared.ensureAccess(
                to: dir,
                message: String(localized: "写真を元の場所へ戻すには、このフォルダへのアクセスを許可してください。"))
            else {
                statusMessage = String(localized: "元の場所へのアクセスが許可されなかったため中止しました")
                return
            }
        }

        // コピーの取り消しでは、コピーをゴミ箱へ送る権限と、元の写真が残っているか確かめる権限が要る
        for root in journal.copyRoots where !SecurityScope.shared.hasAccess(to: root) {
            guard SecurityScope.shared.ensureAccess(
                to: root,
                message: String(localized: "コピーを取り消すには、コピー先のフォルダへのアクセスを許可してください。"))
            else {
                statusMessage = String(localized: "コピー先へのアクセスが許可されなかったため中止しました")
                return
            }
        }
        for dir in journal.unreadableCopySourceDirectories where !SecurityScope.shared.hasAccess(to: dir) {
            guard SecurityScope.shared.ensureAccess(
                to: dir,
                message: String(localized: "元の写真が残っているか確かめるため、このフォルダへのアクセスを許可してください。"))
            else {
                statusMessage = String(localized: "元の場所へのアクセスが許可されなかったため中止しました")
                return
            }
        }

        isExecuting = true
        Task {
            let result = await Self.runUndo(journal)
            // 印はこの操作にだけ付ける。付けられなくても、もう一度取り消すと
            // 戻し済みの移動は「スキップ」になるだけなので、写真は動かない
            try? JournalFile.shared.markUndone(op: operation.id)
            self.undoState = await Self.readUndoState()
            self.isExecuting = false
            // 取り消し後: 実行済みフラグだけリセット。plan/inputUnits は保持し
            // BeforeAfterView（適用前/後の比較）は表示したまま再ドロップを受け付ける。
            self.didExecute = false
            self.lastResult = nil
            // 処理中に終わったスキャンの入力も含めて、プレビューを入力と揃え直す
            self.rebuildPlan()
            var parts = [result.trashedCopies > 0
                ? String(format: String(localized: "取り消し: コピー %d 件をゴミ箱へ"), result.trashedCopies)
                : String(format: String(localized: "取り消し: %d 件成功"), result.success)]
            if result.keptCopies > 0 {
                parts.append(String(format: String(localized: "元の写真が無いか、内容が変わっているコピー %d 件は残しました"), result.keptCopies))
            }
            if result.skipped > 0 {
                parts.append(String(format: String(localized: "%d 件スキップ"), result.skipped))
            }
            if result.needManualRestore > 0 {
                parts.append(String(format: String(localized: "%d 件はゴミ箱から手動で復元してください"), result.needManualRestore))
            }
            if result.keptDirectories.count == 1, let dir = result.keptDirectories.first {
                let name = (dir as NSString).lastPathComponent
                parts.append(String(format: String(localized: "ファイルが残っているため、フォルダ「%@」は残しました"), name))
            } else if result.keptDirectories.count > 1 {
                parts.append(String(format: String(localized: "ファイルが残っているため、フォルダ %d 個は残しました"), result.keptDirectories.count))
            }
            self.statusMessage = parts.joined(separator: " / ")
        }
    }

    nonisolated private static func runUndo(_ journal: Journal) async -> UndoResult {
        journal.executeUndo()
    }
}
