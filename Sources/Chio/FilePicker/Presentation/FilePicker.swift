import Foundation
import SwiftTUIViews

/// Chooses one existing, readable regular file using native search and focus.
///
/// `selection` changes only after explicit confirmation. Cancellation preserves
/// its previous value. The `.all` extension filter allows every file; `.only([])`
/// allows none. Extensions are matched case-insensitively without a leading dot, and
/// directories remain visible for navigation. Symlinks are followed while the
/// returned URL preserves the chosen path. The starting directory is not a sandbox.
/// Confirmation rechecks the file but does not open it or reserve its contents.
@MainActor
public struct FilePicker {
    private let initialDirectory: URL
    private let selection: Binding<URL?>
    private let allowedExtensions: FileExtensionFilter
    private let showsHiddenFiles: Bool
    private let confirm: @MainActor (URL) -> Void
    private let cancel: @MainActor () -> Void
    private let injectedOperations: Operations?

    @Environment(\.chioStyle) private var theme
    @State private var reader = FileDirectoryReader()
    @State private var browser = FileBrowser()

    public init(
        directory: URL,
        selection: Binding<URL?>,
        allowedExtensions: FileExtensionFilter = .all,
        showsHiddenFiles: Bool = false,
        onConfirm: @escaping @MainActor (URL) -> Void = { _ in },
        onCancel: @escaping @MainActor () -> Void = {}
    ) {
        self.init(directory: directory, selection: selection, allowedExtensions: allowedExtensions,
                  showsHiddenFiles: showsHiddenFiles, operations: nil, onConfirm: onConfirm, onCancel: onCancel)
    }

    // The effect boundary is replaceable internally for controlled lifecycle tests.
    init(
        directory: URL,
        selection: Binding<URL?>,
        allowedExtensions: FileExtensionFilter = .all,
        showsHiddenFiles: Bool = false,
        operations: Operations?,
        onConfirm: @escaping @MainActor (URL) -> Void = { _ in },
        onCancel: @escaping @MainActor () -> Void = {}
    ) {
        initialDirectory = directory
        self.selection = selection
        self.allowedExtensions = allowedExtensions
        self.showsHiddenFiles = showsHiddenFiles
        confirm = onConfirm
        cancel = onCancel
        injectedOperations = operations
    }

    struct Operations {
        let readDirectory: @Sendable (URL, Bool) async throws -> [FileEntry]
        let validateFile: @Sendable (URL) async throws -> URL
    }
}

extension FilePicker: View {
    public var body: some View {
        // Draw this frame from browser. Handlers use liveBrowser because input
        // and disk results can arrive between frames.
        let liveBrowser = $browser
        let browser = self.browser
        let send: @MainActor @Sendable (FileBrowser.Event) -> Void = { event in
            liveBrowser.wrappedValue = liveBrowser.wrappedValue.after(event)
        }
        let closePicker: @MainActor @Sendable () -> Void = {
            guard !liveBrowser.wrappedValue.isClosed else { return }
            send(.closed)
            cancel()
        }

        let request = browser.request
        VStack(alignment: .leading, spacing: 0) {
            Text(verbatim: (browser.folder ?? initialDirectory).path)
                .foregroundStyle(theme.colors.secondaryText).lineLimit(1).truncationMode(.middle)
            HStack(spacing: 1) {
                Spinner(stage: request == nil ? .inactive : .active)
                Text(verbatim: browser.status)
                    .foregroundStyle(browser.hasProblem ? theme.colors.error : theme.colors.mutedText).lineLimit(2)
            }

            let highlight = Binding<URL?>(
                get: { liveBrowser.wrappedValue.highlighted },
                set: { send(.highlighted($0)) }
            )
            let query = Binding<String>(
                get: { liveBrowser.wrappedValue.query },
                set: { send(.typed($0)) }
            )
            SearchableList(browser.entries(allowing: allowedExtensions), selection: highlight, query: query,
                           prompt: "Filter files…", searchText: \.name) { entry in
                let icon = switch entry.kind {
                case .directory: "▸"
                case .file, .other, .unavailable: entry.isSymbolicLink ? "↗" : "·"
                }
                let label = switch entry.kind {
                case .directory: "folder"
                case .file: entry.isSymbolicLink ? "link" : ""
                case .other, .unavailable: entry.isSymbolicLink ? "link" : "unavailable"
                }
                HStack(spacing: 1) {
                    Text(icon)
                        .foregroundStyle(entry.kind.isDirectory ? theme.colors.accent : theme.colors.mutedText)
                    Text(verbatim: entry.name).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                    Text(label).foregroundStyle(theme.colors.mutedText).lineLimit(1)
                }
                .foregroundStyle(entry.kind.isSupported ? theme.colors.foreground : theme.colors.mutedText)
            }
            .onActivate { row in
                // The highlighted row can change before the screen catches up.
                guard let entry = liveBrowser.wrappedValue.currentEntry(allowing: allowedExtensions),
                      entry.id == row.id else { return }
                send(.chose(entry))
            }
            .onResultKeyPress { press in
                guard press.modifiers.isEmpty, press.key == .backspace else { return .ignored }
                send(.openedParent)
                return .handled
            }
            .disabled(browser.isClosed)

            HStack(spacing: 1) {
                Button("Parent") { send(.openedParent) }
                    .disabled(browser.parent == nil)

                let canChoose = if case .choosing = browser.phase {
                    browser.currentEntry(allowing: allowedExtensions)?.kind.isRegularFile == true
                } else {
                    false
                }
                Button(browser.isUnreadable ? "Retry" : "Choose") {
                    let current = liveBrowser.wrappedValue
                    if case .unreadable(let folder, _) = current.phase {
                        send(.openedFolder(folder))
                    } else if let entry = current.currentEntry(allowing: allowedExtensions) {
                        send(.chose(entry))
                    }
                }
                .disabled(!browser.isUnreadable && !canChoose)
                Button("Cancel", role: .cancel) { closePicker() }.disabled(browser.isClosed)
            }
            KeyHints {
                KeyHint("↑↓", "navigate")
                KeyHint("↵", "open/choose")
                KeyHint("/", "filter")
                KeyHint("⌫", "parent")
                KeyHint("^G", "cancel")
            }
        }
        .onAppear { send(.openedFolder(initialDirectory)) }
        .onDisappear { send(.closed) }
        .onChange(of: initialDirectory) {
            guard !liveBrowser.wrappedValue.isClosed else { return }
            send(.openedFolder(initialDirectory))
        }
        .onChange(of: showsHiddenFiles) {
            guard let folder = liveBrowser.wrappedValue.folder else { return }
            send(.openedFolder(folder))
        }
        .onChange(of: allowedExtensions) { send(.abandonedCheck) }
        .onKeyPress { press in
            guard press.modifiers == .ctrl, press.key == .character("g") else { return .ignored }
            closePicker()
            return .handled
        }
        .task(id: request) { [reader] in
            guard let request else { return }
            @MainActor func isCurrent() -> Bool {
                !Task.isCancelled && liveBrowser.wrappedValue.request == request
            }
            let operations = injectedOperations ?? Operations(
                readDirectory: { try await reader.readDirectory(at: $0, showsHiddenFiles: $1) },
                validateFile: { try await reader.validateFile(at: $0) }
            )
            do {
                switch request.work {
                case .read(let folder):
                    let entries = try await operations.readDirectory(folder, showsHiddenFiles)
                    guard isCurrent() else { return }
                    send(.listed(entries))
                case .check(let file):
                    let url = try await operations.validateFile(file)
                    guard isCurrent() else { return }
                    // The file has to be both readable and still the user's choice.
                    guard liveBrowser.wrappedValue.currentEntry(allowing: allowedExtensions)?.id == file else {
                        send(.abandonedCheck)
                        return
                    }
                    selection.wrappedValue = url
                    guard selection.wrappedValue == url else {
                        send(.failed("The selection was not accepted."))
                        return
                    }
                    send(.closed)
                    confirm(url)
                }
            } catch {
                guard isCurrent() else { return }
                send(.failed(error.localizedDescription))
            }
        }
    }
}

extension FilePicker.Operations: Sendable {}
