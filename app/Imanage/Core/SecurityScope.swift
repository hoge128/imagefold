import Foundation
import AppKit
import os

// MARK: - SecurityScope
// App Sandbox 下で「ユーザーが明示的に選んだフォルダ」へのアクセス権を保持する。
//
// サンドボックスでは、ドロップや NSOpenPanel で得た URL のアクセス権はその場限りで、
// パス文字列を保存しても次回起動時には何の権限も持たない。そのため URL を
// app-scoped security-scoped bookmark に変換して UserDefaults に持ち、
// 起動時に解決し直してアクセスを開始する。
//
// アクセスはアプリの生存期間中ずっと開きっぱなしにする（フォルダ監視や undo が
// 任意のタイミングで走るため、begin/end のペアで囲える構造になっていない）。

@MainActor
final class SecurityScope {
    static let shared = SecurityScope()

    private static let defaultsKey = "securityScopedBookmarks"
    private static let log = Logger(subsystem: "com.itotsum.imanage", category: "SecurityScope")

    /// 標準化パス → ブックマーク（UserDefaults に永続化される）
    private var bookmarks: [String: Data]
    /// このセッション内だけ保持するブックマーク（ドロップされたファイル単体）。
    /// ファイル単位の権限は次回起動後に使い道がなく、永続化すると UserDefaults の肥大化と
    /// 起動時 restoreAll() の遅延を招くため、persist() の対象にしない。
    private var sessionBookmarks: [String: Data] = [:]
    /// startAccessingSecurityScopedResource() 済みの URL。
    /// stop する際は start したのと同一インスタンスを渡す必要があるため、
    /// パスだけでなく解決済み URL そのものを保持する。
    private var accessing: [String: URL] = [:]

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.bookmarks = (defaults.dictionary(forKey: Self.defaultsKey) as? [String: Data]) ?? [:]
    }

    // MARK: - 起動時の復元

    /// 保存済みブックマークをすべて解決してアクセスを開始する。
    /// 解決に失敗しても削除はしない — 外付けドライブが未接続なだけの可能性があり、
    /// 接続後の resolve()（hasAccess / ensureAccess 経由）で復活できる余地を残す。
    func restoreAll() {
        // resolve() が bookmarks を書き換えるので、キーは先に取り出しておく
        var pruned = false
        for path in Array(bookmarks.keys) {
            guard resolve(path) else {
                Self.log.notice("bookmark を解決できませんでした（未接続ボリュームの可能性）: \(path, privacy: .public)")
                continue
            }
            // 旧バージョンが永続化していたファイル単体のブックマークは掃除する
            if let url = accessing[path], Self.isDirectory(url) == false {
                url.stopAccessingSecurityScopedResource()
                accessing[path] = nil
                bookmarks[path] = nil
                pruned = true
            }
        }
        if pruned { persist() }
    }

    // MARK: - 記憶

    /// ユーザーが選んだ（＝この時点ではアクセス権がある）URL をブックマーク化して覚える。
    /// ドロップ由来の URL は権限が短命なので、受け取った直後に呼ぶこと。
    @discardableResult
    func remember(_ url: URL) -> Bool {
        let granted = store(url, persistent: true)
        persist()
        return granted
    }

    /// ドロップ 1 回分のアクセス権を確保する。
    ///
    /// 個別に選ばれたファイルが多いと、1 件ずつの許可がサンドボックスの上限を使い切り、
    /// 残りが読めなくなる。多いときは親フォルダの許可を 1 回もらう（FolderGrantPolicy）。
    ///
    /// **順序が重要:** 満杯のままではフォルダの許可も受け取れず、その URL は後から
    /// やり直すこともできない。必ずファイル単体の許可を手放してから確認画面を出す。
    ///
    /// - Parameter ask: 親フォルダの許可を求める処理。テストで差し替える
    /// - Returns: 許可されず、読めないままの組
    func acquire(_ groups: [DropGroup],
                 ask: ((DropGroup) async -> Bool)? = nil) async -> [DropGroup] {
        // サンドボックス外（開発用のビルドなど）では権限そのものが要らない
        guard Self.isSandboxed else { return [] }
        let ask = ask ?? { await self.requestFolder(for: $0) }
        var denied: [DropGroup] = []

        // 1. 親フォルダの許可を既に持っている組と、これからもらう組は、ファイル単体の許可を手放す
        let loose = groups.filter { !$0.isFolder && !hasAccess(to: $0.folder) }
        let covered = groups.filter { !$0.isFolder && hasAccess(to: $0.folder) }
        let needsFolder = FolderGrantPolicy.groupsNeedingFolder(
            counts: loose.map(\.urls.count), held: sessionBookmarks.count)
        await Self.release(covered.flatMap(\.urls) + needsFolder.flatMap { loose[$0].urls })

        // 2. 件数の多いフォルダから確認する。断られたら、残りの確認も出さない
        var isCancelled = false
        for i in needsFolder where !hasAccess(to: loose[i].folder) {
            if !isCancelled, await ask(loose[i]) { continue }
            isCancelled = true
            denied.append(loose[i])
        }

        // 3. 残りは 1 件ずつ確保する。確保できたら、受け取ったときの許可は手放す（二重に持たない）。
        //    一緒に選ばれた数が多いと、ここのファイルも受け取りの時点で満杯に弾かれていることがある。
        //    その URL はやり直せないので、開けないものがあれば親フォルダの許可をもらう。
        let asked = Set(needsFolder)
        let mayHaveOverflowed = groups.reduce(0) { $0 + $1.urls.count } > FolderGrantPolicy.maxLooseFiles
        for i in loose.indices where !asked.contains(i) && !hasAccess(to: loose[i].folder) {
            for url in loose[i].urls where store(url, persistent: false) {
                url.stopAccessingSecurityScopedResource()
            }
            if mayHaveOverflowed, !loose[i].urls.allSatisfy(Self.canOpen) {
                if !isCancelled, await ask(loose[i]) { continue }
                isCancelled = true  // 開けた分はそのまま使う。開けない分は「読み取れません」になる
            }
        }
        // 4. フォルダ。ブックマークを作れなくても、受け取った許可で開けるなら今回は使える
        for group in groups where group.isFolder {
            if store(group.folder, persistent: true) {
                group.urls.forEach { $0.stopAccessingSecurityScopedResource() }
            } else if !Self.canOpen(group.folder) {
                if !isCancelled, await ask(group) { continue }
                isCancelled = true
                denied.append(group)
            }
        }
        persist()
        return denied
    }

    private static func canOpen(_ url: URL) -> Bool {
        let fd = open(url.path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { return false }
        close(fd)
        return true
    }

    /// 受け取った URL の許可を手放す。件数に比例して時間がかかる（2 万件で約 0.5 秒）ので main の外で行う
    nonisolated static func release(_ urls: [URL]) async {
        urls.forEach { $0.stopAccessingSecurityScopedResource() }
    }

    /// ファイル単体の許可をすべて手放す（入力を空にしたとき。移動が済めば使い道がない）
    func releaseSessionFiles() {
        releaseSessionFiles { _ in true }
    }

    private func releaseSessionFiles(where isTarget: (String) -> Bool) {
        for path in sessionBookmarks.keys.filter(isTarget) {
            sessionBookmarks[path] = nil
            // 同じパスをフォルダとして永続化していれば、そちらの権限は残す
            guard bookmarks[path] == nil else { continue }
            accessing.removeValue(forKey: path)?.stopAccessingSecurityScopedResource()
        }
    }

    /// ブックマークを作成してアクセスを開始する（永続化はしない — 呼び出し側で persist()）
    @discardableResult
    private func store(_ url: URL, persistent: Bool) -> Bool {
        let std = url.standardizedFileURL
        // 既に祖先ごと許可済みなら重複して覚えない
        if grantedAncestor(of: std) != nil { return true }
        do {
            let data = try std.bookmarkData(
                options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
            if persistent {
                bookmarks[std.path] = data
            } else {
                sessionBookmarks[std.path] = data
            }
            let granted = resolve(std.path)
            if granted, persistent {
                // 中のファイルを 1 件ずつ持つ必要はもうない
                let prefix = std.path == "/" ? "/" : std.path + "/"
                releaseSessionFiles { $0.hasPrefix(prefix) }
            } else if !granted, !persistent {
                sessionBookmarks[std.path] = nil
            }
            return granted
        } catch {
            // サンドボックス外（開発ビルド）では失敗しうるが、その場合は権限自体が不要
            Self.log.notice("bookmark を作成できません: \(std.path, privacy: .public) — \(error.localizedDescription, privacy: .public)")
            return false
        }
    }

    func forget(_ url: URL) {
        let path = url.standardizedFileURL.path
        accessing.removeValue(forKey: path)?.stopAccessingSecurityScopedResource()
        bookmarks[path] = nil
        sessionBookmarks[path] = nil
        persist()
    }

    // MARK: - 問い合わせ

    /// url 自身か、その祖先にアクセス権を持っているか
    func hasAccess(to url: URL) -> Bool { grantedAncestor(of: url.standardizedFileURL) != nil }

    /// url への書き込みアクセスを確保する。権限が無ければ NSOpenPanel で許可を求める。
    /// ユーザーが拒否した場合は false。
    /// - Parameter message: パネル上部に出す説明文
    @discardableResult
    func ensureAccess(to url: URL, message: String) -> Bool {
        let std = url.standardizedFileURL
        if hasAccess(to: std) { return true }

        let panel = Self.accessPanel(for: std, message: message)
        guard panel.runModal() == .OK, let picked = panel.url else { return false }

        remember(picked)
        // 別のフォルダを選ばれた場合、目的のフォルダの権限は得られていない
        return hasAccess(to: std)
    }

    // MARK: - Private

    private static let isSandboxed =
        ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil

    private static func accessPanel(for folder: URL, message: String) -> NSOpenPanel {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = true
        panel.directoryURL = folder
        panel.message = message
        panel.prompt = String(localized: "アクセスを許可")
        return panel
    }

    /// 個別に選ばれたファイルの親フォルダの許可を求める。
    /// ドロップ処理（main の Task）の途中で出すため、main を止める runModal ではなくシートを使う。
    private func requestFolder(for group: DropGroup) async -> Bool {
        let name = group.folder.lastPathComponent
        let message = group.isFolder
            ? String(format: String(localized: "フォルダ「%@」を読み取るには、アクセスを許可してください。"), name)
            : String(format: String(localized: "選んだ写真が多いため、フォルダ「%@」へのアクセスが 1 回必要です。このまま「アクセスを許可」を押してください。"), name)
        let panel = Self.accessPanel(for: group.folder, message: message)
        // Finder からのドロップ直後は、このアプリがまだ前面にない
        NSApp.activate()
        let window = NSApp.keyWindow ?? NSApp.mainWindow
            ?? NSApp.windows.first { $0.isVisible && $0.canBecomeMain }
        let response = if let window {
            await panel.beginSheetModal(for: window)
        } else {
            await panel.begin()
        }
        guard response == .OK, let picked = panel.url else { return false }
        remember(picked)
        return hasAccess(to: group.folder) || Self.canOpen(group.folder)
    }

    /// path のブックマークを解決し、アクセスを開始する
    private func resolve(_ path: String) -> Bool {
        if accessing[path] != nil { return true }
        guard let data = bookmarks[path] ?? sessionBookmarks[path] else { return false }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: .withSecurityScope,
                                 relativeTo: nil, bookmarkDataIsStale: &stale) else { return false }
        guard url.startAccessingSecurityScopedResource() else { return false }
        accessing[path] = url
        // フォルダが移動・改名されるとブックマークは stale になる。解決自体は成功して
        // いるので、この時点で作り直して次回以降に備える。
        if stale, let fresh = try? url.bookmarkData(options: .withSecurityScope,
                                                    includingResourceValuesForKeys: nil,
                                                    relativeTo: nil) {
            if bookmarks[path] != nil {
                bookmarks[path] = fresh
            } else {
                sessionBookmarks[path] = fresh
            }
        }
        return true
    }

    /// url 自身または祖先のうち、アクセス権を確保できているもの。
    /// 注意: deletingLastPathComponent() は "/" の親として "/.." を返し続けるため、
    /// パス比較でのループ終了判定は成立しない。"/" に到達したら明示的に打ち切る。
    private func grantedAncestor(of url: URL) -> String? {
        var candidate = url.standardizedFileURL
        while true {
            let path = candidate.path
            if accessing[path] != nil || resolve(path) { return path }
            if path == "/" || path.isEmpty { return nil }
            candidate = candidate.deletingLastPathComponent().standardizedFileURL
        }
    }

    /// ディレクトリかどうか。判定できない場合は nil
    private static func isDirectory(_ url: URL) -> Bool? {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory
    }

    private func persist() {
        defaults.set(bookmarks, forKey: Self.defaultsKey)
    }
}
