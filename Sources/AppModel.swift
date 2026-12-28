import AppKit
import SwiftUI

@MainActor
private final class ArchivePicker: NSObject, NSOpenSavePanelDelegate {
    func panel(_ sender: Any, shouldEnable url: URL) -> Bool {
        url.hasDirectoryPath || VolumeName.accepts(url)
    }
}

@MainActor
final class AppModel: ObservableObject {
    struct ResultItem: Identifiable {
        let id = UUID()
        let name: String
        let output: URL?
        let message: String?
    }

    let folders: FolderAccess
    private let defaults: UserDefaults
    @Published var showInFinder: Bool {
        didSet { defaults.set(showInFinder, forKey: "showInFinder") }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        folders = FolderAccess(defaults: defaults)
        defaults.register(defaults: ["showInFinder": true])
        showInFinder = defaults.bool(forKey: "showInFinder")
    }

    @Published var targeted = false
    @Published var showingTypes = false
    @Published var current: URL?
    @Published var progress: ExtractionProgress?
    @Published var results: [ResultItem] = []
    @Published var pending: [URL] = []
    @Published var stopping = false
    var quitAfterReveal = false
    var isWorking: Bool { current != nil }
    var outputs: [URL] { results.compactMap(\.output) }
    private var worker: Task<URL, Error>?
    private var jobID = UUID()
    private let archivePicker = ArchivePicker()

    func browse() {
        guard !showingTypes else { return }
        let picker = NSOpenPanel()
        picker.allowsMultipleSelection = true
        picker.canChooseDirectories = false
        picker.delegate = archivePicker
        picker.message = "For split archives, keep the parts together and choose any one of them."
        picker.prompt = "Extract"
        if picker.runModal() == .OK { enqueue(picker.urls) }
    }

    func enqueue(_ urls: [URL]) {
        var seen = Set(pending.map { VolumeName($0).key })
        if let current { seen.insert(VolumeName(current).key) }
        let files = urls.filter { $0.isFileURL && seen.insert(VolumeName($0).key).inserted }
        guard !files.isEmpty else { return }
        showingTypes = false
        pending.append(contentsOf: files)
        if !isWorking {
            results = []
            next()
        }
    }

    func cancel() {
        pending = []
        stopping = true
        worker?.cancel()
    }

    private func next() {
        guard !pending.isEmpty else {
            current = nil
            stopping = false
            let reveal = showInFinder && !outputs.isEmpty && outputs.count == results.count
            if reveal {
                NSWorkspace.shared.activateFileViewerSelecting(outputs)
                if quitAfterReveal { NSApp.terminate(nil) }
            }
            quitAfterReveal = false
            return
        }
        let file = pending.removeFirst()
        current = file
        progress = nil
        Task { await extract(file) }
    }

    private func password(for file: URL, retry: Bool) -> String? {
        let prompt = NSAlert()
        prompt.messageText = retry ? "Try the password again" : "Password required"
        prompt.informativeText = retry
            ? "Check the password for “\(file.lastPathComponent)”. If it’s correct, the archive may be damaged."
            : "Enter the password for “\(file.lastPathComponent)”."
        prompt.addButton(withTitle: "Extract")
        prompt.addButton(withTitle: "Cancel")
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
        field.placeholderString = "Password"
        prompt.accessoryView = field
        prompt.window.initialFirstResponder = field
        defer { field.stringValue = "" }
        guard prompt.runModal() == .alertFirstButtonReturn, !field.stringValue.isEmpty else { return nil }
        return field.stringValue
    }

    private func extract(_ file: URL) async {
        let scoped = file.startAccessingSecurityScopedResource()
        defer {
            if scoped { file.stopAccessingSecurityScopedResource() }
            worker = nil
            jobID = UUID()
            next()
        }
        var output: URL?
        var message: String?
        let name = file.lastPathComponent
        defer { results.append(ResultItem(name: name, output: output, message: message)) }
        guard VolumeName.accepts(file) else {
            message = "This file type isn’t supported."
            return
        }
        guard !stopping, var folder = folders.destination(for: file) else {
            message = ExtractionError.cancelled.localizedDescription
            return
        }

        var key: String?
        var retriedFolder = false, requestedSource = false
        while !stopping {
            let ticket = UUID()
            jobID = ticket
            progress = nil
            let destination = folder, passphrase = key
            let task = Task.detached(priority: .userInitiated) { [weak self] in
                try Extractor().extract(file, into: destination, password: passphrase,
                    cancelled: { Task.isCancelled },
                    progress: { [weak self] value in
                        DispatchQueue.main.async { [weak self] in
                            if self?.jobID == ticket { self?.progress = value }
                        }
                    })
            }
            worker = task
            do {
                output = try await task.value
                return
            } catch ExtractionError.password {
                key = password(for: file, retry: key != nil)
                if key == nil { break }
            } catch ExtractionError.sourcePermission where !requestedSource {
                requestedSource = true
                guard folders.authorizeParts(of: file) else { break }
            } catch ExtractionError.permission where !retriedFolder {
                guard let chosen = folders.destination(for: file, forcePrompt: true) else { break }
                folder = chosen
                retriedFolder = true
            } catch {
                message = error.localizedDescription
                return
            }
        }
        message = ExtractionError.cancelled.localizedDescription
    }
}
