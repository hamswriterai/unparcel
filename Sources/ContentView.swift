import SwiftUI

struct ContentView: View {
    @ObservedObject var model: AppModel
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Text("Unparcel").font(.system(size: 14, weight: .semibold))
                HStack {
                    Spacer()
                    Button { model.showingTypes = true } label: {
                        Label("File Types…", systemImage: "slider.horizontal.3")
                            .font(.system(size: 12, weight: .medium))
                            .padding(.vertical, 6).padding(.horizontal, 8)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("Choose the archives Unparcel opens by default")
                    .disabled(model.isWorking)
                }.padding(.trailing, 14)
            }
            .frame(height: 46)
            ZStack {
                RoundedRectangle(cornerRadius: 19, style: .continuous)
                    .fill(LinearGradient(
                        colors: scheme == .dark
                            ? [Color(red: 0.15, green: 0.17, blue: 0.21), Color(red: 0.12, green: 0.13, blue: 0.16)]
                            : [Color(red: 0.94, green: 0.965, blue: 1), .white],
                        startPoint: .top, endPoint: .bottom))
                if model.targeted {
                    RoundedRectangle(cornerRadius: 19).fill(Color.accentColor.opacity(0.09))
                }
                RoundedRectangle(cornerRadius: 19, style: .continuous)
                    .strokeBorder(model.targeted ? Color.accentColor : Color.blue.opacity(0.32),
                        style: StrokeStyle(lineWidth: model.targeted ? 2.5 : 1.5, lineCap: .round,
                                           dash: model.targeted || model.isWorking ? [] : [6, 6]))
                if model.targeted {
                    welcome
                } else if let file = model.current {
                    working(file)
                } else if model.results.isEmpty {
                    welcome
                } else {
                    summary
                }
            }
            .padding(.horizontal, 18)
            Footer(model: model, folders: model.folders)
                .frame(height: 60).padding(.horizontal, 23).disabled(model.isWorking)
        }
        .frame(width: 464, height: 386)
        .background(Color(nsColor: .windowBackgroundColor))
        .ignoresSafeArea()
        .sheet(isPresented: $model.showingTypes) { FileTypesView() }
    }

    private var welcome: some View {
        VStack(spacing: 0) {
            Image(nsImage: NSImage(named: "Parcel") ?? NSApp.applicationIconImage).resizable().interpolation(.high).frame(width: 128, height: 128)
                .scaleEffect(model.targeted ? 1.07 : 1)
                .animation(.easeOut(duration: 0.16), value: model.targeted)
                .accessibilityHidden(true)
            Text(model.targeted ? (model.isWorking ? "Drop to add to queue" : "Release to extract") : "Drop archives here")
                .font(.system(size: 23, weight: .semibold, design: .rounded))
            Text("ZIP, RAR, 7z, TAR, and more")
                .foregroundStyle(.secondary).padding(.top, 5)
            Button("Choose Archives…") { model.browse() }
                .controlSize(.large).buttonStyle(.borderedProminent).padding(.top, 21)
        }.padding(.bottom, 12)
    }

    private func working(_ file: URL) -> some View {
        VStack(spacing: 14) {
            Image(nsImage: NSImage(named: "Parcel") ?? NSApp.applicationIconImage).resizable().frame(width: 80, height: 80).accessibilityHidden(true)
            Text(model.stopping ? "Cancelling…" : "Extracting \(file.lastPathComponent)")
                .lineLimit(1).truncationMode(.middle).font(.headline)
            if let progress = model.progress {
                ProgressView(value: progress.fraction)
                let size = ByteCountFormatter.string(fromByteCount: progress.bytes, countStyle: .file)
                Text("\(size)  ·  \(progress.filename)").lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
            } else {
                ProgressView().progressViewStyle(.linear)
                Text("Reading archive…").foregroundStyle(.secondary)
            }
            Button(model.pending.isEmpty ? "Cancel" : "Cancel All (\(model.pending.count + 1))") {
                model.cancel()
            }.disabled(model.stopping).keyboardShortcut(.cancelAction)
        }.padding(.horizontal, 42)
    }

    private var summary: some View {
        let successes = model.outputs
        let failed = model.results.count - successes.count
        let single = model.results.count == 1
        let title = failed == 0 ? (single ? "Extracted" : "\(successes.count) archives extracted")
            : (single ? "Couldn’t extract archive" : "\(successes.count) extracted, \(failed) incomplete")
        return VStack(spacing: 13) {
            Image(systemName: failed == 0 ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: single ? 42 : 27)).foregroundStyle(failed == 0 ? .green : .orange)
                .accessibilityHidden(true)
            Text(title).font(.system(size: 19, weight: .semibold, design: .rounded))
            if single, let item = model.results.first {
                Text(item.output?.lastPathComponent ?? item.name)
                    .lineLimit(1).truncationMode(.middle).foregroundStyle(.secondary)
                if let issue = item.message {
                    Text(issue).multilineTextAlignment(.center).lineLimit(3).help(issue)
                }
            } else {
                ScrollView {
                    ForEach(model.results) { item in
                        HStack {
                            Image(systemName: item.output != nil ? "folder.fill" : "exclamationmark.triangle")
                                .foregroundStyle(item.output != nil ? .blue : .orange)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(item.name).lineLimit(1).truncationMode(.middle)
                                if let issue = item.message { Text(issue).foregroundStyle(.secondary).font(.callout) }
                            }
                            Spacer()
                            if let url = item.output {
                                Button { NSWorkspace.shared.activateFileViewerSelecting([url]) } label: {
                                    Image(systemName: "magnifyingglass")
                                }.buttonStyle(.plain).help("Reveal in Finder")
                            }
                        }.padding(.vertical, 2)
                    }
                }.frame(maxHeight: 100)
            }
            HStack {
                Button("Done") { model.results = [] }.keyboardShortcut(.defaultAction)
                if !successes.isEmpty {
                    Button("Reveal in Finder") { NSWorkspace.shared.activateFileViewerSelecting(successes) }
                }
            }.padding(.top, 3)
        }.padding(.horizontal, 25)
    }
}

private struct Footer: View {
    @ObservedObject var model: AppModel
    @ObservedObject var folders: FolderAccess

    var body: some View {
        HStack(spacing: 8) {
            Text("Extract to").foregroundStyle(.secondary)
            Menu {
                Button { folders.besideArchive() } label: {
                    if folders.fixed == nil {
                        Label("Beside Archive", systemImage: "checkmark")
                    } else { Text("Beside Archive") }
                }
                if let fixed = folders.fixed {
                    Label(fixed.path, systemImage: "checkmark")
                }
                Divider()
                Button("Choose Folder…") { folders.chooseFixed() }
            } label: {
                Label(folders.fixed?.lastPathComponent ?? "Beside Archive", systemImage: "folder")
                    .lineLimit(1).truncationMode(.middle)
            }
            .frame(width: 176)
            .help(folders.fixed?.path ?? "Create a new folder next to each archive")
            Spacer()
            Toggle("Show in Finder", isOn: $model.showInFinder).toggleStyle(.checkbox)
        }
    }
}
