import XCTest
@testable import SwiftMediaMetadata

final class WebPWriterTests: XCTestCase {

    func testExifRoundTrip() throws {
        let original = TestFixtures.webpWithExif(make: "Nikon", model: "Z9")
        let metadata = try ImageMetadata.read(from: original)

        XCTAssertEqual(metadata.exif?.make, "Nikon")

        let written = try metadata.writeToData()
        let reparsed = try ImageMetadata.read(from: written)

        XCTAssertEqual(reparsed.exif?.make, "Nikon")
        XCTAssertEqual(reparsed.exif?.model, "Z9")
    }

    func testXMPRoundTrip() throws {
        let original = TestFixtures.minimalWebP()
        var metadata = try ImageMetadata.read(from: original)

        metadata.xmp = XMPData()
        metadata.xmp?.headline = "WebP XMP Test"
        metadata.xmp?.city = "Trondheim"

        let written = try metadata.writeToData()
        let reparsed = try ImageMetadata.read(from: written)

        XCTAssertEqual(reparsed.xmp?.headline, "WebP XMP Test")
        XCTAssertEqual(reparsed.xmp?.city, "Trondheim")
    }

    func testExifAndXMPTogether() throws {
        let original = TestFixtures.webpWithExif(make: "Fujifilm")
        var metadata = try ImageMetadata.read(from: original)

        metadata.xmp = XMPData()
        metadata.xmp?.headline = "Combined"

        let written = try metadata.writeToData()
        let reparsed = try ImageMetadata.read(from: written)

        XCTAssertEqual(reparsed.exif?.make, "Fujifilm")
        XCTAssertEqual(reparsed.xmp?.headline, "Combined")
    }

    func testAddExifToMinimalWebP() throws {
        let original = TestFixtures.minimalWebP()
        var metadata = try ImageMetadata.read(from: original)

        XCTAssertNil(metadata.exif)

        metadata.exif = ExifData(byteOrder: .bigEndian)
        metadata.exif?.ifd0 = IFD(entries: [
            IFDEntry(tag: ExifTag.make, type: .ascii, count: 6, valueData: Data("Canon\0".utf8)),
        ])

        let written = try metadata.writeToData()
        let reparsed = try ImageMetadata.read(from: written)

        XCTAssertEqual(reparsed.exif?.make, "Canon")
    }

    func testVP8XCreatedWhenAddingMetadata() throws {
        let original = TestFixtures.minimalWebP()
        let originalFile = try WebPParser.parse(original)
        XCTAssertNil(originalFile.findChunk("VP8X"))

        var metadata = try ImageMetadata.read(from: original)
        metadata.xmp = XMPData()
        metadata.xmp?.headline = "Test"

        let written = try metadata.writeToData()
        let modifiedFile = try WebPParser.parse(written)

        XCTAssertNotNil(modifiedFile.findChunk("VP8X"))
    }

    func testVP8XFlagsUpdatedCorrectly() throws {
        let original = TestFixtures.webpWithExif(make: "Test")
        var metadata = try ImageMetadata.read(from: original)

        // Add XMP alongside existing Exif
        metadata.xmp = XMPData()
        metadata.xmp?.headline = "Flags Test"

        let written = try metadata.writeToData()
        let file = try WebPParser.parse(written)

        guard let vp8x = file.findChunk("VP8X"), vp8x.data.count >= 1 else {
            XCTFail("VP8X chunk missing"); return
        }

        let flags = vp8x.data[vp8x.data.startIndex]
        XCTAssertTrue(flags & (1 << 3) != 0, "Exif flag should be set")
        XCTAssertTrue(flags & (1 << 2) != 0, "XMP flag should be set")
    }

    func testRemoveAllMetadataDropsVP8X() throws {
        let original = TestFixtures.webpWithExif(make: "RemoveMe")
        var metadata = try ImageMetadata.read(from: original)

        metadata.exif = nil
        metadata.xmp = nil

        let written = try metadata.writeToData()
        let file = try WebPParser.parse(written)

        XCTAssertNil(file.findChunk("EXIF"))
        XCTAssertNil(file.findChunk("XMP "))
        XCTAssertNil(file.findChunk("VP8X"), "VP8X should be removed when no extended features remain")
    }

    func testRIFFHeaderCorrect() throws {
        let original = TestFixtures.webpWithExif(make: "Test")
        let written = try ImageMetadata.read(from: original).writeToData()

        XCTAssertTrue(written.count >= 12)
        let riff = String(data: written.prefix(4), encoding: .ascii)
        let webp = String(data: written[written.startIndex + 8 ..< written.startIndex + 12], encoding: .ascii)
        XCTAssertEqual(riff, "RIFF")
        XCTAssertEqual(webp, "WEBP")

        // File size field should be total size - 8
        let fileSize = UInt32(written[4]) | (UInt32(written[5]) << 8)
            | (UInt32(written[6]) << 16) | (UInt32(written[7]) << 24)
        XCTAssertEqual(Int(fileSize), written.count - 8)
    }

    func testImageDataPreserved() throws {
        let original = TestFixtures.webpWithExif(make: "Preserve")
        let originalFile = try WebPParser.parse(original)
        let originalVP8 = originalFile.findChunk("VP8 ")!.data

        var metadata = try ImageMetadata.read(from: original)
        metadata.xmp = XMPData()
        metadata.xmp?.headline = "Added"

        let written = try metadata.writeToData()
        let modifiedFile = try WebPParser.parse(written)
        let modifiedVP8 = modifiedFile.findChunk("VP8 ")!.data

        XCTAssertEqual(originalVP8, modifiedVP8, "VP8 image data should be preserved")
    }

    func testWriteReadRoundTripOnDisk() throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let fileURL = tempDir.appendingPathComponent("test.webp")
        let original = TestFixtures.webpWithExif(make: "DiskTest")
        try original.write(to: fileURL)

        var metadata = try ImageMetadata.read(from: fileURL)
        metadata.xmp = XMPData()
        metadata.xmp?.headline = "Disk Round Trip"
        try metadata.write(to: fileURL)

        let reparsed = try ImageMetadata.read(from: fileURL)
        XCTAssertEqual(reparsed.exif?.make, "DiskTest")
        XCTAssertEqual(reparsed.xmp?.headline, "Disk Round Trip")
    }

    func testWriteGPSOnBareTIFFWebP() throws {
        let original = TestFixtures.webpWithExif(make: "Sony", model: "A7 IV")
        var metadata = try ImageMetadata.read(from: original)

        metadata.setGPS(latitude: 59.913869, longitude: 10.752245, altitude: 23.5)

        let written = try metadata.writeToData()
        let reparsed = try ImageMetadata.read(from: written)

        XCTAssertEqual(reparsed.exif?.make, "Sony")
        XCTAssertEqual(reparsed.exif?.model, "A7 IV")
        XCTAssertEqual(try XCTUnwrap(reparsed.exif?.gpsLatitude), 59.913869, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(reparsed.exif?.gpsLongitude), 10.752245, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(reparsed.exif?.gpsAltitude), 23.5, accuracy: 0.01)

        let exported = MetadataExporter.buildDictionary(reparsed)
        XCTAssertEqual(exported["FileFormat"] as? String, "WebP")
        XCTAssertEqual(exported["Make"] as? String, "Sony")
        XCTAssertEqual(try XCTUnwrap(exported["GPSLatitude"] as? Double), 59.913869, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(exported["GPSLongitude"] as? Double), 10.752245, accuracy: 0.0001)
    }

    func testWriteGPSOnAPP1PrefixedExifWebP() throws {
        let xmpXML = """
        <?xml version="1.0"?>
        <x:xmpmeta xmlns:x="adobe:ns:meta/">
          <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
            <rdf:Description rdf:about=""
              xmlns:photoshop="http://ns.adobe.com/photoshop/1.0/"
              photoshop:Headline="Prefixed WebP"/>
          </rdf:RDF>
        </x:xmpmeta>
        """
        for byteOrder in [ByteOrder.littleEndian, ByteOrder.bigEndian] {
            let app1Exif = TestFixtures.exifAPP1Data(byteOrder: byteOrder, ifd0Entries: [
                (tag: ExifTag.make, stringValue: "Fujifilm"),
                (tag: ExifTag.model, stringValue: "X-T5"),
            ])
            let original = TestFixtures.minimalWebP(exifTIFFData: app1Exif, xmpData: Data(xmpXML.utf8))

            let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: tempDir) }

            let fileURL = tempDir.appendingPathComponent("prefixed.webp")
            try original.write(to: fileURL)

            var metadata = try ImageMetadata.read(from: fileURL)
            XCTAssertEqual(metadata.exif?.make, "Fujifilm")
            XCTAssertEqual(metadata.exif?.model, "X-T5")
            XCTAssertEqual(metadata.xmp?.headline, "Prefixed WebP")

            metadata.setGPS(latitude: -33.8688, longitude: 151.2093, altitude: 58.0)
            try metadata.write(to: fileURL)

            // Verify written EXIF chunk is normalized to spec-compliant bare TIFF (no "Exif\0\0" prefix)
            let writtenData = try Data(contentsOf: fileURL)
            let writtenFile = try WebPParser.parse(writtenData)
            let exifChunk = try XCTUnwrap(writtenFile.findChunk("EXIF"))
            let headerPrefix = [UInt8](exifChunk.data.prefix(4))
            let expectedHeader: [UInt8] = byteOrder == .littleEndian
                ? [0x49, 0x49, 0x2A, 0x00]
                : [0x4D, 0x4D, 0x00, 0x2A]
            XCTAssertEqual(headerPrefix, expectedHeader)

            // Verify full re-read preserves EXIF, XMP, and new GPS coordinates
            let reparsed = try ImageMetadata.read(from: fileURL)
            XCTAssertEqual(reparsed.exif?.make, "Fujifilm")
            XCTAssertEqual(reparsed.exif?.model, "X-T5")
            XCTAssertEqual(reparsed.xmp?.headline, "Prefixed WebP")
            XCTAssertEqual(try XCTUnwrap(reparsed.exif?.gpsLatitude), -33.8688, accuracy: 0.0001)
            XCTAssertEqual(try XCTUnwrap(reparsed.exif?.gpsLongitude), 151.2093, accuracy: 0.0001)
            XCTAssertEqual(try XCTUnwrap(reparsed.exif?.gpsAltitude), 58.0, accuracy: 0.01)

            let exported = MetadataExporter.buildDictionary(reparsed)
            XCTAssertEqual(exported["Make"] as? String, "Fujifilm")
            XCTAssertEqual(try XCTUnwrap(exported["GPSLatitude"] as? Double), -33.8688, accuracy: 0.0001)
            XCTAssertEqual(try XCTUnwrap(exported["GPSLongitude"] as? Double), 151.2093, accuracy: 0.0001)
        }
    }

    func testWriteGPSOnWebPWithoutExifAndEmptyExifPrefix() throws {
        // Minimal WebP with no EXIF chunk at all
        let minimal = TestFixtures.minimalWebP()
        var meta1 = try ImageMetadata.read(from: minimal)
        meta1.setGPS(latitude: 63.4305, longitude: 10.3951)
        let written1 = try meta1.writeToData()
        let reparsed1 = try ImageMetadata.read(from: written1)
        XCTAssertEqual(try XCTUnwrap(reparsed1.exif?.gpsLatitude), 63.4305, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(reparsed1.exif?.gpsLongitude), 10.3951, accuracy: 0.0001)

        // WebP with an empty "Exif\0\0" placeholder chunk
        let emptyExif = TestFixtures.minimalWebP(exifTIFFData: Data([0x45, 0x78, 0x69, 0x66, 0x00, 0x00]))
        var meta2 = try ImageMetadata.read(from: emptyExif)
        XCTAssertNil(meta2.exif)
        meta2.setGPS(latitude: 60.3913, longitude: 5.3221)
        let written2 = try meta2.writeToData()
        let reparsed2 = try ImageMetadata.read(from: written2)
        XCTAssertEqual(try XCTUnwrap(reparsed2.exif?.gpsLatitude), 60.3913, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(reparsed2.exif?.gpsLongitude), 5.3221, accuracy: 0.0001)
    }
}
