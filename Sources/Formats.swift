import Foundation

enum Formats {
    // The first suffix in each row is the preferred extension for Finder.
    static let types: [(id: String, extensions: [String])] = [
        ("public.zip-archive", ["zip"]),
        ("com.rarlab.rar-archive", ["rar"]),
        ("org.7-zip.7-zip-archive", ["7z"]),
        ("public.tar-archive", ["tar"]),
        ("org.gnu.gnu-zip-tar-archive", ["tgz"]),
        ("org.gnu.gnu-zip-archive", ["gz"]),
        ("public.tar-bzip2-archive", ["tbz2", "tbz"]),
        ("public.bzip2-archive", ["bz2"]),
        ("org.tukaani.tar-xz-archive", ["txz"]),
        ("org.tukaani.xz-archive", ["xz"]),
        ("org.tukaani.lzma-archive", ["lzma"]),
        ("public.z-archive", ["z"]),
        ("public.cpio-archive", ["cpio"]),
        ("com.microsoft.cab", ["cab"]),
        ("com.microsoft.cab-archive", ["cab"]),
        ("cx.c3.lha-archive", ["lha", "lzh"]),
        ("com.apple.xar-archive", ["xar"])
    ]

    static let streams = ["gz", "bz2", "xz", "z", "lzma"]
    static let extensions = Set(types.flatMap(\.extensions))

    static func folderName(_ source: URL) -> String {
        var base = source.deletingPathExtension()
        if streams.contains(source.pathExtension.lowercased()),
           base.pathExtension.lowercased() == "tar" {
            base.deletePathExtension()
        }
        var name = base.lastPathComponent
        // Leave room for collision numbering and avoid publishing an app bundle.
        while name.utf8.count > 220 { name.removeLast() }
        if name.isEmpty || name.hasPrefix(".") { name = "Extracted" }
        if ["app", "bundle", "pkg", "plugin", "workflow", "action", "prefpane", "kext"]
            .contains((name as NSString).pathExtension.lowercased()) {
            name += " Files"
        }
        return name
    }
}
