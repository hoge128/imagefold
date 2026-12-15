import Foundation
// 差分テスト用ドライバ: cases.txt を読み、アプリの実コード（FileOrganizer / BTimeUtils / Journal）で
// 実行 → 外部の変更 → undo を行い、結果を同じ形式で出力する。
let vol = URL(fileURLWithPath: CommandLine.arguments[1]).standardizedFileURL
let mnt = vol.appendingPathComponent(CommandLine.arguments[2])
let fm = FileManager.default
let trashDir = vol.appendingPathComponent(".Trashes/\(getuid())")

func comps(_ s: String) -> [String] { s.isEmpty ? [] : s.split(separator: "/").map(String.init) }
func url(_ base: URL, _ p: String) -> URL { comps(p).reduce(base) { $0.appendingPathComponent($1) } }
func items(_ s: String) -> [String] { s.isEmpty ? [] : s.split(separator: ";", omittingEmptySubsequences: true).map(String.init) }

func allFiles(_ root: URL) -> [(String, String)] {
    var out: [(String, String)] = []
    guard let en = fm.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey]) else { return out }
    while let u = en.nextObject() as? URL {
        if u.lastPathComponent != ".DS_Store", (try? u.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true {
            let rel = String(u.standardizedFileURL.path.dropFirst(root.standardizedFileURL.path.count + 1))
            out.append((rel, (try? String(contentsOf: u, encoding: .utf8)) ?? "?"))
        }
    }
    return out
}
func showFiles(_ root: URL) -> String {
    allFiles(root).map { "\($0.0)=\($0.1)" }.sorted().joined(separator: ";")
}
func trashEntries() -> Set<String> { Set(((try? fm.contentsOfDirectory(atPath: trashDir.path)) ?? []).filter { $0 != ".DS_Store" }) }

while let line = readLine() {
    let f = line.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
    let n = f[0]
    let base = mnt.appendingPathComponent("c\(n)")
    try! fm.createDirectory(at: base, withIntermediateDirectories: true)
    for d in items(f[2]) { try! fm.createDirectory(at: url(base, d), withIntermediateDirectories: true) }
    for it in items(f[1]) {
        let kv = it.split(separator: "=").map(String.init)
        try! kv[1].write(to: url(base, kv[0]), atomically: false, encoding: .utf8)
    }
    let moves = items(f[3]).map { m -> PlannedMove in
        let sd = m.split(separator: ">").map(String.init)
        return PlannedMove(source: url(base, sd[0]), destination: url(base, sd[1]), category: .jpg, relativeDir: "")
    }
    let plan = OrganizePlan(destRoot: url(base, "D"), moves: moves, skipped: [])
    let (result, journal) = FileOrganizer(config: ImanageConfig.default).execute(plan: plan) { _, _ in }
    let filesAfterExec = showFiles(base)
    let basePath = (base.path as NSString).standardizingPath
    func rel(_ p: String?) -> String {
        let s = (p ?? "") as NSString
        let std = s.standardizingPath
        return std.hasPrefix(basePath + "/") ? String(std.dropFirst(basePath.count + 1)) : "!" + std
    }
    let jtext = journal.actions.map { a -> String in
        a.type == "move" ? "move:\(rel(a.src))>\(rel(a.dest))" : "\(a.type):\(rel(a.path))"
    }.joined(separator: ";")
    // 外部の変更
    for e in items(f[4]) {
        if e.hasPrefix("add:") {
            let kv = e.dropFirst(4).split(separator: "=").map(String.init)
            let u = url(base, kv[0])
            if !fm.fileExists(atPath: u.path) {
                if (try? fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)) != nil {
                    try? kv[1].write(to: u, atomically: false, encoding: .utf8)
                }
            }
        } else if e.hasPrefix("ren:") {
            let ab = e.dropFirst(4).split(separator: ">").map(String.init)
            try? fm.moveItem(at: url(base, ab[0]), to: url(base, ab[1]))
        }
    }
    let before = trashEntries()
    let u = journal.executeUndo()
    let newTrash = trashEntries().subtracting(before)
    var trashed: [String] = []
    for t in newTrash {
        let tu = trashDir.appendingPathComponent(t)
        var isDir: ObjCBool = false
        fm.fileExists(atPath: tu.path, isDirectory: &isDir)
        if isDir.boolValue { trashed += allFiles(tu).map { $0.1 } }
        else { trashed.append((try? String(contentsOf: tu, encoding: .utf8)) ?? "?") }
    }
    let out = [n, f[1], f[2], f[3], f[4], filesAfterExec,
               "\(result.movedCount),\(result.skippedExisting.count),\(result.errors.count)", jtext,
               showFiles(base), trashed.sorted { Int($0) ?? 0 < Int($1) ?? 0 }.joined(separator: ";"),
               "\(u.success),\(u.skipped)"]
    print(out.joined(separator: "|"))
}
