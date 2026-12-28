import SwiftUI
import UniformTypeIdentifiers

@MainActor
private final class Associations: ObservableObject {
    @Published var handlers: [String: URL] = [:]
    @Published var active: String?
    @Published var issue: String?

    var types: [UTType] {
        var seen = Set<String>()
        return Formats.types.compactMap { specification in
            guard let type = UTType(filenameExtension: specification.extensions[0]) ?? UTType(specification.id),
                  !type.isDynamic, Formats.types.contains(where: { $0.id == type.identifier }),
                  seen.insert(type.identifier).inserted else { return nil }
            return type
        }
    }

    func refresh() {
        handlers.removeAll()
        for type in types {
            handlers[type.identifier] = NSWorkspace.shared.urlForApplication(toOpen: type)
        }
    }

    func setDefault(_ type: UTType) {
        active = type.identifier
        issue = nil
        NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpen: type) { error in
            DispatchQueue.main.async {
                self.active = nil
                self.refresh()
                if error != nil {
                    self.issue = "macOS didn’t change the default. You can also use Get Info in Finder."
                }
            }
        }
    }
}

struct FileTypesView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var associations = Associations()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("File Types").font(.title2.bold())
            Text("Choose which archives open in Unparcel when you double-click them in Finder.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(associations.types, id: \.identifier) { type in
                        let handler = associations.handlers[type.identifier]
                        let ours = handler?.standardizedFileURL == Bundle.main.bundleURL.standardizedFileURL
                        HStack(spacing: 10) {
                            Text(type.preferredFilenameExtension?.uppercased() ?? "")
                                .fontWeight(.semibold).frame(width: 52, alignment: .leading)
                            Text(handler?.deletingPathExtension().lastPathComponent ?? "No default")
                                .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            if ours {
                                Label("Default", systemImage: "checkmark.circle.fill")
                                    .foregroundStyle(.green)
                            } else {
                                Button("Set Default") { associations.setDefault(type) }
                                    .disabled(associations.active != nil)
                                    .accessibilityLabel("Set Unparcel as the default for \(type.preferredFilenameExtension ?? "")")
                            }
                        }.frame(height: 38)
                        Divider()
                    }
                }.padding(.horizontal, 12)
            }
            .frame(height: 230)
            .background(.background, in: RoundedRectangle(cornerRadius: 10))
            Text(associations.issue ?? "To switch back, select an archive in Finder, choose File → Get Info, then use Open with → Change All.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(22).frame(width: 420)
        .onAppear { associations.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in associations.refresh() }
    }
}
