import XCTest
@testable import SwiftMediaMetadata

final class WebPParserTests: XCTestCase {

    func testParseMinimalWebP() throws {
        let webp = TestFixtures.minimalWebP()
        let file = try WebPParser.parse(webp)

        XCTAssertFalse(file.chunks.isEmpty)
        XCTAssertNotNil(file.findChunk("VP8 "))
    }

    func testParseWebPWithVP8X() throws {
        let webp = TestFixtures.webpWithExif(make: "Canon")
        let file = try WebPParser.parse(webp)

        XCTAssertNotNil(file.findChunk("VP8X"))
        XCTAssertNotNil(file.findChunk("EXIF"))
    }

    func testWebPWithExif() throws {
        let webp = TestFixtures.webpWithExif(make: "Sony", model: "A7R V")
        let metadata = try ImageMetadata.read(from: webp)

        XCTAssertEqual(metadata.format, .webp)
        XCTAssertNotNil(metadata.exif)
        XCTAssertEqual(metadata.exif?.make, "Sony")
        XCTAssertEqual(metadata.exif?.model, "A7R V")
    }

    func testWebPWithoutMetadata() throws {
        let webp = TestFixtures.minimalWebP()
        let metadata = try ImageMetadata.read(from: webp)

        XCTAssertEqual(metadata.format, .webp)
        XCTAssertNil(metadata.exif)
        XCTAssertNil(metadata.xmp)
    }

    func testInvalidWebPThrows() {
        let garbage = Data(repeating: 0xCC, count: 20)
        XCTAssertThrowsError(try WebPParser.parse(garbage))
    }

    func testWebPTooSmallThrows() {
        XCTAssertThrowsError(try WebPParser.parse(Data([0x52, 0x49])))
    }

    func testWebPMissingWebPSignatureThrows() {
        // Valid RIFF header but wrong form type
        var data = Data("RIFF".utf8)
        data.append(contentsOf: [0x04, 0x00, 0x00, 0x00]) // size
        data.append(contentsOf: "AVI ".utf8) // Not WEBP
        XCTAssertThrowsError(try WebPParser.parse(data))
    }

    func testFormatDetectionFromMagicBytes() {
        let webp = TestFixtures.minimalWebP()
        let format = FormatDetector.detect(webp)
        XCTAssertEqual(format, .webp)
    }

    func testFormatDetectionFromExtension() {
        let format = FormatDetector.detectFromExtension("webp")
        XCTAssertEqual(format, .webp)
    }

    func testChunkPaddingHandled() throws {
        // Create WebP with odd-sized EXIF chunk to test padding
        let oddExif = Data(repeating: 0x42, count: 11) // Odd length
        let webp = TestFixtures.minimalWebP(exifTIFFData: oddExif)
        let file = try WebPParser.parse(webp)

        // Should still parse all chunks (VP8X, VP8, EXIF)
        XCTAssertNotNil(file.findChunk("VP8X"))
        XCTAssertNotNil(file.findChunk("VP8 "))
        XCTAssertNotNil(file.findChunk("EXIF"))
    }

    func testWebPWithXMP() throws {
        let xmpXML = """
        <?xml version="1.0"?>
        <x:xmpmeta xmlns:x="adobe:ns:meta/">
          <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
            <rdf:Description rdf:about=""
              xmlns:photoshop="http://ns.adobe.com/photoshop/1.0/"
              photoshop:Headline="WebP Test"
              photoshop:City="Oslo"/>
          </rdf:RDF>
        </x:xmpmeta>
        """
        let webp = TestFixtures.minimalWebP(xmpData: Data(xmpXML.utf8))
        let metadata = try ImageMetadata.read(from: webp)

        XCTAssertEqual(metadata.format, .webp)
        XCTAssertEqual(metadata.xmp?.headline, "WebP Test")
        XCTAssertEqual(metadata.xmp?.city, "Oslo")
    }

    func testWebPWithAPP1PrefixedExifLittleEndian() throws {
        let app1Exif = TestFixtures.exifAPP1Data(byteOrder: .littleEndian, ifd0Entries: [
            (tag: ExifTag.make, stringValue: "Apple"),
            (tag: ExifTag.model, stringValue: "iPhone 16 Pro"),
        ])
        let webp = TestFixtures.minimalWebP(exifTIFFData: app1Exif)
        let metadata = try ImageMetadata.read(from: webp)

        XCTAssertEqual(metadata.format, .webp)
        XCTAssertEqual(metadata.exif?.byteOrder, .littleEndian)
        XCTAssertEqual(metadata.exif?.make, "Apple")
        XCTAssertEqual(metadata.exif?.model, "iPhone 16 Pro")
    }

    func testWebPWithAPP1PrefixedExifBigEndian() throws {
        let app1Exif = TestFixtures.exifAPP1Data(byteOrder: .bigEndian, ifd0Entries: [
            (tag: ExifTag.make, stringValue: "Canon"),
            (tag: ExifTag.model, stringValue: "EOS R5"),
        ])
        let webp = TestFixtures.minimalWebP(exifTIFFData: app1Exif)
        let metadata = try ImageMetadata.read(from: webp)

        XCTAssertEqual(metadata.format, .webp)
        XCTAssertEqual(metadata.exif?.byteOrder, .bigEndian)
        XCTAssertEqual(metadata.exif?.make, "Canon")
        XCTAssertEqual(metadata.exif?.model, "EOS R5")
    }

    func testWebPWithFullAPP1MarkerPrefixedExif() throws {
        let app1Payload = TestFixtures.exifAPP1Data(byteOrder: .bigEndian, ifd0Entries: [
            (tag: ExifTag.make, stringValue: "Leica"),
            (tag: ExifTag.model, stringValue: "Q3"),
        ])
        let segmentLength = UInt16(app1Payload.count + 2)
        var wrapped = Data([0xFF, 0xE1, UInt8(segmentLength >> 8), UInt8(segmentLength & 0xFF)])
        wrapped.append(app1Payload)

        let webp = TestFixtures.minimalWebP(exifTIFFData: wrapped)
        let metadata = try ImageMetadata.read(from: webp)

        XCTAssertEqual(metadata.exif?.make, "Leica")
        XCTAssertEqual(metadata.exif?.model, "Q3")
    }

    func testWebPWithISOBMFFOffsetPrefixedExif() throws {
        // Variant A: 4-byte offset 6 + "Exif\0\0" + TIFF
        let app1Payload = TestFixtures.exifAPP1Data(byteOrder: .littleEndian, ifd0Entries: [
            (tag: ExifTag.make, stringValue: "Nikon"),
            (tag: ExifTag.model, stringValue: "Z8"),
        ])
        var boxedWithExifHeader = Data([0x00, 0x00, 0x00, 0x06])
        boxedWithExifHeader.append(app1Payload)

        let webpA = TestFixtures.minimalWebP(exifTIFFData: boxedWithExifHeader)
        let metaA = try ImageMetadata.read(from: webpA)
        XCTAssertEqual(metaA.exif?.make, "Nikon")
        XCTAssertEqual(metaA.exif?.model, "Z8")

        // Variant B: 4-byte offset 0 + bare TIFF
        var boxedBare = Data([0x00, 0x00, 0x00, 0x00])
        boxedBare.append(TestFixtures.tiffWithExif(make: "Sony", model: "A1"))

        let webpB = TestFixtures.minimalWebP(exifTIFFData: boxedBare)
        let metaB = try ImageMetadata.read(from: webpB)
        XCTAssertEqual(metaB.exif?.make, "Sony")
        XCTAssertEqual(metaB.exif?.model, "A1")
    }

    func testWebPWithOddLengthAndTrailingPaddedAPP1Exif() throws {
        var app1Exif = TestFixtures.exifAPP1Data(byteOrder: .littleEndian, ifd0Entries: [
            (tag: ExifTag.make, stringValue: "Fuji"),
        ])
        // Force odd payload length with trailing null padding inside chunk
        if app1Exif.count % 2 == 0 {
            app1Exif.append(0x00)
        }
        let webp = TestFixtures.minimalWebP(exifTIFFData: app1Exif)
        let metadata = try ImageMetadata.read(from: webp)

        XCTAssertEqual(metadata.exif?.make, "Fuji")
    }

    func testWebPWithEmptyExifPrefixOrZeroPlaceholderReturnsNil() throws {
        // Just "Exif\0\0" with no TIFF data
        let emptyPrefixWebP = TestFixtures.minimalWebP(exifTIFFData: Data([0x45, 0x78, 0x69, 0x66, 0x00, 0x00]))
        let metaA = try ImageMetadata.read(from: emptyPrefixWebP)
        XCTAssertNil(metaA.exif)

        // All-zero placeholder chunk
        let zeroChunkWebP = TestFixtures.minimalWebP(exifTIFFData: Data(repeating: 0x00, count: 8))
        let metaB = try ImageMetadata.read(from: zeroChunkWebP)
        XCTAssertNil(metaB.exif)
    }

    func testWebPWithMalformedExifThrowsInvalidTIFFHeader() {
        let garbage = TestFixtures.minimalWebP(exifTIFFData: Data("NotATiffHeader!".utf8))
        XCTAssertThrowsError(try ImageMetadata.read(from: garbage)) { error in
            guard case MetadataError.invalidTIFFHeader = error else {
                XCTFail("Expected invalidTIFFHeader, got \(error)")
                return
            }
        }

        var prefixedGarbage = Data([0x45, 0x78, 0x69, 0x66, 0x00, 0x00])
        prefixedGarbage.append(contentsOf: "BADHDR!!".utf8)
        let prefixedGarbageWebP = TestFixtures.minimalWebP(exifTIFFData: prefixedGarbage)
        XCTAssertThrowsError(try ImageMetadata.read(from: prefixedGarbageWebP)) { error in
            guard case MetadataError.invalidTIFFHeader = error else {
                XCTFail("Expected invalidTIFFHeader, got \(error)")
                return
            }
        }
    }
}
