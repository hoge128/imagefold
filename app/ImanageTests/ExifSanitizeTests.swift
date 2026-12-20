import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

/// フォルダ名になる EXIF の値の正規化のテスト。
/// メーカー名などが ".." だと、振り分け先が出力先フォルダの外になっていた（PathSafety.lean の反例）。
@Suite struct ExifSanitizeTests {
    func makeJPEG(tiff: [String: Any], exif: [String: Any] = [:]) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("imanage-exif-\(UUID().uuidString).jpg")
        let ctx = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                            space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
        let props: [String: Any] = [
            kCGImagePropertyTIFFDictionary as String: tiff,
            kCGImagePropertyExifDictionary as String: exif,
        ]
        CGImageDestinationAddImage(dest, ctx.makeImage()!, props as CFDictionary)
        #expect(CGImageDestinationFinalize(dest))
        return url
    }

    @Test func ドットだけの値はUnknownになる() throws {
        let url = try makeJPEG(
            tiff: [kCGImagePropertyTIFFMake as String: "..", kCGImagePropertyTIFFModel as String: "."],
            exif: [kCGImagePropertyExifLensModel as String: " .. "])
        let f = ExifReader.read(from: url, config: ImanageConfig())
        #expect(f.maker == "Unknown")
        #expect(f.model == "Unknown")
        #expect(f.lens == "Unknown")
    }

    @Test func 普通の値やドットを含む名前はそのまま() throws {
        let url = try makeJPEG(
            tiff: [kCGImagePropertyTIFFMake as String: "SONY", kCGImagePropertyTIFFModel as String: "ILCE-7M4..x"])
        let f = ExifReader.read(from: url, config: ImanageConfig())
        #expect(f.maker == "SONY")
        #expect(f.model == "ILCE-7M4..x")
    }
}
