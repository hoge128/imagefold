import Foundation

// MARK: - ResultMessage
// 振り分けと取り消しの結果を 1 行で伝える文（アプリとコマンドで共通）。

enum ResultMessage {

    static func organized(_ result: OrganizeResult, mode: TransferMode, total: Int,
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

    static func undone(_ result: UndoResult) -> String {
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
        if let volume = result.lostVolume {
            parts.append(String(format: String(localized: "ディスク「%@」が外れたため、取り消しを途中で止めました。つないでから、もう一度お試しください"), volume))
        }
        return parts.joined(separator: " / ")
    }
}
