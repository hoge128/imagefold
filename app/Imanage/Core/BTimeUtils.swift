import Foundation
import Darwin
import os

// MARK: - BTimeUtils
// btime_utils.py の移植。
// ポリシー: imanage はいかなる操作においてもファイルの btime を変更してはならない。
// すべてのファイル移動はこのモジュール経由で行い、移動後に btime を復元する。

enum BTimeUtils {

    private static let log = Logger(subsystem: "com.itotsum.imanage", category: "BTimeUtils")

    // MARK: - btime 取得

    /// stat(2) 経由で st_birthtime を timespec として返す。
    /// btime が取得できない場合は nil。
    static func getBirthTime(atPath path: String) -> timespec? {
        var st = stat()
        guard stat(path, &st) == 0 else { return nil }
        return st.st_birthtimespec
    }

    // MARK: - btime 設定

    /// setattrlist(2) で birthtime を設定する（macOS 専用）。
    /// 失敗時は OSError をスロー。
    static func setBirthTime(atPath path: String, to time: timespec) throws {
        var attrs = attrlist()
        attrs.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        attrs.commonattr  = attrgroup_t(ATTR_CMN_CRTIME)

        // timespec (tv_sec: Int64 + tv_nsec: Int64) を連続メモリとして渡す
        var ts = time
        let ret = withUnsafeMutableBytes(of: &ts) { buf -> Int32 in
            setattrlist(path, &attrs, buf.baseAddress!, buf.count, 0)
        }
        if ret != 0 {
            throw NSError(
                domain: NSPOSIXErrorDomain,
                code: Int(errno),
                userInfo: [NSLocalizedDescriptionKey: String(cString: strerror(errno))]
            )
        }
    }

    // MARK: - btime 保持ファイル移動

    /// btime を保持したまま from を to へ移動する。
    /// to はフルパス（ファイル名込み）。親ディレクトリは存在する前提。
    /// to に同名ファイルが存在する場合は何もせず false を返す。
    /// 失敗時は throw する。
    ///
    /// 同じボリュームの中では名前を変えるだけ。別のボリュームへは中身を書き写すことになるので、
    /// moveViaPartial で、途中で止まっても書きかけの写真が正しい名前で残らないようにする。
    @discardableResult
    static func safeMove(from src: URL, to dest: URL) throws -> Bool {
        // 移動先に同名ファイルが存在する場合はスキップ
        guard !FileManager.default.fileExists(atPath: dest.path) else {
            return false
        }
        if isOnAnotherVolume(src, from: dest.deletingLastPathComponent()) {
            return try moveViaPartial(from: src, to: dest)
        }
        try moveKeepingBirthTime(from: src, to: dest)
        return true
    }

    /// 隠しファイルの名前で移し切ってから、正式な名前に変える。
    /// 途中でディスクが外れたり終了したりしても、元の写真はそのまま残り、
    /// 移動先に正しい名前の壊れた写真（次の実行で「同名ファイルあり」とスキップされる）はできない。
    static func moveViaPartial(from src: URL, to dest: URL) throws -> Bool {
        let partial = partialURL(for: dest)
        do {
            try moveKeepingBirthTime(from: src, to: partial)
        } catch {
            discard(partial)
            throw error
        }
        // ここから先は、写真は隠しファイルの名前の 1 つだけ。名前を変えられなければ必ず元の場所へ戻す
        do {
            if try renameWithoutReplacing(partial, to: dest) { return true }
        } catch {
            try putBack(partial, to: src)
            throw error
        }
        try putBack(partial, to: src)
        return false
    }

    /// partial を元の場所へ戻す。ここでも隠しファイルの名前で移し切ってから、元の名前に変える。
    /// 戻せなければ、写真がどこにあるかを伝える。
    private static func putBack(_ partial: URL, to src: URL) throws {
        let back = src.deletingLastPathComponent().appendingPathComponent(partial.lastPathComponent)
        do {
            try moveKeepingBirthTime(from: partial, to: back)
            guard try renameWithoutReplacing(back, to: src) else { throw CocoaError(.fileWriteFileExists) }
        } catch {
            let partial = FileManager.default.fileExists(atPath: partial.path) ? partial : back
            log.error("移動の途中の写真を元の場所へ戻せませんでした: \(partial.path, privacy: .public) — \(error.localizedDescription, privacy: .public)")
            throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteUnknownError, userInfo: [
                NSLocalizedDescriptionKey: String(localized: "移動を終えられませんでした。写真は隠しファイルとして残っています: \(partial.path)"),
                NSUnderlyingErrorKey: error])
        }
    }

    private static func moveKeepingBirthTime(from src: URL, to dest: URL) throws {
        let btime = getBirthTime(atPath: src.path)
        try FileManager.default.moveItem(at: src, to: dest)

        // 移動後に btime を復元する。同一ボリューム内の move では元々保たれるため
        // 通常は変化しないが、跨ボリューム移動では復元が必須になる。
        // 復元に失敗しても移動自体は成立しているので処理は続けるが、
        // 「btime を変更しない」ポリシーが破れた可能性があるので必ず記録する。
        if let bt = btime {
            do {
                try setBirthTime(atPath: dest.path, to: bt)
            } catch {
                log.error("btime を復元できませんでした: \(dest.path, privacy: .public) — \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// 調べられないときは false（moveItem に任せ、失敗の理由もそこから受け取る）
    private static func isOnAnotherVolume(_ file: URL, from directory: URL) -> Bool {
        var a = stat(), b = stat()
        guard lstat(file.path, &a) == 0, stat(directory.path, &b) == 0 else { return false }
        return a.st_dev != b.st_dev
    }

    /// 書き終わるまで使う、隠しファイルの名前
    private static func partialURL(for dest: URL) -> URL {
        dest.deletingLastPathComponent().appendingPathComponent(".imanage-\(UUID().uuidString).partial")
    }

    // MARK: - 移動を取り消したときの日時

    /// 動かす前の大きさ・更新日時・作成日時
    struct Origin: Sendable, Equatable {
        let size: Int64
        let modified: Int64
        /// 作成日時（1970 年からのナノ秒）
        let birth: Int64
    }

    /// リンクなど、ふつうのファイルでないものは nil（日時の書き直しをしない）
    static func origin(atPath path: String) -> Origin? {
        var st = stat()
        guard lstat(path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { return nil }
        return Origin(size: Int64(st.st_size), modified: nanoseconds(st.st_mtimespec),
                      birth: nanoseconds(st.st_birthtimespec))
    }

    /// 元の場所へ戻した写真の日時を、動かす前の値に揃える。
    /// ExFAT などを経由すると、日時の細かい端数が切り捨てられて戻ってくるため。
    /// 移動した後に編集された写真の更新日時は変えない。
    static func restoreTimes(atPath path: String, to origin: Origin) {
        guard let now = self.origin(atPath: path), now != origin else { return }
        let isUntouched = Stamp(size: now.size, modified: now.modified)
            .matches(size: origin.size, modified: origin.modified)
        do {
            try withoutLock(atPath: path) {
                // 更新日時を先に直す（作成日時より前の更新日時を入れると、作成日時も変わるため）
                if isUntouched, now.modified != origin.modified {
                    let times = [timespec(tv_sec: 0, tv_nsec: Int(UTIME_OMIT)), time(origin.modified)]
                    guard utimensat(AT_FDCWD, path, times, 0) == 0 else { throw posixError() }
                }
                guard let birth = self.origin(atPath: path)?.birth, birth != origin.birth else { return }
                if isUntouched || Stamp.isTruncated(now.birth, of: origin.birth) {
                    try setBirthTime(atPath: path, to: time(origin.birth))
                }
            }
        } catch {
            log.error("日時を元と揃えられませんでした: \(path, privacy: .public) — \(error.localizedDescription, privacy: .public)")
        }
    }

    private static func nanoseconds(_ t: timespec) -> Int64 {
        Int64(t.tv_sec) * 1_000_000_000 + Int64(t.tv_nsec)
    }

    private static func time(_ ns: Int64) -> timespec {
        let (q, r) = ns.quotientAndRemainder(dividingBy: 1_000_000_000)
        return r < 0 ? timespec(tv_sec: Int(q - 1), tv_nsec: Int(r + 1_000_000_000))
                     : timespec(tv_sec: Int(q), tv_nsec: Int(r))
    }

    private static func posixError() -> NSError {
        NSError(domain: NSPOSIXErrorDomain, code: Int(errno),
                userInfo: [NSLocalizedDescriptionKey: String(cString: strerror(errno))])
    }

    // MARK: - btime 保持コピー

    /// from を to へコピーする。元のファイルには触れない。btime も元と同じにする
    /// （別ボリュームへの FileManager.copyItem では、btime が現在時刻や更新日時に変わる）。
    /// to に同名ファイルが存在する場合は何もせず false を返す。失敗時は throw する。
    ///
    /// いったん隠しファイルの名前で書き切ってから、正式な名前に変える。途中で落ちても、
    /// 書きかけの写真が正しい名前で残って「同名ファイルあり」と扱われることがないようにするため。
    @discardableResult
    static func safeCopy(from src: URL, to dest: URL) throws -> Bool {
        let fm = FileManager.default
        guard !fm.fileExists(atPath: dest.path) else { return false }

        // リンクをそのまま写すと、コピー先では開けないことがある。リンク先の写真の中身をコピーする
        let isLink = (try? fm.destinationOfSymbolicLink(atPath: src.path)) != nil
        let original = isLink ? src.resolvingSymlinksInPath() : src
        // リンク先が無い（または写真のファイルでない）リンクは、コピーできたことにしない
        if isLink, stamp(atPath: src.path) == nil {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: src.path])
        }

        let btime = getBirthTime(atPath: original.path)
        let partial = partialURL(for: dest)
        do {
            try fm.copyItem(at: original, to: partial)

            // ロックされたファイルは改名も日時の変更もできないので、コピーの方だけ一度外す
            let locked = lockFlags(atPath: partial.path)
            if locked.lock != 0 { chflags(partial.path, locked.all & ~locked.lock) }
            if let btime {
                do {
                    try setBirthTime(atPath: partial.path, to: btime)
                } catch {
                    log.error("コピーの btime を元と揃えられませんでした: \(dest.path, privacy: .public) — \(error.localizedDescription, privacy: .public)")
                }
            }
            guard try renameWithoutReplacing(partial, to: dest) else {
                discard(partial)
                return false
            }
            if locked.lock != 0 { chflags(dest.path, locked.all) }
            return true
        } catch {
            discard(partial)
            throw error
        }
    }

    /// 既にあるファイルを上書きせずに改名する。to が存在していれば false。
    private static func renameWithoutReplacing(_ from: URL, to dest: URL) throws -> Bool {
        if renamex_np(from.path, dest.path, UInt32(RENAME_EXCL)) == 0 { return true }
        switch errno {
        case EEXIST:
            return false
        case ENOTSUP, EINVAL:
            // ExFAT などは RENAME_EXCL に対応しない。moveItem も、移動先があれば失敗する
            guard !FileManager.default.fileExists(atPath: dest.path) else { return false }
            try FileManager.default.moveItem(at: from, to: dest)
            return true
        default:
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno),
                          userInfo: [NSLocalizedDescriptionKey: String(cString: strerror(errno))])
        }
    }

    /// 書きかけのファイルを片付ける。ポリシー: removeItem 禁止。必ずゴミ箱へ送る。
    private static func discard(_ partial: URL) {
        guard FileManager.default.fileExists(atPath: partial.path) else { return }
        // 元の写真がロックされていると書きかけにもロックが付き、そのままではゴミ箱へ送れない
        try? withoutLock(atPath: partial.path) {
            try FileManager.default.trashItem(at: partial, resultingItemURL: nil)
        }
    }

    /// ロックを外した状態で body を行う。失敗したらロックを戻す。
    static func withoutLock(atPath path: String, _ body: () throws -> Void) throws {
        let flags = lockFlags(atPath: path)
        guard flags.lock != 0 else { return try body() }
        chflags(path, flags.all & ~flags.lock)
        do {
            try body()
        } catch {
            chflags(path, flags.all)
            throw error
        }
    }

    private static func lockFlags(atPath path: String) -> (all: UInt32, lock: UInt32) {
        var st = stat()
        guard lstat(path, &st) == 0 else { return (0, 0) }
        return (st.st_flags, st.st_flags & UInt32(UF_IMMUTABLE | UF_APPEND))
    }

    // MARK: - 内容が変わっていないかの目印

    /// ファイルの大きさと更新日時。コピーした後に編集されたかどうかを、中身を読まずに見分ける。
    struct Stamp: Sendable, Equatable {
        let size: Int64
        /// 更新日時（1970 年からのナノ秒）
        let modified: Int64

        /// 記録した大きさ・更新日時と同じか。
        /// ネットワーク上のディスクでは時刻の細かい桁が後から丸められるので、1 ミリ秒未満の差は同じとみなす。
        /// 別の形式のディスクを経由すると端数が切り捨てられる（ExFAT は 10 ミリ秒、HFS+ は 1 秒、FAT は 2 秒単位）ので、
        /// 切り捨てた値とちょうど一致するときも同じとみなす。編集すると時刻は進むので、編集とは取り違えない。
        func matches(size: Int64, modified: Int64) -> Bool {
            guard self.size == size else { return false }
            return abs(self.modified - modified) < 1_000_000 || Self.isTruncated(self.modified, of: modified)
        }

        /// value が、original の端数を切り捨てた値か
        static func isTruncated(_ value: Int64, of original: Int64) -> Bool {
            [10_000_000, 1_000_000_000, 2_000_000_000].contains { original - original % $0 == value }
        }
    }

    static func stamp(atPath path: String) -> Stamp? {
        var st = stat()
        guard stat(path, &st) == 0, (st.st_mode & S_IFMT) == S_IFREG else { return nil }
        return Stamp(size: Int64(st.st_size),
                     modified: Int64(st.st_mtimespec.tv_sec) * 1_000_000_000 + Int64(st.st_mtimespec.tv_nsec))
    }
}
