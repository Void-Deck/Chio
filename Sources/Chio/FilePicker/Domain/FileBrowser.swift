import Foundation

/// Everything a file picker is showing.
struct FileBrowser {
    let phase: Phase
    let query: String
    let highlighted: URL?
    /// Goes up each time a folder is opened or a file is checked, so that asking for
    /// the same disk work again counts as new work.
    let requestNumber: Int

    /// Nothing opened yet.
    init() {
        self.init(phase: .idle, query: "", highlighted: nil, requestNumber: 0)
    }

    private init(phase: Phase, query: String, highlighted: URL?, requestNumber: Int) {
        self.phase = phase
        self.query = query
        self.highlighted = highlighted
        self.requestNumber = requestNumber
    }

    enum Phase {
        case idle
        case reading(folder: URL)
        case choosing(Folder, problem: String?)
        case checking(Folder, file: URL)
        case unreadable(folder: URL, problem: String)
        case closed
    }

    struct Folder {
        let url: URL
        let entries: [FileEntry]
    }

    /// What just happened.
    enum Event {
        case openedFolder(URL)
        case openedParent
        case typed(String)
        case highlighted(URL?)
        case chose(FileEntry)
        case listed([FileEntry])
        case failed(String)
        case abandonedCheck
        case closed
    }

    /// Disk work the state is waiting for.
    struct Request {
        let number: Int
        let work: Work

        enum Work {
            case read(folder: URL)
            case check(file: URL)
        }
    }

    var request: Request? {
        switch phase {
        case .reading(let folder): Request(number: requestNumber, work: .read(folder: folder))
        case .checking(_, let file): Request(number: requestNumber, work: .check(file: file))
        case .idle, .choosing, .unreadable, .closed: nil
        }
    }

    var folder: URL? {
        switch phase {
        case .reading(let url), .unreadable(let url, _): url
        case .choosing(let folder, _), .checking(let folder, _): folder.url
        case .idle, .closed: nil
        }
    }

    var parent: URL? {
        guard let folder, folder.path != "/" else { return nil }
        return folder.deletingLastPathComponent()
    }

    var status: String {
        switch phase {
        case .idle, .reading: "Loading folder…"
        case .choosing(let folder, let problem):
            problem ?? (folder.entries.isEmpty ? "This folder is empty." : "Choose one file.")
        case .checking: "Checking file…"
        case .unreadable(_, let problem): problem
        case .closed: "Picker closed."
        }
    }

    var hasProblem: Bool {
        switch phase {
        case .unreadable, .choosing(_, .some): true
        case .idle, .reading, .choosing(_, .none), .checking, .closed: false
        }
    }

    var isUnreadable: Bool {
        if case .unreadable = phase { return true }
        return false
    }

    var isClosed: Bool {
        if case .closed = phase { return true }
        return false
    }

    func entries(allowing extensions: FileExtensionFilter) -> [FileEntry] {
        switch phase {
        case .choosing(let folder, _), .checking(let folder, _):
            folder.entries.filter { entry in
                switch entry.kind {
                case .file: extensions.allows(entry.url.pathExtension)
                case .directory, .other, .unavailable: true
                }
            }
        case .idle, .reading, .unreadable, .closed:
            []
        }
    }

    /// Return acts on the highlighted row or the first match if that row is gone.
    func currentEntry(allowing extensions: FileExtensionFilter) -> FileEntry? {
        let matches = SearchMatcher.filtered(entries(allowing: extensions), query: query,
                                             filter: .fuzzy, searchText: \.name)
        let id = SearchSelection.reconciled(highlighted, visibleIDs: matches.map(\.id))
        return matches.first { $0.id == id }
    }

    /// Returns what the picker should show after an action or a disk result.
    func after(_ event: Event) -> Self {
        switch event {
        case .openedFolder(let url):
            let phase: Phase = if let folder = FileLocation.normalized(url) {
                .reading(folder: folder)
            } else {
                .unreadable(folder: url, problem: FileLocation.problem)
            }
            return Self(phase: phase, query: "", highlighted: nil, requestNumber: requestNumber + 1)
        case .openedParent:
            guard let parent else { return self }
            return after(.openedFolder(parent))
        case .typed(let text):
            guard text != query else { return self }
            // Typing can change which file Return chooses, so the old check no longer applies.
            return after(.abandonedCheck).replacing(query: text)
        case .highlighted(let url):
            let browser = if case .checking(_, let file) = phase, url != file {
                after(.abandonedCheck)
            } else {
                self
            }
            return Self(phase: browser.phase, query: browser.query,
                        highlighted: url, requestNumber: browser.requestNumber)
        case .chose(let entry):
            guard case .choosing(let folder, _) = phase else { return self }
            switch entry.kind {
            case .directory:
                return after(.openedFolder(entry.url))
            case .file:
                return Self(phase: .checking(folder, file: entry.url), query: query,
                            highlighted: entry.url, requestNumber: requestNumber + 1)
            case .other, .unavailable:
                return replacing(phase: .choosing(folder, problem: "This entry cannot be selected."))
            }
        case .listed(let entries):
            guard case .reading(let url) = phase else { return self }
            return replacing(phase: .choosing(Folder(url: url, entries: entries), problem: nil))
        case .failed(let problem):
            switch phase {
            case .reading(let folder):
                return replacing(phase: .unreadable(folder: folder, problem: problem))
            case .checking(let folder, _):
                return replacing(phase: .choosing(folder, problem: problem))
            case .idle, .choosing, .unreadable, .closed: return self
            }
        case .abandonedCheck:
            guard case .checking(let folder, _) = phase else { return self }
            return replacing(phase: .choosing(folder, problem: nil))
        case .closed:
            return replacing(phase: .closed)
        }
    }

    private func replacing(phase: Phase? = nil, query: String? = nil) -> Self {
        Self(phase: phase ?? self.phase, query: query ?? self.query,
             highlighted: highlighted, requestNumber: requestNumber)
    }
}

extension FileBrowser: Equatable {}
extension FileBrowser.Phase: Equatable {}
extension FileBrowser.Folder: Equatable {}
extension FileBrowser.Request: Equatable {}
extension FileBrowser.Request.Work: Equatable {}
