import Foundation

/// Parse WebP files stored in the RIFF container format.
///
/// WebP RIFF structure:
/// ```
/// "RIFF" <file-size-minus-8> "WEBP"
///   chunk1: <FourCC> <size:LE-u32> <payload> [padding]
///   chunk2: ...
/// ```
///
/// Metadata chunks:
/// - "EXIF" — Exif data (raw TIFF bytes)
/// - "XMP " — XMP data (UTF-8 XML)
/// - "ICCP" — ICC color profile
/// - "VP8X" — Extended format header with feature flags
public struct WebPParser: Sendable {

    /// Parse a WebP file from raw data.
    public static func parse(_ data: Data) throws -> WebPFile {
        guard data.count >= 12 else {
            throw MetadataError.invalidWebP("File too small")
        }

        // Verify RIFF header
        let riff = String(data: data[data.startIndex ..< data.startIndex + 4], encoding: .ascii)
        guard riff == "RIFF" else {
            throw MetadataError.invalidWebP("Missing RIFF header")
        }

        // Verify WEBP signature at offset 8
        let webp = String(data: data[data.startIndex + 8 ..< data.startIndex + 12], encoding: .ascii)
        guard webp == "WEBP" else {
            throw MetadataError.invalidWebP("Missing WEBP signature")
        }

        // Parse chunks starting at offset 12 (after "RIFF" + size + "WEBP")
        var chunks: [WebPChunk] = []
        var offset = data.startIndex + 12

        while offset + 8 <= data.endIndex {
            // FourCC (4 bytes)
            let fourCC = String(data: data[offset ..< offset + 4], encoding: .ascii) ?? "????"

            // Chunk size (4 bytes, little-endian)
            let size = Int(data[offset + 4])
                | (Int(data[offset + 5]) << 8)
                | (Int(data[offset + 6]) << 16)
                | (Int(data[offset + 7]) << 24)

            let payloadStart = offset + 8
            let payloadEnd = min(payloadStart + size, data.endIndex)

            guard payloadStart <= data.endIndex else { break }

            let payload = data[payloadStart ..< payloadEnd]
            chunks.append(WebPChunk(fourCC: fourCC, data: Data(payload)))

            // Advance past payload + optional padding byte (chunks are 2-byte aligned)
            let paddedSize = size + (size & 1)
            offset = payloadStart + paddedSize
        }

        return WebPFile(chunks: chunks)
    }

    /// Extract Exif data from a WebP file's EXIF chunk.
    ///
    /// Per the WebP container specification, the `EXIF` chunk payload is raw TIFF data
    /// (`II*\0` or `MM\0*`). Many real-world encoders (ImageIO, Pillow, ImageMagick,
    /// libwebp wrappers, etc.) instead write a JPEG APP1 `"Exif\0\0"` header (or full
    /// APP1 marker / ISOBMFF 4-byte offset prefix) before the TIFF header. This method
    /// accepts both spec-compliant bare TIFF payloads and these prefixed variants.
    public static func extractExif(from file: WebPFile) throws -> ExifData? {
        guard let chunk = file.findChunk("EXIF") else { return nil }
        guard let tiffStart = try exifTIFFStartOffset(in: chunk.data) else { return nil }
        let tiffData = tiffStart == 0
            ? chunk.data
            : Data(chunk.data.suffix(from: chunk.data.startIndex + tiffStart))
        return try ExifReader.readFromTIFF(data: tiffData)
    }

    /// Locate the start offset of the TIFF header inside a WebP `EXIF` chunk payload.
    ///
    /// - Returns: The byte offset of the TIFF header (`II*\0` or `MM\0*`), or `nil` if the
    ///   chunk is empty, all-zero padding, or contains only an empty `"Exif\0\0"` header.
    /// - Throws: `MetadataError.invalidTIFFHeader` if the payload does not contain a valid
    ///   TIFF header at a recognized offset.
    static func exifTIFFStartOffset(in data: Data) throws -> Int? {
        guard !data.isEmpty else { return nil }

        // 1. Spec-compliant bare TIFF header at offset 0.
        if hasTIFFHeader(in: data, at: 0) {
            return 0
        }

        // 2. JPEG APP1 "Exif\0\0" prefix (6 bytes).
        if hasExifPrefix(in: data, at: 0) {
            if data.count == 6 { return nil }
            if hasTIFFHeader(in: data, at: 6) {
                return 6
            }
            throw MetadataError.invalidTIFFHeader
        }

        // 3. Full JPEG APP1 segment header: 0xFF 0xE1 <len:2> "Exif\0\0" (10 bytes).
        if data.count >= 10,
           data[data.startIndex] == 0xFF,
           data[data.startIndex + 1] == 0xE1,
           hasExifPrefix(in: data, at: 4) {
            if data.count == 10 { return nil }
            if hasTIFFHeader(in: data, at: 10) {
                return 10
            }
            throw MetadataError.invalidTIFFHeader
        }

        // 4. ISOBMFF-style 4-byte big-endian offset prefix (e.g. 0x00000000 + TIFF,
        //    or 0x00000006 + "Exif\0\0" + TIFF) copied verbatim from HEIF/AVIF/JXL.
        if data.count >= 12 {
            let s = data.startIndex
            let prefixOffset = (UInt32(data[s]) << 24)
                | (UInt32(data[s + 1]) << 16)
                | (UInt32(data[s + 2]) << 8)
                | UInt32(data[s + 3])
            if prefixOffset <= 16 {
                let candidate = 4 + Int(prefixOffset)
                if hasTIFFHeader(in: data, at: candidate) {
                    return candidate
                }
            }
        }

        // Empty / zero-filled placeholder EXIF chunk.
        if data.allSatisfy({ $0 == 0 }) {
            return nil
        }

        throw MetadataError.invalidTIFFHeader
    }

    private static func hasTIFFHeader(in data: Data, at offset: Int) -> Bool {
        guard offset >= 0, offset + 4 <= data.count else { return false }
        let i = data.startIndex + offset
        let b0 = data[i], b1 = data[i + 1], b2 = data[i + 2], b3 = data[i + 3]
        let isLittleEndian = (b0 == 0x49 && b1 == 0x49 && b2 == 0x2A && b3 == 0x00) // "II*\0"
        let isBigEndian    = (b0 == 0x4D && b1 == 0x4D && b2 == 0x00 && b3 == 0x2A) // "MM\0*"
        return isLittleEndian || isBigEndian
    }

    private static func hasExifPrefix(in data: Data, at offset: Int) -> Bool {
        guard offset >= 0, offset + 6 <= data.count else { return false }
        let i = data.startIndex + offset
        return data[i] == 0x45     // 'E'
            && data[i + 1] == 0x78 // 'x'
            && data[i + 2] == 0x69 // 'i'
            && data[i + 3] == 0x66 // 'f'
            && data[i + 4] == 0x00
            && data[i + 5] == 0x00
    }

    /// Extract XMP data from a WebP file's XMP chunk.
    public static func extractXMP(from file: WebPFile) throws -> XMPData? {
        guard let chunk = file.findChunk("XMP ") else { return nil }
        guard !chunk.data.isEmpty else { return nil }
        return try XMPReader.readFromXML(chunk.data)
    }

    /// Extract ICC profile from a WebP file's ICCP chunk.
    public static func extractICCProfile(from file: WebPFile) -> ICCProfile? {
        guard let chunk = file.findChunk("ICCP") else { return nil }
        guard chunk.data.count >= 128 else { return nil }
        return ICCProfile(data: chunk.data)
    }
}
