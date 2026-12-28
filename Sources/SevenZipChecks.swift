import Foundation
import zlib

/// A 7z folder may cover several files (a solid block). Verify the decoded
/// byte sequence even if the OS decoder does not expose a file-level CRC.
final class SevenZipChecks {
    struct Block {
        let size: Int
        let crc: UInt32?
    }
    private let blocks: [Block]
    private var index = 0
    private var position = 0
    private var crc: uLong = 0

    init(_ blocks: [Block]) { self.blocks = blocks }

    private func advance() throws {
        while index < blocks.count && position == blocks[index].size {
            if let expected = blocks[index].crc, crc != expected { throw ExtractionError.password }
            index += 1
            position = 0
            crc = 0
        }
    }

    func update(_ bytes: UnsafeRawPointer, count: Int) throws {
        var done = 0
        while done < count {
            try advance()
            guard index < blocks.count else { throw SevenZip.invalid }
            let length = min(blocks[index].size - position, count - done)
            let start = bytes.advanced(by: done).assumingMemoryBound(to: UInt8.self)
            crc = crc32(crc, start, uInt(length))
            done += length
            position += length
        }
    }

    func finish() throws {
        try advance()
        guard index == blocks.count else { throw SevenZip.invalid }
    }
}
