import Foundation

/// Inspect only volume framing. libarchive handles file names, data and CRCs.
/// RAR5 can otherwise report EOF after the first fragment of a split file.
enum RARVolumes {
    static let invalid = ExtractionError.invalid("These RAR volumes are damaged, out of order, or from different sets.")

    private struct Header {
        let bytes: Data
        var pos = 0

        mutating func integer(_ count: Int) throws -> Int {
            guard bytes.count - pos >= count else { throw invalid }
            var value = 0
            for shift in 0..<count {
                value |= Int(bytes[pos]) << (shift * 8)
                pos += 1
            }
            return value
        }

        mutating func variable() throws -> Int {
            var value = 0
            for shift in stride(from: 0, to: 63, by: 7) {
                let byte = try integer(1)
                value |= (byte & 127) << shift
                if byte < 128 { return value }
            }
            throw invalid
        }
    }

    private static func version(_ file: ByteStream) throws -> Int? {
        let bytes = try file.read(0, min(8, file.length))
        if bytes.starts(with: [82, 97, 114, 33, 26, 7, 0]) { return 4 }
        if bytes.starts(with: [82, 97, 114, 33, 26, 7, 1, 0]) { return 5 }
        return nil
    }

    static func isMultipart(_ file: ByteStream) throws -> Bool {
        guard let version = try version(file) else { return false }
        var first = Header(bytes: try file.read(0, min(96, file.length)), pos: version == 4 ? 9 : 12)
        if version == 4 {
            guard try first.integer(1) == 0x73 else { throw invalid }
            return try first.integer(2) & 1 != 0
        }
        _ = try first.variable()
        let kind = try first.variable()
        if kind == 4 { throw ExtractionError.unsupportedEncryption }
        guard kind == 1 else { throw invalid }
        let flags = try first.variable()
        if flags & 1 != 0 { _ = try first.variable() }
        if flags & 2 != 0 { _ = try first.variable() }
        return try first.variable() & 1 != 0
    }

    struct Inspection {
        let version: Int
        let more: Bool
        let split: Bool
        let entries: Int
        let startOfFiles: Int
        let endOfFiles: Int
    }

    static func inspect(_ file: ByteStream, index: Int, continued: Bool,
                        cancelled: () -> Bool) throws -> Inspection {
        guard let version = try version(file), try isMultipart(file) else { throw invalid }
        var offset = version == 4 ? 7 : 8
        var split = false
        var startOfFiles = 0, entries = 0
        var expectingContinuation = continued
        func record(before: Bool, after: Bool) throws {
            guard before == expectingContinuation else { throw invalid }
            expectingContinuation = false
            if !before { entries += 1 }
            split = after
        }
        func result(_ more: Bool) throws -> Inspection {
            guard !expectingContinuation, startOfFiles > 0 else { throw invalid }
            return Inspection(version: version, more: more || split, split: split, entries: entries,
                              startOfFiles: startOfFiles, endOfFiles: offset)
        }
        for _ in 0..<200_000 {
            if cancelled() { throw ExtractionError.cancelled }
            var block = Header(bytes: try file.read(offset, min(96, file.length - offset)))
            let size: Int, data: Int
            if version == 4 {
                block.pos = 2
                let kind = try block.integer(1)
                let flags = try block.integer(2)
                size = try block.integer(2)
                var packed = flags & 0x8000 != 0 ? try block.integer(4) : 0
                if kind == 0x73 {
                    if flags & 0x80 != 0 { throw ExtractionError.unsupportedEncryption }
                    if index > 1 && flags & 0x100 != 0 { throw invalid }
                } else if kind == 0x74 {
                    try record(before: flags & 1 != 0, after: flags & 2 != 0)
                    if flags & 0x100 != 0 {
                        block.pos = 32
                        let high = try block.integer(4)
                        guard high < 0x80000000 else { throw invalid }
                        packed |= high << 32
                    }
                } else if kind == 0x7b {
                    guard size >= block.pos, size <= file.length - offset else { throw invalid }
                    return try result(flags & 1 != 0)
                }
                data = packed
            } else {
                block.pos = 4
                let headerSize = try block.variable()
                guard headerSize <= 2 * 1024 * 1024 else { throw invalid }
                size = block.pos + headerSize
                let kind = try block.variable()
                let flags = try block.variable()
                if flags & 1 != 0 { _ = try block.variable() }
                data = flags & 2 != 0 ? try block.variable() : 0
                if kind == 1 {
                    let archiveFlags = try block.variable()
                    let number = archiveFlags & 2 != 0 ? try block.variable() : 0
                    guard number == index - 1 else { throw invalid }
                } else if kind == 2 {
                    try record(before: flags & 8 != 0, after: flags & 16 != 0)
                } else if kind == 5 {
                    let end = try block.variable()
                    guard size >= block.pos, size <= file.length - offset else { throw invalid }
                    return try result(end & 1 != 0)
                }
            }
            guard size >= block.pos, size <= file.length - offset, data <= file.length - offset - size else {
                throw invalid
            }
            offset += size + data
            if startOfFiles == 0 { startOfFiles = offset }
        }
        throw ExtractionError.limit
    }
}
