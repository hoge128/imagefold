import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

/// RAW・XMP が「どの JPG の EXIF を使うか」のテスト（PathCalculator.scanFiles）。
/// stem だけで EXIF を使い回していたため、別フォルダの同名 JPG の EXIF を使い、
/// 読み込み順でペアが分かれていた（formal/Imanage/Chips.lean・ScanOrder.lean の反例）。
@Suite struct ScanPairingTests {
    let fm = FileManager.default
    let root: URL

    init() throws {
        root = fm.temporaryDirectory.appendingPathComponent("imanage-scan-\(UUID().uuidString)")
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
    }

    /// メーカー名だけを入れた 1×1 の JPEG（自作素材）
    @discardableResult
    func jpeg(_ rel: String, maker: String) throws -> URL {
        let url = root.appendingPathComponent(rel)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let ctx = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                            space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
        let props: [String: Any] = [kCGImagePropertyTIFFDictionary as String: [kCGImagePropertyTIFFMake as String: maker]]
        CGImageDestinationAddImage(dest, ctx.makeImage()!, props as CFDictionary)
        #expect(CGImageDestinationFinalize(dest))
        return url
    }

    /// 中身のない RAW（ImageIO では読めないので、EXIF はペアの JPG から借りるしかない）
    @discardableResult
    func raw(_ rel: String) throws -> URL {
        let url = root.appendingPathComponent(rel)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("raw".utf8).write(to: url)
        return url
    }

    func makerOf(_ url: URL, in result: ScanResult) -> String? {
        result.scanned.first { $0.source.standardizedFileURL == url.standardizedFileURL }?.exif.maker
    }

    @Test func 別フォルダの同名JPGのEXIFを使わない() throws {
        let a = try jpeg("A/DSC1.JPG", maker: "SONY")
        let b = try jpeg("B/DSC1.JPG", maker: "FUJIFILM")
        let r = try raw("A/DSC1.ARW")
        let calc = PathCalculator(config: ImanageConfig())
        let result = calc.scanFiles([a, b, r])
        #expect(makerOf(r, in: result) == "SONY")
    }

    @Test func 読み込み順で結果が変わらない() throws {
        let a = try jpeg("A/DSC1.JPG", maker: "SONY")
        let b = try jpeg("B/DSC1.JPG", maker: "FUJIFILM")
        let ra = try raw("A/DSC1.ARW")
        let rb = try raw("B/DSC1.ARW")
        let calc = PathCalculator(config: ImanageConfig())
        for order in [[a, b, ra, rb], [b, a, rb, ra], [rb, ra, b, a], [ra, b, rb, a]] {
            let result = calc.scanFiles(order)
            #expect(makerOf(ra, in: result) == "SONY")
            #expect(makerOf(rb, in: result) == "FUJIFILM")
        }
    }

    @Test func CLIで整理済みのjpgとrawはペアのまま() throws {
        // imanage CLI が作る 撮影/jpg/X.JPG と 撮影/raw/X.ARW。フォルダは違うが同じ撮影
        let j = try jpeg("shoot/jpg/DSC1.JPG", maker: "SONY")
        let r = try raw("shoot/raw/DSC1.ARW")
        let other = try jpeg("other/DSC1.JPG", maker: "FUJIFILM")
        let calc = PathCalculator(config: ImanageConfig())
        #expect(makerOf(r, in: calc.scanFiles([other, j, r])) == "SONY")
        #expect(makerOf(r, in: calc.scanFiles([j, other, r])) == "SONY")
    }

    @Test func キーは大文字小文字違いのjpgフォルダも親にまとめる() {
        let calc = PathCalculator(config: ImanageConfig())
        let k1 = calc.exifCacheKey(for: URL(fileURLWithPath: "/x/shoot/JPG/DSC1.JPG"))
        let k2 = calc.exifCacheKey(for: URL(fileURLWithPath: "/x/shoot/raw/DSC1.ARW"))
        let k3 = calc.exifCacheKey(for: URL(fileURLWithPath: "/x/other/DSC1.ARW"))
        #expect(k1 == k2)
        #expect(k1 != k3)
    }
}
