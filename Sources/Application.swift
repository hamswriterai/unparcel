import SwiftUI
import AppKit

final class DropSurface: NSView {
    let model: AppModel
    init(model: AppModel, content: NSView) {
        self.model = model
        super.init(frame: content.frame)
        content.autoresizingMask = [.width, .height]
        addSubview(content)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) { nil }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard !model.showingTypes, sender.draggingSourceOperationMask.contains(.copy) else { return [] }
        model.targeted = true
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { model.targeted = false }
    override func draggingEnded(_ sender: NSDraggingInfo) { model.targeted = false }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        model.targeted = false
        guard let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty else { return false }
        model.enqueue(urls)
        return true
    }
}

@main
@MainActor
final class Application: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuItemValidation {
    private let model = AppModel()
    private var window: NSWindow?
    private var launched = false
    private var initialFiles: [URL] = []

    static func main() {
        setlocale(LC_CTYPE, "UTF-8")
        let app = NSApplication.shared
        let delegate = Application()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        installMenu()
        let content = NSHostingView(rootView: ContentView(model: model))
        content.setFrameSize(content.fittingSize)
        let window = NSWindow(contentRect: content.frame,
            styleMask: [.titled, .closable, .miniaturizable, .fullSizeContentView],
            backing: .buffered, defer: false)
        window.title = "Unparcel"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.contentView = DropSurface(model: model, content: content)
        window.center()
        self.window = window
        launched = true
        display()
        if !initialFiles.isEmpty {
            model.quitAfterReveal = true
            model.enqueue(initialFiles)
            initialFiles.removeAll()
        }
    }

    private func display() {
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        if launched {
            display()
            model.enqueue(urls)
        } else {
            initialFiles.append(contentsOf: urls)
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if model.isWorking { NSSound.beep() }
        return !model.isWorking
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if model.isWorking { NSSound.beep() }
        return model.isWorking ? .terminateCancel : .terminateNow
    }

    @objc private func chooseFiles() { model.browse() }
    @objc private func showTypes() { model.showingTypes = true }
    @objc private func forget() { model.folders.forgetAccess() }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        !model.showingTypes && (!model.isWorking || menuItem.action == #selector(chooseFiles))
    }

    private func installMenu() {
        let bar = NSMenu()
        func submenu(_ title: String) -> NSMenu {
            let item = NSMenuItem()
            bar.addItem(item)
            let menu = NSMenu(title: title)
            item.submenu = menu
            return menu
        }
        let app = submenu("Unparcel")
        app.addItem(withTitle: "About Unparcel", action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: "File Types…", action: #selector(showTypes), keyEquivalent: ",").target = self
        app.addItem(withTitle: "Forget Folder Access", action: #selector(forget), keyEquivalent: "").target = self
        app.addItem(.separator())
        app.addItem(withTitle: "Hide Unparcel", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        app.addItem(withTitle: "Quit Unparcel", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let file = submenu("File")
        file.addItem(withTitle: "Choose Archives…", action: #selector(chooseFiles), keyEquivalent: "o").target = self
        file.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        let edit = submenu("Edit")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        NSApp.mainMenu = bar
    }
}
