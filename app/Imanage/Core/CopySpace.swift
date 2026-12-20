import Foundation

// MARK: - CopySpace
// コピーを始める前に、出力先の空き容量が足りるか確かめる。
// 移動と違い、コピーは写真の分だけ場所を使う。途中で足りなくなるより、始める前に知らせる。

enum CopySpace {

    struct Shortage: Sendable, Equatable {
        let needed: Int64
        let available: Int64
    }

    /// 空きが足りないボリュームがあれば、その必要量と空きを返す。空きが分からないボリュームは調べない。
    /// 同じ APFS ボリュームの中のコピーは中身を共有し、ほとんど場所を使わないので数えない。
    static func shortage(for plan: OrganizePlan) -> Shortage? {
        var needed: [URL: Int64] = [:]
        var free: [URL: Int64] = [:]
        for section in plan.sections {
            guard let dest = volume(of: section.destRoot) else { continue }
            var sourceVolumes: [URL: URL?] = [:]
            for move in section.moves {
                if dest.sharesContents {
                    let dir = move.source.deletingLastPathComponent()
                    let source = sourceVolumes[dir] ?? volume(of: dir)?.root
                    sourceVolumes[dir] = source
                    if source == dest.root { continue }
                }
                // 同名ファイルがあればスキップされるので、場所は要らない
                guard !FileManager.default.fileExists(atPath: move.destination.path) else { continue }
                needed[dest.root, default: 0] += BTimeUtils.stamp(atPath: move.source.path)?.size ?? 0
            }
            free[dest.root] = dest.free
        }
        for (root, bytes) in needed {
            if let available = free[root], bytes > available {
                return Shortage(needed: bytes, available: available)
            }
        }
        return nil
    }

    private struct Volume {
        let root: URL
        let free: Int64?
        /// 同じボリューム内のコピーが中身を共有するか（APFS のクローン）
        let sharesContents: Bool
    }

    /// url（まだ無ければ、存在する一番近い親）のボリューム
    private static func volume(of url: URL) -> Volume? {
        var current = url.standardizedFileURL
        while !FileManager.default.fileExists(atPath: current.path), current.path != "/" {
            current = current.deletingLastPathComponent()
        }
        guard let v = try? current.resourceValues(forKeys: [
            .volumeURLKey, .volumeAvailableCapacityKey,
            .volumeAvailableCapacityForImportantUsageKey, .volumeSupportsFileCloningKey]),
              let root = v.volume else { return nil }
        // ImportantUsage は、消してよいキャッシュなどを空けた後の値。外付けなどでは 0 になる
        let counts = [v.volumeAvailableCapacity.map(Int64.init),
                      v.volumeAvailableCapacityForImportantUsage].compactMap { $0 }
        return Volume(root: root.standardizedFileURL, free: counts.max(),
                      sharesContents: v.volumeSupportsFileCloning ?? false)
    }
}
