import AppKit

/// A fixed destination is optional. A file opened by Finder does not by itself
/// grant sandbox access to its siblings. Remember only folders the user allows.
@MainActor
final class FolderAccess: ObservableObject {
    @Published private(set) var fixed: URL?
    private let defaults: UserDefaults
    private let fixedKey = "destination"
    private let grantsKey = "approvedFolders"
    private var grants: [URL] = []
    private var bookmarks: [Data] = []
    private(set) var needsSelection = false

    init(defaults: UserDefaults) {
        self.defaults = defaults
        if let data = defaults.data(forKey: fixedKey) {
            fixed = resolve(data)
            needsSelection = fixed == nil
        }
        for data in defaults.array(forKey: grantsKey) as? [Data] ?? [] {
            if let folder = resolve(data) {
                grants.append(folder)
                bookmarks.append(data)
            }
        }
    }

    private func resolve(_ data: Data) -> URL? {
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI, .withoutMounting],
                                 relativeTo: nil, bookmarkDataIsStale: &stale),
              url.isFileURL, url.startAccessingSecurityScopedResource() else { return nil }
        return url
    }

    private func bookmark(_ folder: URL) -> Data? {
        try? folder.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    func besideArchive() {
        fixed?.stopAccessingSecurityScopedResource()
        fixed = nil
        needsSelection = false
        defaults.removeObject(forKey: fixedKey)
    }

    func forgetAccess() {
        besideArchive()
        grants.forEach { $0.stopAccessingSecurityScopedResource() }
        grants.removeAll()
        bookmarks.removeAll()
        defaults.removeObject(forKey: grantsKey)
    }

    private func panel(at folder: URL?) -> NSOpenPanel {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = folder
        panel.prompt = "Choose"
        return panel
    }

    @discardableResult func chooseFixed() -> URL? {
        let picker = panel(at: fixed)
        picker.message = "Where should Unparcel save extracted folders?"
        guard picker.runModal() == .OK, let url = picker.url else { return nil }
        besideArchive()
        _ = url.startAccessingSecurityScopedResource()
        fixed = url
        if let data = bookmark(url) { defaults.set(data, forKey: fixedKey) }
        return url
    }

    // A fixed output folder does not confer access to the other input volumes.
    func authorizeParts(of archive: URL) -> Bool {
        let parent = archive.deletingLastPathComponent()
        let picker = panel(at: parent)
        picker.canCreateDirectories = false
        picker.message = "Choose “\(parent.lastPathComponent)” so Unparcel can read the other parts of “\(archive.lastPathComponent)”."
        guard picker.runModal() == .OK, let url = picker.url else { return false }
        return url.standardizedFileURL.path == parent.standardizedFileURL.path
    }

    func destination(for archive: URL, forcePrompt: Bool = false) -> URL? {
        if needsSelection { return chooseFixed() }
        let folder = fixed ?? archive.deletingLastPathComponent()
        if !forcePrompt && FileManager.default.isWritableFile(atPath: folder.path) { return folder }
        if fixed != nil { return chooseFixed() }
        let picker = panel(at: folder)
        picker.message = "Choose “\(folder.lastPathComponent)” to extract beside the archive, or choose another folder for this extraction."
        let remember = NSButton(checkboxWithTitle: "Remember access to this folder", target: nil, action: nil)
        remember.state = .on
        remember.sizeToFit()
        picker.accessoryView = remember
        picker.isAccessoryViewDisclosed = true
        guard picker.runModal() == .OK, let url = picker.url else { return nil }
        if remember.state == .on, let data = bookmark(url) {
            _ = url.startAccessingSecurityScopedResource()
            grants.append(url)
            bookmarks.append(data)
            defaults.set(Array(bookmarks.suffix(12)), forKey: grantsKey)
        }
        return url
    }
}
