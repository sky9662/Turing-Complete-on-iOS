// SPDX-License-Identifier: GPL-3.0-only
// Copyright 2026 sky9662
import SwiftUI
import UIKit
import UniformTypeIdentifiers

private final class TCLayoutPresenter: NSObject, NSFilePresenter {
    let presentedItemURL: URL?
    let presentedItemOperationQueue: OperationQueue = {
        let queue = OperationQueue(); queue.maxConcurrentOperationCount = 1; return queue
    }()
    let changed: () -> Void
    init(folder: URL, changed: @escaping () -> Void) {
        presentedItemURL = folder; self.changed = changed
    }
    func presentedSubitemDidChange(at url: URL) {
        if url.lastPathComponent == "TuringComplete-layouts-v1.json" { changed() }
    }
    func presentedItemDidChange() { changed() }
}

@MainActor final class TCLayoutSync: ObservableObject {
    @Published private(set) var enabled = false
    @Published private(set) var busy = false
    @Published private(set) var message = "Stored on this device. iCloud sync is optional."
    var library: () -> TCLayoutLibrary = { TCLayoutLibrary(profiles: []) }
    var canApply: () -> Bool = { false }
    var apply: (TCLayoutLibrary) throws -> Void = { _ in }
    private let directory: URL
    private var folder: URL?
    private var presenter: TCLayoutPresenter?
    private var debounce: Task<Void, Never>?
    private var base = TCLayoutLibrary(profiles: [])
    private var generation = UUID()
    private var queued = false
    init(directory: URL) { self.directory = directory }
    deinit {
        debounce?.cancel()
        if let presenter { NSFileCoordinator.removeFilePresenter(presenter) }
        folder?.stopAccessingSecurityScopedResource()
    }
    private var bookmarkURL: URL { directory.appendingPathComponent("sync-folder.bookmark") }
    private var baselineURL: URL { directory.appendingPathComponent("sync-baseline.json") }

    func restore() {
        guard let bytes = try? Data(contentsOf: bookmarkURL), bytes.count <= 65536 else { return }
        do {
            var stale = false
            let url = try URL(resolvingBookmarkData: bytes, options: [.withoutUI], relativeTo: nil, bookmarkDataIsStale: &stale)
            try attach(url, restoring: true)
        } catch { message = "Choose your iCloud Drive folder again to resume sync. Local layouts are preserved." }
    }
    func choose(_ url: URL) {
        do { try attach(url, restoring: false) }
        catch { message = "The selected folder could not be opened. Local layouts are preserved." }
    }
    private func attach(_ url: URL, restoring: Bool) throws {
        guard url.startAccessingSecurityScopedResource() else { throw TCLayoutSyncStore.Invalid.fileType }
        var keepScope = false
        defer { if !keepScope { url.stopAccessingSecurityScopedResource() } }
        let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink != true else { throw TCLayoutSyncStore.Invalid.fileType }
        let bookmark = try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil, relativeTo: nil)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        if !restoring, FileManager.default.fileExists(atPath: baselineURL.path) {
            try FileManager.default.removeItem(at: baselineURL)
        }
        try bookmark.write(to: bookmarkURL, options: .atomic)
        disconnect(clearBookmark: false)
        base = restoring ? ((try? TCLayoutLibrary.decode(Data(contentsOf: baselineURL))) ?? TCLayoutLibrary(profiles: [])) : TCLayoutLibrary(profiles: [])
        folder = url; keepScope = true; enabled = true
        let observer = TCLayoutPresenter(folder: url) { [weak self] in
            Task { @MainActor in self?.request() }
        }
        presenter = observer; NSFileCoordinator.addFilePresenter(observer)
        message = "Sync folder connected. Local layouts remain available offline."
        request()
    }
    func disconnect(clearBookmark: Bool = true) {
        generation = UUID(); queued = false; debounce?.cancel(); debounce = nil
        if let presenter { NSFileCoordinator.removeFilePresenter(presenter) }
        presenter = nil
        folder?.stopAccessingSecurityScopedResource(); folder = nil; enabled = false
        if clearBookmark {
            try? FileManager.default.removeItem(at: bookmarkURL)
            message = "Sync is off. Local and iCloud layout files are preserved."
        }
    }
    func request() {
        guard enabled else { return }
        queued = true
        debounce?.cancel()
        debounce = Task { [weak self] in
            do { try await Task.sleep(nanoseconds: 700_000_000) } catch { return }
            await self?.synchronize()
        }
    }
    private func synchronize() async {
        guard !busy, enabled, let folder, canApply() else { return }
        busy = true; queued = false
        defer {
            busy = false
            if queued, enabled, canApply() { request() }
        }
        let snapshot = library(), baseline = base, token = generation
        let backup = directory.appendingPathComponent("sync-previous.json")
        do {
            let merged = try await Task.detached {
                try TCLayoutSyncStore.exchange(folder: folder, backup: backup, base: baseline, local: snapshot)
            }.value
            guard token == generation, enabled else { return }
            // Keep the old merge base if editing changed while I/O was in flight.
            // The next merge then detects both branches instead of losing one.
            guard canApply(), library() == snapshot else { request(); return }
            try apply(merged)
            try merged.encoded().write(to: baselineURL, options: .atomic)
            base = merged
            message = "Saved layouts updated. iCloud Drive transfers them when available. Current controls stay in place."
        } catch {
            guard token == generation else { return }
            message = "Sync paused: the file is unavailable, incompatible, full or has a conflict. Local layouts and the previous copy are preserved. Try Sync now when ready."
        }
    }
}

@MainActor private struct TCLayoutFolderPicker: UIViewControllerRepresentable {
    let chosen: (URL) -> Void
    @Environment(\.dismiss) private var dismiss
    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }
    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let picker = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
        picker.allowsMultipleSelection = false; picker.delegate = context.coordinator; return picker
    }
    func updateUIViewController(_ controller: UIDocumentPickerViewController, context: Context) {}
    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let parent: TCLayoutFolderPicker
        init(parent: TCLayoutFolderPicker) { self.parent = parent }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if let url = urls.first { parent.chosen(url) }; parent.dismiss()
        }
        func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) { parent.dismiss() }
    }
}

@MainActor struct TCLayoutSettings: View {
    @ObservedObject var model: TCControlsModel
    @ObservedObject var sync: TCLayoutSync
    @Environment(\.dismiss) private var dismiss
    @State private var picker = false
    @State private var renameID = ""
    @State private var renaming = false
    @State private var name = ""
    var body: some View {
        NavigationStack {
            Form {
                Section("Saved layouts") {
                    Text("Keep up to 32 layouts, including separate layouts for iPhone and iPad.")
                    ForEach(model.layouts.entries.filter { !$0.builtIn }) { entry in
                        HStack {
                            Text(entry.name); Spacer()
                            Button("Rename") { name = entry.name; renameID = entry.id; renaming = true }
                                .buttonStyle(.borderless).disabled(model.layouts.readOnly)
                        }
                    }
                    Button("Save current controls as a new layout") { model.saveAsNewLayout() }
                        .disabled(model.layouts.readOnly || model.layouts.entries.count > 32)
                    Text("Switch layouts from Edit controls → Layouts. Each layout keeps its button positions, sizes and actions.")
                    if let error = model.error { Text(error).foregroundStyle(.red) }
                }
                Section("iCloud Drive sync") {
                    Toggle("Sync saved layouts", isOn: Binding(get: { sync.enabled }, set: {
                        if $0 { picker = true } else { sync.disconnect() }
                    })).disabled(sync.busy)
                    Text("Choose the same folder in iCloud Drive on each device. Other Files providers can also be selected. Sync runs while the app is active; offline layouts remain usable. Your game and Steam data are not included.")
                    if sync.enabled {
                        Button("Sync now") { sync.request() }.disabled(sync.busy)
                        Button("Choose a different folder") { picker = true }.disabled(sync.busy)
                    }
                    Text(sync.message).font(.footnote)
                    if sync.busy { ProgressView() }
                }
            }.navigationTitle("Layouts & iCloud")
                .toolbar { Button("Done") { dismiss() } }
                .sheet(isPresented: $picker) { TCLayoutFolderPicker(chosen: sync.choose) }
                .alert("Layout name", isPresented: $renaming) {
                    TextField("Name", text: $name)
                    Button("Save") { model.renameLayout(renameID, name: name) }
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || name.count > 80)
                    Button("Cancel", role: .cancel) {}
                }
        }
    }
}
