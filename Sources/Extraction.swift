import Foundation
import Darwin

enum ExtractionError: LocalizedError {
    case invalid(String), missing(String), sourcePermission, password, unsupportedEncryption, unsafeEntry
    case limit, diskFull, permission, duplicate, quarantine, cancelled

    var errorDescription: String? {
        switch self {
        case .invalid(let reason): return reason
        case .missing(let name): return "Missing “\(name)”. Put all parts in the same folder, then try again."
        case .sourcePermission: return "Choose the folder containing all the archive parts."
        case .password: return "This archive needs a password."
        case .unsupportedEncryption: return "Unparcel doesn’t support this encryption method."
        case .unsafeEntry: return "The archive contains an unsafe path, a link, or a special file."
        case .limit: return "This archive exceeds an extraction safety limit."
        case .diskFull: return "There isn’t enough free space in the destination."
        case .permission: return "Choose a folder where Unparcel can save the files."
        case .duplicate: return "Two entries need the same path. No files were overwritten."
        case .quarantine: return "The destination couldn’t preserve macOS quarantine information."
        case .cancelled: return "Extraction cancelled."
        }
    }

    static func fileError(_ code: Int32 = errno) -> Self {
        switch code {
        case EEXIST, ENOTDIR: return .duplicate
        case ENOSPC, EDQUOT: return .diskFull
        case EACCES, EPERM, EROFS: return .permission
        default: return .invalid(String(cString: strerror(code)))
        }
    }
}

struct ExtractionProgress {
    let fraction: Double
    let count: Int
    let bytes: Int64
    let filename: String
}

struct Limits {
    var entries = 100_000
    var bytes: Int64 = 64 * 1024 * 1024 * 1024
    var depth = 64
    var reserve: Int64 = 128 * 1024 * 1024
}

final class Descriptor {
    let fd: Int32

    init(_ fd: Int32) throws {
        guard fd >= 0 else { throw ExtractionError.fileError() }
        self.fd = fd
    }

    deinit { Darwin.close(fd) }

    func child(_ name: String) throws -> Descriptor {
        try Descriptor(openat(fd, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC))
    }

    private static let attribute = "com.apple.quarantine"

    func quarantine() throws -> Data? {
        let size = fgetxattr(fd, Self.attribute, nil, 0, 0, 0)
        if size < 0 && (errno == ENOATTR || errno == ENOTSUP) { return nil }
        guard (1...65536).contains(size) else { throw ExtractionError.quarantine }
        var data = Data(count: size)
        let count = data.withUnsafeMutableBytes { fgetxattr(fd, Self.attribute, $0.baseAddress, size, 0, 0) }
        guard count == size else { throw ExtractionError.quarantine }
        return data
    }

    func inherit(_ quarantine: Data?) throws {
        guard let quarantine else { return }
        let status = quarantine.withUnsafeBytes {
            fsetxattr(fd, Self.attribute, $0.baseAddress, $0.count, 0, 0)
        }
        if status != 0 {
            // The App Sandbox may have already marked the new file itself.
            guard try self.quarantine() != nil else { throw ExtractionError.quarantine }
        }
    }

    func checkSpace(_ reserve: Int64) throws {
        var stats = statfs()
        guard fstatfs(fd, &stats) == 0 else { throw ExtractionError.fileError() }
        guard Double(stats.f_bavail) * Double(stats.f_bsize) > Double(reserve) else {
            throw ExtractionError.diskFull
        }
    }
}

/// A reader owns a logical archive and never delegates paths or output permissions to libarchive.
private final class Reader {
    let handle: OpaquePointer
    let input: ArchiveInput
    let length: Int64
    let isZIP: Bool
    let is7z: Bool
    let passwordEntered: Bool
    let checks: SevenZipChecks?

    init(_ volumes: Volumes, password: String?) throws {
        let url = volumes.archive
        let suffix = url.pathExtension.lowercased()
        is7z = suffix == "7z"
        passwordEntered = password != nil
        if is7z, let password {
            let (stream, verification) = try SevenZip.open(volumes.stream, password: password)
            input = ArchiveInput(stream)
            checks = verification
        } else {
            input = ArchiveInput(volumes.stream)
            checks = nil
        }
        length = Int64(input.stream.length)
        guard let reader = archive_read_new() else { throw ExtractionError.invalid("Couldn’t initialize the archive reader.") }
        handle = reader
        isZIP = suffix == "zip"
        // Register only the requested decoders. The catch-all filter list can
        // start external programs on macOS for codecs absent from the OS.
        let format: Int32
        switch suffix {
        case "zip": format = archive_read_support_format_zip_seekable(reader)
        case "7z": format = archive_read_support_format_7zip(reader)
        case "rar":
            try check(archive_read_support_format_rar(reader))
            format = archive_read_support_format_rar5(reader)
        case "cab": format = archive_read_support_format_cab(reader)
        case "cpio": format = archive_read_support_format_cpio(reader)
        case "lha", "lzh": format = archive_read_support_format_lha(reader)
        case "xar": format = archive_read_support_format_xar(reader)
        case "tar": format = archive_read_support_format_tar(reader)
        default:
            let filter: Int32
            switch suffix {
            case "gz", "tgz": filter = archive_read_support_filter_gzip(reader)
            case "bz2", "tbz", "tbz2": filter = archive_read_support_filter_bzip2(reader)
            case "xz", "txz": filter = archive_read_support_filter_xz(reader)
            case "lzma": filter = archive_read_support_filter_lzma(reader)
            default: filter = archive_read_support_filter_compress(reader)
            }
            try check(filter)
            let compound = url.deletingPathExtension().pathExtension.lowercased() == "tar"
            if Formats.streams.contains(suffix) && !compound {
                format = archive_read_support_format_raw(reader)
            } else {
                format = archive_read_support_format_tar(reader)
            }
        }
        try check(format)
        if let password, isZIP { try check(archive_read_add_passphrase(reader, password)) }
        try check(input.openArchive(reader))
    }

    deinit { archive_read_free(handle) }

    func check(_ status: Int32) throws {
        guard status != ARCHIVE_OK else { return }
        if let failure = input.failure { throw failure }
        let message = archive_error_string(handle).map { String(cString: $0) } ?? "Unreadable archive."
        let lower = message.lowercased()
        if is7z && (lower.contains("encrypt") || lower.contains("password") || passwordEntered) {
            throw ExtractionError.password
        }
        if lower.contains("passphrase") || lower.contains("password") {
            throw isZIP ? ExtractionError.password : ExtractionError.unsupportedEncryption
        }
        if lower.contains("encrypt") { throw ExtractionError.unsupportedEncryption }
        throw ExtractionError.invalid(String(message.prefix(240)))
    }
}

struct Extractor {
    var limits = Limits()

    private func components(_ name: String) throws -> [String] {
        // POSIX separates paths by byte. A combining mark can make a slash
        // part of a larger Swift Character, so never split on Characters here.
        guard name.utf8.count <= 1024 else { throw ExtractionError.unsafeEntry }
        let bytes = name.utf8.map { $0 == 0x5C ? UInt8(0x2F) : $0 }
        guard bytes.first != 0x2F, !bytes.contains(0x3A), !bytes.contains(0) else {
            throw ExtractionError.unsafeEntry
        }
        let parts = bytes.split(separator: 0x2F).map { String(decoding: $0, as: UTF8.self) }.filter { $0 != "." }
        guard parts.count <= limits.depth else { throw ExtractionError.limit }
        guard parts.allSatisfy({ $0 != ".." && $0.utf8.count <= 255 }) else {
            throw ExtractionError.unsafeEntry
        }
        return parts
    }

    func extract(_ source: URL, into destination: URL, password: String? = nil,
                 cancelled: () -> Bool = { false },
                 progress: (ExtractionProgress) -> Void = { _ in }) throws -> URL {
        guard destination.isFileURL else { throw ExtractionError.permission }
        let volumes = try Volumes(source, cancelled: cancelled)
        let reader = try Reader(volumes, password: password)
        let quarantine = volumes.quarantine
        let parent = try Descriptor(open(destination.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC))
        try parent.checkSpace(limits.reserve)
        let scratch = ".unparcel-" + UUID().uuidString
        guard mkdirat(parent.fd, scratch, 0o700) == 0 else { throw ExtractionError.fileError() }
        var published = false
        defer {
            if !published {
                try? FileManager.default.removeItem(at: destination.appendingPathComponent(scratch))
            }
        }
        let root = try parent.child(scratch)
        try root.inherit(quarantine)
        let archive = reader.handle
        let bufferSize = 128 * 1024
        let buffer = UnsafeMutableRawPointer.allocate(byteCount: bufferSize, alignment: 16)
        defer { buffer.deallocate() }
        let base = Formats.folderName(volumes.archive)
        var onlyMatchingFolder = true, hasMatchingFolder = false
        var entries = 0, directories = 0
        var total: Int64 = 0, nextSpaceCheck: Int64 = 0
        var lastUpdate = 0.0, fraction = 0.0

        while true {
            if cancelled() { throw ExtractionError.cancelled }
            var item: OpaquePointer?
            let status = archive_read_next_header(archive, &item)
            if status == ARCHIVE_EOF { break }
            try reader.check(status)
            entries += 1
            guard entries <= limits.entries else { throw ExtractionError.limit }
            guard let item, archive_entry_hardlink(item) == nil, archive_entry_symlink(item) == nil else {
                throw ExtractionError.unsafeEntry
            }
            let kind = archive_entry_filetype(item)
            guard kind == S_IFREG || kind == S_IFDIR else { throw ExtractionError.unsafeEntry }
            let name: String
            if archive_format(archive) == ARCHIVE_FORMAT_RAW {
                guard archive_filter_code(archive, 0) != 0 else {
                    throw ExtractionError.invalid("The file isn’t a compressed stream.")
                }
                name = source.deletingPathExtension().lastPathComponent
            } else {
                guard let path = archive_entry_pathname_utf8(item) ?? archive_entry_pathname(item),
                      let utf8 = String(validatingUTF8: path) else {
                    throw ExtractionError.invalid("A filename couldn’t be decoded as UTF-8.")
                }
                name = utf8
            }

            var path = try components(name)
            // Avoid a redundant Photos/Photos folder for a ZIP made in Finder.
            if let first = path.first {
                if first.utf8.elementsEqual(base.utf8), path.count > 1 || kind == S_IFDIR {
                    hasMatchingFolder = true
                } else {
                    onlyMatchingFolder = false
                }
            }
            let filename = kind == S_IFREG ? path.popLast() : nil
            var folder = root
            for component in path {
                let created = mkdirat(folder.fd, component, 0o700) == 0
                if !created && errno != EEXIST { throw ExtractionError.fileError() }
                folder = try folder.child(component)
                if created {
                    directories += 1
                    guard directories <= limits.entries else { throw ExtractionError.limit }
                    try folder.inherit(quarantine)
                }
            }
            if kind == S_IFDIR { continue }
            guard let filename else { throw ExtractionError.unsafeEntry }
            guard archive_entry_size(item) <= limits.bytes - total else { throw ExtractionError.limit }
            let file = try Descriptor(openat(folder.fd, filename,
                O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600))
            try file.inherit(quarantine)
            let start = total
            while true {
                if cancelled() { throw ExtractionError.cancelled }
                let size = archive_read_data(archive, buffer, bufferSize)
                if size == 0 { break }
                if size < 0 { try reader.check(Int32(size)) }
                guard size <= limits.bytes - total else { throw ExtractionError.limit }
                if total >= nextSpaceCheck {
                    try root.checkSpace(limits.reserve)
                    nextSpaceCheck = total + 8 * 1024 * 1024
                }
                try reader.checks?.update(buffer, count: size)
                var written = 0
                while written < size {
                    let result = write(file.fd, buffer.advanced(by: written), size - written)
                    if result < 0 && errno == EINTR { continue }
                    guard result > 0 else { throw ExtractionError.fileError() }
                    written += result
                }
                total += Int64(size)
                let now = ProcessInfo.processInfo.systemUptime
                if now - lastUpdate >= 0.08 {
                    lastUpdate = now
                    fraction = min(0.99, max(fraction, Double(archive_filter_bytes(archive, -1)) / Double(reader.length)))
                    progress(ExtractionProgress(fraction: fraction, count: entries, bytes: total, filename: filename))
                }
            }
            if volumes.multipart && archive_entry_size(item) != total - start {
                throw ExtractionError.invalid("An extracted file is incomplete. Check that all the parts are present.")
            }
            if archive_entry_mtime_is_set(item) != 0 {
                let stamp = timeval(tv_sec: archive_entry_mtime(item), tv_usec: 0)
                _ = futimes(file.fd, [stamp, stamp])
            }
        }
        try reader.check(archive_read_close(archive))
        try reader.checks?.finish()
        if let expected = volumes.expectedEntries, entries != expected {
            throw ExtractionError.invalid("The RAR reader did not extract every file in the set.")
        }
        if cancelled() { throw ExtractionError.cancelled }
        let unwrap = onlyMatchingFolder && hasMatchingFolder
        let fromDirectory = unwrap ? root : parent
        let fromName = unwrap ? base : scratch
        // Exclusive rename is atomic even if a name appears after extraction starts.
        for serial in 1...10000 {
            let name = serial == 1 ? base : "\(base) \(serial)"
            if renameatx_np(fromDirectory.fd, fromName, parent.fd, name, UInt32(RENAME_EXCL)) == 0 {
                published = true
                if unwrap { _ = unlinkat(parent.fd, scratch, AT_REMOVEDIR) }
                return destination.appendingPathComponent(name, isDirectory: true)
            }
            guard errno == EEXIST else { throw ExtractionError.fileError() }
        }
        throw ExtractionError.duplicate
    }
}
