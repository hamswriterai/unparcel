import Foundation
import zlib

/// Adapt encrypted 7z streams to the macOS libarchive reader. The archive
/// view is virtual. Only header metadata and bounded read buffers are held
/// in memory, and libarchive still handles compression, paths and file CRCs.
enum SevenZip {
    static let invalid = ExtractionError.invalid("The 7z archive is incomplete or damaged.")
    private static let maxHeader = 16 * 1024 * 1024
    private static let signature = Data([0x37, 0x7a, 0xbc, 0xaf, 0x27, 0x1c, 0, 4])
    private static let aesID = Data([0x06, 0xf1, 0x07, 0x01])

    private struct Cursor {
        let data: Data
        var position = 0
        var marker: UInt8? { position < data.count ? data[position] : nil }

        mutating func take(_ count: Int) throws -> Data {
            guard count >= 0, count <= data.count - position else { throw invalid }
            defer { position += count }
            return data.subdata(in: position..<(position + count))
        }

        mutating func byte() throws -> UInt8 {
            guard let value = marker else { throw invalid }
            position += 1
            return value
        }

        mutating func require(_ expected: UInt8) throws {
            guard try byte() == expected else { throw invalid }
        }

        mutating func number(max: Int = Int.max) throws -> Int {
            let first = try byte()
            var value: UInt64 = 0
            for i in 0..<8 {
                let mask = UInt8(0x80 >> i)
                if first & mask == 0 {
                    value |= UInt64(first & (mask - 1)) << (8 * i)
                    break
                }
                value |= UInt64(try byte()) << (8 * i)
            }
            guard value <= UInt64(max) else { throw invalid }
            return Int(value)
        }

        mutating func digests(_ count: Int) throws -> [UInt32?] {
            let mask = try byte() == 0 ? try take((count + 7) / 8) : nil
            return try (0..<count).map { i in
                if let mask, (mask[i / 8] >> (7 - i % 8)) & 1 == 0 { return nil }
                return try take(4).withUnsafeBytes { $0.loadUnaligned(as: UInt32.self) }
            }
        }
    }

    private static func integer<T: FixedWidthInteger>(_ number: T) -> Data {
        withUnsafeBytes(of: number.littleEndian) { Data($0) }
    }

    // A 7z NUMBER may always use the full nine-byte representation.
    private static func number(_ n: Int) -> Data {
        n < 128 ? Data([UInt8(n)]) : Data([255]) + integer(UInt64(n))
    }

    private static func checksum(_ data: Data) -> Data {
        let crc = data.withUnsafeBytes { crc32(0, $0.bindMemory(to: UInt8.self).baseAddress, uInt(data.count)) }
        return integer(UInt32(truncatingIfNeeded: crc))
    }

    private static func container(_ streams: [ByteStream], _ header: Data) throws -> ByteStream {
        let body = try ByteStream.joined(streams)
        let start = integer(UInt64(body.length)) + integer(UInt64(header.count)) + checksum(header)
        return try .joined([.memory(signature + checksum(start) + start), body, .memory(header)])
    }

    private struct Folder {
        var methods: [Data] = []
        var encryption: Data?
        var sizes: [Int] = []

        init(_ cursor: inout Cursor) throws {
            let count = try cursor.number(max: 16)
            guard count > 0 else { throw invalid }
            for index in 0..<count {
                let begin = cursor.position
                let flags = try cursor.byte()
                // Support single-input chains such as AES → LZMA2 → BCJ.
                guard flags & 0xd0 == 0 else { throw ExtractionError.unsupportedEncryption }
                let id = try cursor.take(Int(flags & 15))
                let size = flags & 0x20 == 0 ? 0 : try cursor.number(max: 65536)
                let properties = try cursor.take(size)
                if id == aesID {
                    guard index == 0 else { throw ExtractionError.unsupportedEncryption }
                    encryption = properties
                } else {
                    methods.append(cursor.data.subdata(in: begin..<cursor.position))
                }
            }
            for i in 1..<count {
                guard try cursor.number() == i, try cursor.number() == i - 1 else {
                    throw ExtractionError.unsupportedEncryption
                }
            }
        }

        var descriptor: Data {
            if methods.isEmpty { return Data([1, 1, 0]) } // store
            var data = number(methods.count)
            for method in methods { data.append(method) }
            for i in 1..<methods.count { data += number(i) + number(i - 1) }
            return data
        }
    }

    private struct View {
        let streams: [ByteStream]
        let metadata: Data
        let decodedSize: Int
        let checks: SevenZipChecks
    }

    private static func checks(_ input: Cursor, folders: [Folder], crc: [UInt32?]) throws -> SevenZipChecks {
        var cursor = input
        if cursor.marker == 8 { _ = try cursor.byte() }
        var counts = [Int](repeating: 1, count: folders.count)
        var total = counts.count
        if cursor.marker == 13 {
            _ = try cursor.byte()
            total = 0
            for i in folders.indices {
                counts[i] = try cursor.number(max: 100_000 - total)
                total += counts[i]
            }
        }
        let hasSizes = cursor.marker == 9
        if hasSizes { _ = try cursor.byte() }
        var sizes = [[Int]]()
        var digestCount = 0
        for i in folders.indices {
            var remaining = folders[i].sizes.last!
            var files = [Int]()
            for j in 0..<counts[i] {
                let last = j + 1 == counts[i]
                guard last || hasSizes else { throw invalid }
                let size = last ? remaining : try cursor.number(max: remaining)
                remaining -= size
                files.append(size)
            }
            guard remaining == 0 else { throw invalid }
            sizes.append(files)
            if counts[i] != 1 || crc[i] == nil { digestCount += counts[i] }
        }
        var digests = [UInt32?](repeating: nil, count: digestCount)
        if cursor.marker == 10 {
            _ = try cursor.byte()
            digests = try cursor.digests(digestCount)
        }
        try cursor.require(0)
        var blocks = [SevenZipChecks.Block]()
        var next = 0
        for i in folders.indices {
            if let expected = crc[i] {
                blocks.append(.init(size: folders[i].sizes.last!, crc: expected))
                if counts[i] != 1 { next += counts[i] }
            } else {
                for size in sizes[i] {
                    let digest = digests[next]
                    if size > 0 && folders[i].encryption != nil && digest == nil {
                        throw ExtractionError.invalid("This encrypted 7z archive lacks a checksum for verifying the password.")
                    }
                    blocks.append(.init(size: size, crc: digest))
                    next += 1
                }
            }
        }
        return SevenZipChecks(blocks)
    }

    /// Parse PackInfo and UnpackInfo, then preserve the original CRCs,
    /// substream boundaries and file metadata after the unpack sizes.
    private static func parse(_ cursor: inout Cursor, source: ByteStream, aes: SevenZipAES) throws -> View {
        try cursor.require(6)
        let offset = try cursor.number(max: source.length - 32)
        let count = try cursor.number(max: 100_000)
        guard count > 0 else { throw invalid }
        try cursor.require(9)
        let packedSizes = try (0..<count).map { _ in try cursor.number(max: source.length) }
        if cursor.marker == 10 {
            _ = try cursor.byte()
            _ = try cursor.digests(count)
        }
        try cursor.require(0)
        try cursor.require(7)
        try cursor.require(11)
        guard try cursor.number() == count else { throw ExtractionError.unsupportedEncryption }
        try cursor.require(0)
        var folders = try (0..<count).map { _ in try Folder(&cursor) }
        try cursor.require(12)
        var start = 32 + offset
        var streams = [ByteStream]()
        for i in folders.indices {
            if Task.isCancelled { throw ExtractionError.cancelled }
            let length = packedSizes[i]
            guard length <= source.length - start else { throw invalid }
            let part = ByteStream(length: length) { [start] in try source.read(start + $0, $1) }
            start += length
            if let properties = folders[i].encryption {
                let size = try cursor.number(max: length)
                streams.append(try aes.decode(part, properties: properties, length: size))
                if folders[i].methods.isEmpty { folders[i].sizes = [size] }
            } else {
                streams.append(part)
            }
            for _ in folders[i].methods { folders[i].sizes.append(try cursor.number()) }
        }
        var info = Data([6, 0]) + number(count) + Data([9])
        for stream in streams { info += number(stream.length) }
        info += Data([0, 7, 11]) + number(count) + Data([0])
        for folder in folders { info += folder.descriptor }
        info += Data([12])
        for folder in folders {
            for size in folder.sizes { info += number(size) }
        }
        var crc = [UInt32?](repeating: nil, count: count)
        if cursor.marker == 10 {
            let begin = cursor.position
            _ = try cursor.byte()
            crc = try cursor.digests(count)
            info += cursor.data.subdata(in: begin..<cursor.position)
        }
        try cursor.require(0)
        info.append(0)
        // Some 7z writers omit the optional empty SubStreamsInfo. The macOS
        // decoder requires it when processing the header as a file.
        if cursor.marker == 0 { info += Data([8, 0]) }
        info += cursor.data.suffix(from: cursor.position)
        return View(streams: streams, metadata: info, decodedSize: folders[0].sizes.last!,
                    checks: try checks(cursor, folders: folders, crc: crc))
    }

    private static func decodeHeader(_ view: View) throws -> Data {
        guard view.streams.count == 1, view.decodedSize > 0, view.decodedSize <= maxHeader else {
            throw ExtractionError.limit
        }
        // Present the encoded header to the OS as a single in-memory file.
        let file = Data([5, 1, 17, 5, 0, 104, 0, 0, 0, 0, 0])
        let input = ArchiveInput(try container(view.streams, Data([1, 4]) + view.metadata + file))
        guard let reader = archive_read_new() else { throw invalid }
        defer { withExtendedLifetime(input) { _ = archive_read_free(reader) } }
        var item: OpaquePointer?
        guard archive_read_support_format_7zip(reader) == ARCHIVE_OK,
              input.openArchive(reader) == ARCHIVE_OK,
              archive_read_next_header(reader, &item) == ARCHIVE_OK else { throw ExtractionError.password }
        var data = Data(count: view.decodedSize)
        let n = data.withUnsafeMutableBytes { archive_read_data(reader, $0.baseAddress, $0.count) }
        var extra: UInt8 = 0
        guard n == data.count, archive_read_data(reader, &extra, 1) == 0, data.first == 1 else {
            throw ExtractionError.password
        }
        try data.withUnsafeBytes { try view.checks.update($0.baseAddress!, count: $0.count) }
        try view.checks.finish()
        return data
    }

    static func open(_ source: ByteStream, password: String) throws -> (ByteStream, SevenZipChecks) {
        let start = try source.read(0, 32)
        guard start.prefix(6) == signature.prefix(6), checksum(Data(start.suffix(20))) == start[8..<12] else {
            throw invalid
        }
        let offset = start.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 12, as: UInt64.self) }
        let size = start.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 20, as: UInt64.self) }
        guard offset <= UInt64(source.length - 32), size <= maxHeader else { throw invalid }
        let raw = try source.read(32 + Int(offset), Int(size))
        guard checksum(raw) == start[28..<32] else { throw invalid }
        let aes = try SevenZipAES(password: password)
        var cursor = Cursor(data: raw)
        if cursor.marker == 23 {
            _ = try cursor.byte()
            let view = try parse(&cursor, source: source, aes: aes)
            cursor = Cursor(data: try decodeHeader(view))
        }
        try cursor.require(1)
        if cursor.marker == 5 { return try (container([], cursor.data), SevenZipChecks([])) }
        guard try cursor.byte() == 4 else { throw ExtractionError.unsupportedEncryption }
        let body = try parse(&cursor, source: source, aes: aes)
        return try (container(body.streams, Data([1, 4]) + body.metadata), body.checks)
    }
}
