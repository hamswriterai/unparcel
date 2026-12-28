import Foundation
import Darwin

struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ text: String) { description = text }
}

@main struct Runner {
    static func main() {
        setlocale(LC_CTYPE, "UTF-8")
        do { try run() }
        catch {
            fputs("FAILED: \(error) — \(error.localizedDescription)\n", stderr)
            exit(1)
        }
    }

    static func run() throws {
        let files = FileManager.default
        let fixtures = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let output = fixtures.appendingPathComponent(UUID().uuidString)
        try files.createDirectory(at: output, withIntermediateDirectories: true)
        let data = try Data(contentsOf: fixtures.appendingPathComponent("hello.txt"))
        let extractor = Extractor()
        func source(_ name: String) -> URL { fixtures.appendingPathComponent(name) }
        func contents() throws -> Set<String> { Set(try files.contentsOfDirectory(atPath: output.path)) }
        func check(_ test: Bool, _ message: String) throws {
            guard test else { throw Failure(message) }
        }

        let good = ["sample.zip", "legacy.rar", "modern.rar", "sample.7z", "sample.tar", "sample.tar.gz",
                     "sample.tbz2", "sample.tar.xz", "sample.cpio", "sample.xar", "hello.txt.gz",
                     "hello.txt.bz2", "hello.txt.xz", "hello.txt.lzma", "hello.txt.Z", "locked.zip", "aes.zip", "Photo.app.zip", "Photos.zip"]
        for name in good {
            print("Testing \(name)")
            let result = try extractor.extract(source(name), into: output, password: ["locked.zip", "aes.zip"].contains(name) ? "sugar" : nil)
            let actual = result.appendingPathComponent("hello.txt")
            try check(try Data(contentsOf: actual) == data, "Changed payload in \(name)")
            try check(access(actual.path, X_OK) != 0, "Executable output")
            if name == "sample.zip" {
                try check(try Data(contentsOf: result.appendingPathComponent("docs/海岸/🦦.txt")) == data, "Unicode")
                try check(files.fileExists(atPath: result.appendingPathComponent("empty").path), "Empty directory")
                for url in [result, actual, result.appendingPathComponent("docs")] {
                    try check(getxattr(url.path, "com.apple.quarantine", nil, 0, 0, 0) > 0, "Lost quarantine")
                }
            }
            if name == "sample.7z" { try check(result.lastPathComponent == "sample 2", "Name collision") }
            if name == "Photo.app.zip" { try check(result.lastPathComponent == "Photo.app Files", "App extension") }
        }
        try check(try contents().count == good.count, "Overwrote an output directory")
        for (part, folder) in [("Family.part1.rar", "Family"), ("Camera.part02.rar", "Camera"),
                               ("Classic.r01", "Classic"), ("Travel.7z.003", "Travel")] {
            print("Testing multipart \(part)")
            let result = try extractor.extract(source(part), into: output)
            try check(result.lastPathComponent == folder, "Wrong folder for \(part)")
            let actual = result.appendingPathComponent("hello.txt")
            try check(try Data(contentsOf: actual) == data, "Changed multipart data")
            if folder == "Camera" {
                try check(getxattr(actual.path, "com.apple.quarantine", nil, 0, 0, 0) > 0, "Lost part quarantine")
            }
        }

        for name in ["protected.7z", "stored.7z", "hidden.7z", "Secret.7z.002", "Solid.7z.001"] {
            print("Testing password-protected \(name)")
            let result = try extractor.extract(source(name), into: output, password: "sugar")
            try check(try Data(contentsOf: result.appendingPathComponent("hello.txt")) == data, "Wrong 7z data")
            if name.hasPrefix("Solid") {
                try check(try Data(contentsOf: result.appendingPathComponent("photos.bin")).count == 320_000, "Short second file")
            }
        }
        let albums = try extractor.extract(source("Albums.part3.rar"), into: output)
        for i in 0..<3 {
            try check(try Data(contentsOf: albums.appendingPathComponent("file\(i).txt")) == data, "Missing RAR entry")
        }
        func reject(_ name: String, _ expected: ExtractionError? = nil, limits: Limits = Limits(),
                    password: String? = nil, cancel: Bool = false) throws {
            let before = try contents()
            var started = false
            do {
                _ = try Extractor(limits: limits).extract(source(name), into: output, password: password,
                    cancelled: { started && cancel }, progress: { _ in started = true })
                throw Failure("Expected rejection of \(name)")
            } catch let error as ExtractionError {
                if let expected {
                    try check(error.localizedDescription == expected.localizedDescription, "Unexpected error for \(name): \(error)")
                }
            }
            try check(try contents() == before, "Partial output after \(name)")
            try check(!files.fileExists(atPath: fixtures.appendingPathComponent("outside").path), "Escaped destination")
        }
        for bad in ["combining.zip", "escape.zip", "backslash.zip", "absolute.zip", "drive.zip", "link.tar", "hard.tar", "pipe.tar"] {
            try reject(bad, .unsafeEntry)
        }
        for bad in ["truncated.zip", "invalid.zip", "invalid.gz", "corrupt.7z", "bad-crc.zip"] { try reject(bad) }
        try reject("NoFirst.part2.rar", .missing("NoFirst.part1.rar"))
        try reject("Gap.part01.rar", .missing("Gap.part02.rar"))
        try reject("Short.part1.rar", .missing("Short.part3.rar"))
        try reject("Last.7z.001", .missing("Last.7z.003"))
        try reject("Link.part1.rar")
        try reject("Swapped.part1.rar")
        for name in ["protected.7z", "stored.7z", "hidden.7z", "Secret.7z.001", "Solid.7z.003"] {
            try reject(name, .password)
            try reject(name, .password, password: "salt")
        }
        try reject("duplicate.zip", .duplicate)
        try reject("deep.zip", .limit, limits: Limits(depth: 2))
        try reject("many.zip", .limit, limits: Limits(bytes: 1_000_000))
        try reject("hello.txt.gz", .limit, limits: Limits(bytes: 5))
        try reject("sample.zip", .limit, limits: Limits(entries: 1))
        try reject("sample.zip", .diskFull, limits: Limits(reserve: Int64.max))
        try reject("many.zip", .cancelled, cancel: true)
        try reject("aes.zip", .password)
        try reject("locked.zip", .password)
        try reject("locked.zip", .password, password: "salt")
        print("All extraction, safety and cleanup checks passed.")
    }
}
