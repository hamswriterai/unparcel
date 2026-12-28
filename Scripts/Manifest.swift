import Foundation

@main struct Manifest {
    static func main() throws {
        let documents = Formats.types.map { spec -> [String: Any] in
            [
                "CFBundleTypeName": spec.extensions.first!.uppercased() + " Archive",
                "LSItemContentTypes": [spec.id],
                "CFBundleTypeRole": "Viewer",
                "LSHandlerRank": "Alternate"
            ]
        }
        // Older systems may not already have declarations for third-party types.
        let imports = Formats.types.filter { !$0.id.hasPrefix("public.") }.map { spec -> [String: Any] in
            [
                "UTTypeIdentifier": spec.id,
                "UTTypeConformsTo": ["public.archive", "public.data"],
                "UTTypeDescription": spec.extensions.first!.uppercased() + " Archive",
                "UTTypeTagSpecification": ["public.filename-extension": spec.extensions]
            ]
        }
        let info: [String: Any] = [
            "CFBundleDevelopmentRegion": "en",
            "CFBundleExecutable": "Unparcel",
            "CFBundleIconFile": "AppIcon",
            "CFBundleIdentifier": "app.unparcel.Unparcel",
            "CFBundleInfoDictionaryVersion": "6.0",
            "CFBundleName": "Unparcel",
            "CFBundleDisplayName": "Unparcel",
            "CFBundlePackageType": "APPL",
            "CFBundleShortVersionString": "1.1.0",
            "CFBundleVersion": "2",
            "LSMinimumSystemVersion": "13.0",
            "LSApplicationCategoryType": "public.app-category.utilities",
            "LSFileQuarantineEnabled": true,
            "NSHighResolutionCapable": true,
            "NSHumanReadableCopyright": "© 2026 Unparcel contributors. MIT License.",
            "CFBundleDocumentTypes": documents,
            "UTImportedTypeDeclarations": imports
        ]
        let plist = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try plist.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
    }
}
