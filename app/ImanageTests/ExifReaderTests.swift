import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

/// EXIF の数値の読み取り（ExifReader.read）のテスト。
/// 露出時間 0 の写真で 1/0 が無限大になり、Int(無限大) でアプリが強制終了していた（実測、SIGTRAP）。
@Suite struct ExifReaderTests {
    /// 1×1 の JPEG を、指定した EXIF 付きで書き出す（自作素材）
    func makeJPEG(exif: [String: Any]) throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("imanage-exif-\(UUID().uuidString).jpg")
        let ctx = CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                            space: CGColorSpaceCreateDeviceRGB(),
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let image = ctx.makeImage()!
        let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
        let props: [String: Any] = [
            kCGImagePropertyExifDictionary as String: exif,
            kCGImagePropertyTIFFDictionary as String: [kCGImagePropertyTIFFMake as String: "TestCam"],
        ]
        CGImageDestinationAddImage(dest, image, props as CFDictionary)
        #expect(CGImageDestinationFinalize(dest))
        return url
    }

    @Test func 露出時間0でも落ちずにUnknownになる() throws {
        let url = try makeJPEG(exif: [
            kCGImagePropertyExifExposureTime as String: 0.0,
            kCGImagePropertyExifFNumber as String: 2.8,
        ])
        let f = ExifReader.read(from: url, config: ImanageConfig())
        #expect(f.shutterSpeed == "Unknown")
        #expect(f.fNumber == "F2.8")
        #expect(f.maker == "TestCam")
    }

    @Test func 普通の露出時間はこれまでどおり() throws {
        let url = try makeJPEG(exif: [kCGImagePropertyExifExposureTime as String: 0.004])
        #expect(ExifReader.read(from: url, config: ImanageConfig()).shutterSpeed == "1/250s")
        let slow = try makeJPEG(exif: [kCGImagePropertyExifExposureTime as String: 2.0])
        #expect(ExifReader.read(from: slow, config: ImanageConfig()).shutterSpeed == "2s")
    }

    @Test func 整数にできない値はnil() {
        #expect(ExifReader.exactInt(.infinity) == nil)
        #expect(ExifReader.exactInt(-.infinity) == nil)
        #expect(ExifReader.exactInt(.nan) == nil)
        #expect(ExifReader.exactInt(1e300) == nil)
        #expect(ExifReader.exactInt(35.7) == 35)
    }
}
