import Darwin
import Foundation

/// Random access over file parts and decoded 7z blocks. Offsets are 64-bit
/// on both supported CPUs. Reads never concatenate whole archives on disk.
struct ByteStream {
    let length: Int
    let fetch: (Int, Int) throws -> Data

    func read(_ offset: Int, _ count: Int) throws -> Data {
        guard offset >= 0, count >= 0, offset <= length, count <= length - offset else {
            throw ExtractionError.invalid("The archive is incomplete or damaged.")
        }
        return count == 0 ? Data() : try fetch(offset, count)
    }

    static func memory(_ data: Data) -> Self {
        Self(length: data.count) { data.subdata(in: $0..<($0 + $1)) }
    }

    static func file(_ descriptor: Descriptor) throws -> Self {
        var info = stat()
        guard fstat(descriptor.fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size > 0 else {
            throw ExtractionError.invalid("An archive or volume is empty or unreadable.")
        }
        return Self(length: Int(info.st_size)) { offset, count in
            var result = Data(count: count)
            try result.withUnsafeMutableBytes { bytes in
                var done = 0
                while done < count {
                    let n = pread(descriptor.fd, bytes.baseAddress!.advanced(by: done),
                                  count - done, off_t(offset + done))
                    if n < 0 && errno == EINTR { continue }
                    guard n > 0 else {
                        throw ExtractionError.invalid("An archive or volume could not be read in full.")
                    }
                    done += n
                }
            }
            return result
        }
    }

    static func joined(_ streams: [Self]) throws -> Self {
        if streams.count == 1 { return streams[0] }
        var ends = [Int]()
        var total = 0
        for stream in streams {
            guard stream.length >= 0, stream.length <= Int.max - total else { throw ExtractionError.limit }
            total += stream.length
            ends.append(total)
        }
        return Self(length: total) { offset, count in
            var low = 0, high = ends.count
            while low < high {
                let mid = (low + high) / 2
                if ends[mid] <= offset { low = mid + 1 } else { high = mid }
            }
            var data = Data()
            data.reserveCapacity(count)
            while data.count < count {
                let current = offset + data.count
                let local = current - (low == 0 ? 0 : ends[low - 1])
                let size = min(count - data.count, ends[low] - current)
                data.append(try streams[low].read(local, size))
                low += 1
            }
            return data
        }
    }
}

/// Libarchive retains the client pointer until archive_read_free. The reader
/// keeps this instance alive for the same lifetime as its archive handle.
final class ArchiveInput {
    let stream: ByteStream
    private var position = 0
    private var buffer = NSData()
    private(set) var failure: Error?

    init(_ stream: ByteStream) { self.stream = stream }

    func openArchive(_ handle: OpaquePointer) -> Int32 {
        let result = archive_read_set_seek_callback(handle) { _, context, offset, whence in
            let input = Unmanaged<ArchiveInput>.fromOpaque(context!).takeUnretainedValue()
            let base: Int
            switch whence {
            case SEEK_SET: base = 0
            case SEEK_CUR: base = input.position
            case SEEK_END: base = input.stream.length
            default: return -30
            }
            let (target, overflow) = base.addingReportingOverflow(Int(offset))
            guard !overflow, target >= 0, target <= input.stream.length else { return -30 }
            input.position = target
            return Int64(target)
        }
        guard result == ARCHIVE_OK else { return result }
        return archive_read_open(handle, Unmanaged.passUnretained(self).toOpaque(), nil, { _, context, out in
            let input = Unmanaged<ArchiveInput>.fromOpaque(context!).takeUnretainedValue()
            do {
                let size = min(128 * 1024, input.stream.length - input.position)
                guard size > 0 else { return 0 }
                input.buffer = try autoreleasepool { try input.stream.read(input.position, size) as NSData }
                out?.pointee = input.buffer.bytes
                input.position += size
                return size
            } catch {
                input.failure = error
                return -1
            }
        }, nil)
    }
}
