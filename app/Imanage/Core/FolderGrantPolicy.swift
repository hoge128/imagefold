import Foundation

// MARK: - FolderGrantPolicy
// 個別に選ばれたファイルが多いとき、どの親フォルダの許可をもらうかを決める。
//
// サンドボックスの許可は 1 件ごとに決まった大きさの領域を使い、満杯になると
// それ以降のファイルは読めない（sandbox_extension_consume が ENOMEM）。
// 2026-12-19 の実測（macOS 27.3）では、パスが平均 75 バイトのとき 2,446 件、
// 478 バイトのとき 821 件で満杯になった。フォルダの許可なら 1 件で中身を全部読める。

/// 1 回のドロップのうち、1 つの入力ユニットになる組。
/// フォルダは 1 つで 1 組、個別に選ばれたファイルは親フォルダごとに 1 組。
struct DropGroup: Sendable {
    /// ドロップされたフォルダ自身、またはファイルの親フォルダ
    let folder: URL
    let isFolder: Bool
    var urls: [URL]
}

enum FolderGrantPolicy {
    /// ファイル単体の許可を同時に持つ上限。1 件につき最大 2 つ（受け取ったときの許可と
    /// ブックマークから取り直した許可）使うので、長いパスでも満杯にならない数にしている。
    static let maxLooseFiles = 200

    /// 許可をもらうべきグループの添字を、件数の多い順に返す。
    /// 多いフォルダから順に外し、残りが上限に収まったところで止める（確認の回数を減らすため）。
    /// - Parameters:
    ///   - counts: 親フォルダごとの、個別に選ばれたファイルの数
    ///   - held: 既に持っているファイル単体の許可の数
    static func groupsNeedingFolder(counts: [Int], held: Int, limit: Int = maxLooseFiles) -> [Int] {
        var remaining = held + counts.reduce(0, +)
        var result: [Int] = []
        for i in counts.indices.sorted(by: { (counts[$0], $1) > (counts[$1], $0) }) {
            guard remaining > limit, counts[i] > 0 else { break }
            result.append(i)
            remaining -= counts[i]
        }
        return result
    }
}
