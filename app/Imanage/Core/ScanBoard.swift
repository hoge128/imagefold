import Foundation

// MARK: - ScanBoard
// 走っているスキャン（ドロップごとに 1 つ）の進捗をまとめる。
//
// 以前は全ドロップで 1 組の件数を共有し、追加のたびに 0 へ戻していた。そのため
// 2 万件の解析中に 1 件を追加すると「15893 / 1」と表示されていた。
// ここではドロップごとに件数を持ち、合計を表示する。

struct ScanBoard: Sendable {
    struct Token: Hashable, Sendable {
        fileprivate let id = UUID()
    }

    private struct Entry {
        /// 総数。ファイルを集め終わるまでは nil
        var total: Int?
        var done = 0
        var isFinished = false
    }

    private var entries: [Token: Entry] = [:]

    /// まだ終わっていないスキャンの数。0 のときだけ実行できる（formal/Imanage/AppFlow.lean の `stepFix`）
    var activeCount: Int { entries.values.count { !$0.isFinished } }
    var isActive: Bool { activeCount > 0 }

    /// 分かっている総数の合計。どのスキャンもファイルを集めている途中なら 0
    var total: Int { entries.values.reduce(0) { $0 + ($1.total ?? 0) } }
    var done: Int { entries.values.reduce(0) { $0 + $1.done } }

    mutating func begin() -> Token {
        let token = Token()
        entries[token] = Entry()
        return token
    }

    mutating func setTotal(_ total: Int, for token: Token) {
        guard entries[token]?.isFinished == false else { return }
        entries[token]?.total = total
    }

    /// 通知の到着順は保証されないため、後退させない。総数も超えない
    mutating func advance(_ token: Token, to done: Int) {
        guard let entry = entries[token], !entry.isFinished, let total = entry.total else { return }
        entries[token]?.done = min(total, max(entry.done, done))
    }

    /// 先に終わった分は、全部が終わるまで合計に残す（途中で分母が減らないように）
    mutating func finish(_ token: Token) {
        guard let entry = entries[token] else { return }
        entries[token]?.isFinished = true
        entries[token]?.done = entry.total ?? 0
        if !isActive { entries.removeAll() }
    }
}
