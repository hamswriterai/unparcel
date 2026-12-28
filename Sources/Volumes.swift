import Darwin
import Foundation

/// Numbering is inferred from the selected filename. An archive cannot
/// supply a path to an unrelated file or point outside the selected folder.
struct VolumeName {
    enum Style: Hashable { case single, partRAR, classicRAR, split7z }
    struct Key: Hashable {
        let folder: String
        let stem: String
        let style: Style
    }
    let key: Key
    let number: Int
    let width: Int
    let archive: URL

    private static let pattern = try! NSRegularExpression(
        pattern: #"^(.+?)(?:\.part([0-9]{1,8})\.rar|\.7z\.([0-9]{3,8})|\.([r-z])([0-9]{2})|\.rar)\z"#,
        options: [.caseInsensitive, .dotMatchesLineSeparators])

    init(_ url: URL) {
        let folder = url.deletingLastPathComponent()
        let name = url.lastPathComponent as NSString
        let match = Self.pattern.firstMatch(in: name as String, range: NSRange(location: 0, length: name.length))
        func group(_ index: Int) -> String? {
            guard let range = match?.range(at: index), range.location != NSNotFound else { return nil }
            return name.substring(with: range)
        }
        let style: Style
        if let digits = group(2) {
            style = .partRAR
            number = Int(digits) ?? 0
            width = digits.count
        } else if let digits = group(3) {
            style = .split7z
            number = Int(digits) ?? 0
            width = digits.count
        } else if let letter = group(4), let digits = group(5), let code = letter.lowercased().utf8.first {
            style = .classicRAR
            number = 2 + (Int(code) - 114) * 100 + (Int(digits) ?? 0)
            width = 2
        } else {
            style = match == nil ? .single : .classicRAR
            number = 1
            width = 1
        }
        let stem = group(1) ?? url.lastPathComponent
        key = Key(folder: folder.path, stem: stem, style: style)
        archive = match == nil ? url : folder.appendingPathComponent(stem + (style == .split7z ? ".7z" : ".rar"))
    }

    func filename(_ n: Int) -> String {
        let digits = String(format: "%0*d", width, n)
        switch key.style {
        case .partRAR: return "\(key.stem).part\(digits).rar"
        case .split7z: return "\(key.stem).7z.\(digits)"
        case .classicRAR where n > 1:
            return key.stem + String(format: ".%c%02d", 114 + (n - 2) / 100, (n - 2) % 100)
        default: return archive.lastPathComponent
        }
    }

    static func accepts(_ file: URL) -> Bool {
        Formats.extensions.contains(file.pathExtension.lowercased()) || Self(file).key.style != .single
    }
}

struct Volumes {
    let stream: ByteStream
    let archive: URL
    let quarantine: Data?
    let multipart: Bool
    let expectedEntries: Int?

    private static func openPart(_ url: URL, sibling: Bool = false) throws -> (ByteStream, Data?) {
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else {
            if sibling && (errno == EACCES || errno == EPERM) { throw ExtractionError.sourcePermission }
            throw ExtractionError.invalid("Couldn’t read “\(url.lastPathComponent)”. Check its permissions and make sure it isn’t a link.")
        }
        let descriptor = try Descriptor(fd)
        return try (.file(descriptor), descriptor.quarantine())
    }

    init(_ source: URL, cancelled: () -> Bool) throws {
        guard source.isFileURL, VolumeName.accepts(source) else {
            throw ExtractionError.invalid("Choose a supported archive file.")
        }
        let selected = VolumeName(source)
        let style = selected.key.style
        archive = selected.archive
        if style == .single || (style == .classicRAR && selected.number == 1) {
            let (file, attribute) = try Self.openPart(source)
            if try style == .single || !RARVolumes.isMultipart(file) {
                stream = file
                quarantine = attribute
                multipart = false
                expectedEntries = nil
                return
            }
        }

        let folder = source.deletingLastPathComponent()
        let urls: [URL]
        do {
            urls = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [])
        } catch { throw ExtractionError.sourcePermission }
        var parts: [Int: URL] = [:]
        for url in urls {
            if cancelled() { throw ExtractionError.cancelled }
            let member = VolumeName(url)
            guard member.key == selected.key else { continue }
            guard member.number > 0, parts.updateValue(url, forKey: member.number) == nil else {
                throw ExtractionError.invalid("The part numbers are ambiguous. Keep one set, starting with part 1, in this folder.")
            }
            guard parts.count <= 1024 else { throw ExtractionError.limit }
        }
        let first = parts[1].map(VolumeName.init) ?? selected
        var files: [ByteStream] = []
        var attribute: Data?
        var more = true
        var version: Int?
        var continued = false, omitMainHeader = false
        var entries = 0
        for n in 1...max(1, parts.count) {
            if cancelled() { throw ExtractionError.cancelled }
            guard let part = parts[n] else { throw ExtractionError.missing(first.filename(n)) }
            let (file, mark) = try Self.openPart(part, sibling: part.path != source.path)
            attribute = attribute ?? mark
            if style != .split7z {
                guard more else { throw ExtractionError.invalid("Unexpected extra volume “\(part.lastPathComponent)”.") }
                let info = try RARVolumes.inspect(file, index: n, continued: continued, cancelled: cancelled)
                if let version, version != info.version { throw RARVolumes.invalid }
                version = info.version
                more = info.more
                entries += info.entries
                continued = info.split
                // For RAR4 the decoder only walks past an end record when
                // continuing a split file. At a file boundary present just
                // the file records, omitting the adjacent volume wrappers.
                let start = omitMainHeader ? info.startOfFiles : 0
                omitMainHeader = version == 4 && more && !continued
                let end = omitMainHeader ? info.endOfFiles : file.length
                files.append(ByteStream(length: end - start) { try file.read(start + $0, $1) })
            } else {
                files.append(file)
            }
        }
        if style == .split7z {
            let combined = try ByteStream.joined(files)
            let start = try combined.read(0, min(32, combined.length))
            guard start.starts(with: [0x37, 0x7a, 0xbc, 0xaf, 0x27, 0x1c]) else {
                throw ExtractionError.invalid("The first part isn’t a 7z archive.")
            }
            if start.count == 32 {
                let offset = start.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 12, as: UInt64.self) }
                let size = start.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 20, as: UInt64.self) }
                let available = UInt64(combined.length - 32)
                more = offset > available || size > available - offset
            }
        }
        guard !more else { throw ExtractionError.missing(first.filename(files.count + 1)) }
        // libarchive's RAR5 signature scanner needs lookahead at volume boundaries.
        // Permit it to find even a final, very short volume after checking its end record.
        if version == 5, files.count > 1, files.last!.length < 1024 {
            files.append(.memory(Data(count: 1024)))
        }
        stream = try .joined(files)
        quarantine = attribute
        multipart = true
        expectedEntries = version == nil ? nil : entries
    }
}
