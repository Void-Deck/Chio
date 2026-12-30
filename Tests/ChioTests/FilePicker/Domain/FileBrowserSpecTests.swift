@testable import Chio
import Foundation
import Testing

/// Spec tests for what a file picker shows after each thing that can happen to it.
///
/// Everyone here is looking for a song in `/Music`.
struct FileBrowserSpecTests {
    private let music = location("/Music")
    private let albums = FileEntry(url: location("/Music/Albums"), kind: .directory, isSymbolicLink: false)
    private let bigLute = FileEntry(url: location("/Music/Big lute.mp3"), kind: .file, isSymbolicLink: false)
    private let blue = FileEntry(url: location("/Music/Blue.mp3"), kind: .file, isSymbolicLink: false)
    private let brokenLink = FileEntry(url: location("/Music/Lost.mp3"), kind: .unavailable, isSymbolicLink: true)
    private let notes = FileEntry(url: location("/Music/Notes.txt"), kind: .file, isSymbolicLink: false)
    private let speaker = FileEntry(url: location("/Music/Speaker"), kind: .other, isSymbolicLink: false)

    private var musicFolder: FileBrowser.Folder {
        FileBrowser.Folder(url: music, entries: [albums, bigLute, blue, brokenLink, notes, speaker])
    }

    // One picker in each phase. All have "b" typed and Big lute highlighted, except that
    // checking Blue highlights it, so a rule that wrongly clears either one is noticed.
    private var idle: FileBrowser { FileBrowser().after(.typed("b")).after(.highlighted(bigLute.url)) }
    private var reading: FileBrowser {
        FileBrowser().after(.openedFolder(music)).after(.typed("b")).after(.highlighted(bigLute.url))
    }
    private var choosing: FileBrowser { reading.after(.listed(musicFolder.entries)) }
    private var choosingWithProblem: FileBrowser { choosing.after(.chose(speaker)) }
    private var checking: FileBrowser { choosing.after(.chose(blue)) }
    private var unreadable: FileBrowser { reading.after(.failed("The disk was removed.")) }
    private var closed: FileBrowser { choosing.after(.closed) }

    private var everyPhase: [(name: String, browser: FileBrowser)] {
        [("idle", idle), ("reading", reading), ("choosing", choosing),
         ("choosing with a problem", choosingWithProblem), ("checking", checking),
         ("unreadable", unreadable), ("closed", closed)]
    }

    @Test("A new picker has opened nothing and asks for nothing")
    func newPicker() {
        let browser = FileBrowser()
        #expect(BrowserState(browser) == BrowserState(phase: .idle, query: "", highlighted: nil,
                                                      requestNumber: browser.requestNumber))
        #expect(browser.request == nil)
    }

    // MARK: Opening folders

    @Test("Opening a folder starts reading it afresh, whatever the picker was doing")
    func openingFolder() {
        let films = location("/Films")
        for (name, browser) in everyPhase {
            #expect(BrowserState(browser.after(.openedFolder(films)))
                    == BrowserState(phase: .reading(folder: films), query: "", highlighted: nil,
                                    requestNumber: browser.requestNumber + 1), "\(name)")
        }
    }

    @Test("A location that is not an absolute local path is shown as given, with the reason it cannot be opened")
    func openingInvalidLocation() throws {
        let locations = [try #require(URL(string: "file:Music")),
                         try #require(URL(string: "https://example.com/Music")),
                         try #require(URL(string: "Albums", relativeTo: music))]
        for invalid in locations {
            for (name, browser) in everyPhase {
                let opened = browser.after(.openedFolder(invalid))
                #expect(BrowserState(opened)
                        == BrowserState(phase: .unreadable(folder: invalid,
                                                           problem: "Choose an absolute local file path."),
                                        query: "", highlighted: nil, requestNumber: browser.requestNumber + 1),
                        "\(invalid), \(name)")
                #expect(opened.request == nil, "\(invalid), \(name)")
            }
        }
    }

    @Test("Dot components are resolved before a folder is read")
    func openingDottedLocation() throws {
        let cases = [("file:///Music/./Albums", "/Music/Albums"),
                     ("file:///Music/Albums/../../Films", "/Films"),
                     ("file:///Music/..", "/"),
                     ("file:///../../Music", "/Music")]
        for (given, folder) in cases {
            let browser = FileBrowser()
            #expect(BrowserState(browser.after(.openedFolder(try #require(URL(string: given)))))
                    == BrowserState(phase: .reading(folder: location(folder)), query: "", highlighted: nil,
                                    requestNumber: browser.requestNumber + 1), "\(given)")
        }
    }

    @Test("Parent opens the folder above, in every phase that has a folder")
    func openingParent() {
        let opened = FileBrowser().after(.openedFolder(albums.url)).after(.typed("b")).after(.highlighted(blue.url))
        let listed = opened.after(.listed([blue]))
        let inAlbums = [("reading", opened), ("choosing", listed), ("checking", listed.after(.chose(blue))),
                        ("unreadable", opened.after(.failed("The disk was removed.")))]
        for (name, browser) in inAlbums {
            #expect(BrowserState(browser.after(.openedParent))
                    == BrowserState(phase: .reading(folder: music), query: "", highlighted: nil,
                                    requestNumber: browser.requestNumber + 1), "\(name)")
        }
    }

    @Test("The parent of a top-level folder is /")
    func openingParentOfTopLevelFolder() {
        #expect(BrowserState(choosing.after(.openedParent))
                == BrowserState(phase: .reading(folder: location("/")), query: "", highlighted: nil,
                                requestNumber: choosing.requestNumber + 1))
    }

    @Test("Parent does nothing at / or when no folder is known")
    func openingParentWithoutOne() throws {
        let file = FileEntry(url: location("/Blue.mp3"), kind: .file, isSymbolicLink: false)
        let opened = FileBrowser().after(.openedFolder(location("/"))).after(.typed("b")).after(.highlighted(file.url))
        let listed = opened.after(.listed([file]))
        let dotted = FileBrowser().after(.openedFolder(try #require(URL(string: "file:///Music/.."))))
        let browsers = [("idle", idle), ("closed", closed), ("reading /", opened), ("choosing in /", listed),
                        ("checking in /", listed.after(.chose(file))),
                        ("unreadable /", opened.after(.failed("The disk was removed."))),
                        ("reading /Music/..", dotted)]
        for (name, browser) in browsers {
            #expect(BrowserState(browser.after(.openedParent)) == BrowserState(browser), "\(name)")
        }
    }

    // MARK: Typing and highlighting

    @Test("Typing changes only the query, and takes back a file that is being checked")
    func typing() {
        for (name, browser) in everyPhase {
            let phase = name == "checking" ? .choosing(musicFolder, problem: nil) : browser.phase
            for text in ["blue", ""] {
                #expect(BrowserState(browser.after(.typed(text)))
                        == BrowserState(phase: phase, query: text, highlighted: browser.highlighted,
                                        requestNumber: browser.requestNumber), "\(name), typed \"\(text)\"")
            }
        }
    }

    @Test("Typing the same text again changes nothing, even while a file is being checked")
    func typingSameText() {
        for (name, browser) in everyPhase {
            #expect(BrowserState(browser.after(.typed("b"))) == BrowserState(browser), "\(name)")
        }
    }

    @Test("Moving the highlight changes only the highlight, and takes back a file that is being checked")
    func highlighting() {
        for (name, browser) in everyPhase {
            let phase = name == "checking" ? .choosing(musicFolder, problem: nil) : browser.phase
            for url in [notes.url, nil] {
                #expect(BrowserState(browser.after(.highlighted(url)))
                        == BrowserState(phase: phase, query: "b", highlighted: url,
                                        requestNumber: browser.requestNumber),
                        "\(name), highlighted \(url?.path ?? "nothing")")
            }
        }
    }

    @Test("Highlighting the file that is being checked lets the check continue")
    func highlightingCheckedFile() {
        #expect(BrowserState(checking.after(.highlighted(blue.url))) == BrowserState(checking))
    }

    // MARK: Choosing

    @Test("Choosing a folder opens it")
    func choosingFolder() {
        for browser in [choosing, choosingWithProblem] {
            #expect(BrowserState(browser.after(.chose(albums)))
                    == BrowserState(phase: .reading(folder: albums.url), query: "", highlighted: nil,
                                    requestNumber: browser.requestNumber + 1))
        }
    }

    @Test("Choosing a file highlights it and starts checking it")
    func choosingFile() {
        for browser in [choosing, choosingWithProblem] {
            #expect(BrowserState(browser.after(.chose(blue)))
                    == BrowserState(phase: .checking(musicFolder, file: blue.url), query: "b", highlighted: blue.url,
                                    requestNumber: browser.requestNumber + 1))
        }
    }

    @Test("Choosing something that is neither a folder nor a file says so and stays put")
    func choosingUnsupportedEntry() {
        let failedCheck = checking.after(.failed("This location no longer exists."))
        for browser in [choosing, failedCheck] {
            for entry in [brokenLink, speaker] {
                #expect(BrowserState(browser.after(.chose(entry)))
                        == BrowserState(phase: .choosing(musicFolder, problem: "This entry cannot be selected."),
                                        query: "b", highlighted: browser.highlighted,
                                        requestNumber: browser.requestNumber), "\(entry.name)")
            }
        }
    }

    @Test("Nothing can be chosen unless the picker is waiting for a choice")
    func choosingTooEarlyOrTooLate() {
        let browsers = [("idle", idle), ("reading", reading), ("checking", checking),
                        ("unreadable", unreadable), ("closed", closed)]
        for (name, browser) in browsers {
            for entry in [albums, notes, brokenLink, speaker] {
                #expect(BrowserState(browser.after(.chose(entry))) == BrowserState(browser), "\(name), \(entry.name)")
            }
        }
    }

    // MARK: Results of disk work

    @Test("A listing fills the folder being read and keeps what was typed and highlighted meanwhile")
    func listing() {
        for entries in [musicFolder.entries, []] {
            #expect(BrowserState(reading.after(.listed(entries)))
                    == BrowserState(phase: .choosing(FileBrowser.Folder(url: music, entries: entries), problem: nil),
                                    query: "b", highlighted: bigLute.url, requestNumber: reading.requestNumber),
                    "\(entries.count) entries")
        }
    }

    @Test("A listing is ignored when no folder is being read")
    func unexpectedListing() {
        for (name, browser) in everyPhase where name != "reading" {
            #expect(BrowserState(browser.after(.listed([notes]))) == BrowserState(browser), "\(name)")
        }
    }

    @Test("A folder that cannot be read says why")
    func failedReading() {
        #expect(BrowserState(reading.after(.failed("This location cannot be read.")))
                == BrowserState(phase: .unreadable(folder: music, problem: "This location cannot be read."),
                                query: "b", highlighted: bigLute.url, requestNumber: reading.requestNumber))
    }

    @Test("A file that fails its check says why and leaves the folder open")
    func failedCheck() {
        #expect(BrowserState(checking.after(.failed("This location no longer exists.")))
                == BrowserState(phase: .choosing(musicFolder, problem: "This location no longer exists."),
                                query: "b", highlighted: blue.url, requestNumber: checking.requestNumber))
    }

    @Test("A failure is ignored when no disk work is under way")
    func unexpectedFailure() {
        for (name, browser) in everyPhase where !["reading", "checking"].contains(name) {
            #expect(BrowserState(browser.after(.failed("Too late."))) == BrowserState(browser), "\(name)")
        }
    }

    @Test("Abandoning a check returns to the folder without a problem")
    func abandoningCheck() {
        #expect(BrowserState(checking.after(.abandonedCheck))
                == BrowserState(phase: .choosing(musicFolder, problem: nil), query: "b", highlighted: blue.url,
                                requestNumber: checking.requestNumber))
    }

    @Test("There is nothing to abandon when no file is being checked")
    func abandoningNothing() {
        for (name, browser) in everyPhase where name != "checking" {
            #expect(BrowserState(browser.after(.abandonedCheck)) == BrowserState(browser), "\(name)")
        }
    }

    @Test("Closing keeps what was typed and highlighted")
    func closing() {
        for (name, browser) in everyPhase {
            #expect(BrowserState(browser.after(.closed))
                    == BrowserState(phase: .closed, query: "b", highlighted: browser.highlighted,
                                    requestNumber: browser.requestNumber), "\(name)")
        }
    }

    // MARK: Disk work the picker asks for

    @Test("The picker asks for disk work only while it reads a folder or checks a file")
    func requests() throws {
        let read = try #require(reading.request)
        #expect(read.number == reading.requestNumber)
        #expect(String(reflecting: read.work) == String(reflecting: FileBrowser.Request.Work.read(folder: music)))

        let check = try #require(checking.request)
        #expect(check.number == checking.requestNumber)
        #expect(String(reflecting: check.work) == String(reflecting: FileBrowser.Request.Work.check(file: blue.url)))

        for (name, browser) in everyPhase where !["reading", "checking"].contains(name) {
            #expect(browser.request == nil, "\(name)")
        }
    }

    @Test("Doing the same disk work again is a different request")
    func repeatedRequests() throws {
        let cases = [("retrying a folder", unreadable.after(.openedFolder(music)), reading),
                     ("reopening a folder still being read", reading.after(.openedFolder(music)), reading),
                     ("reopening a closed picker", closed.after(.openedFolder(music)), reading),
                     ("checking a file again", checking.after(.abandonedCheck).after(.chose(blue)), checking)]
        for (name, again, before) in cases {
            let repeated = try #require(again.request, "\(name)")
            let original = try #require(before.request, "\(name)")
            #expect(String(reflecting: repeated.work) == String(reflecting: original.work), "\(name)")
            #expect(repeated.number != original.number, "\(name)")
        }
    }

    // MARK: The row Return acts on

    @Test("Return acts on the highlighted row, or on the first match when that row is not shown")
    func currentEntry() {
        let elsewhere = location("/Music/Deleted.mp3")
        let songs = FileExtensionFilter.only(["mp3"])
        let cases: [(query: String, highlighted: URL?, extensions: FileExtensionFilter, expected: FileEntry?)] = [
            ("", notes.url, .all, notes),
            ("", speaker.url, .all, speaker),
            ("", nil, .all, albums),
            ("", elsewhere, .all, albums),
            ("notes", notes.url, .all, notes),
            ("notes", blue.url, .all, notes),
            // Big lute is listed first and also matches, but Blue is the closer match. The highlight still wins.
            ("blue", nil, .all, blue),
            ("blue", bigLute.url, .all, bigLute),
            ("no such song", blue.url, .all, nil),
            // Folders stay whatever the extensions, so that a person can still walk through them.
            ("", blue.url, songs, blue),
            ("", notes.url, songs, albums),
            ("", albums.url, songs, albums),
            ("", blue.url, .only([]), albums),
            ("notes", notes.url, songs, nil),
            ("album", blue.url, .only([]), albums),
        ]
        for (query, highlighted, extensions, expected) in cases {
            let browser = choosing.after(.typed(query)).after(.highlighted(highlighted))
            #expect(browser.currentEntry(allowing: extensions) == expected,
                    "typed \"\(query)\", highlighted \(highlighted?.lastPathComponent ?? "nothing"), \(extensions)")
        }
    }

    @Test("The file being checked is still the current row, until its extension is no longer allowed")
    func currentEntryWhileChecking() {
        #expect(checking.currentEntry(allowing: .all) == blue)
        // "b" also matches Albums, and a folder is never hidden by the allowed extensions.
        #expect(checking.currentEntry(allowing: .only(["txt"])) == albums)
        #expect(checking.after(.failed("This location no longer exists.")).currentEntry(allowing: .all) == blue)
    }

    @Test("There is no current row without a listed folder, or in an empty one")
    func noCurrentEntry() {
        let browsers = [("idle", idle), ("reading", reading), ("unreadable", unreadable), ("closed", closed),
                        ("empty folder", FileBrowser().after(.openedFolder(music)).after(.listed([])))]
        for (name, browser) in browsers {
            #expect(browser.currentEntry(allowing: .all) == nil, "\(name)")
        }
    }

    // MARK: A person using the picker

    @Test("Someone filters for a song, chooses it, and changes their mind while it is being checked")
    func changingMindDuringCheck() throws {
        let filtered = FileBrowser().after(.openedFolder(music)).after(.listed(musicFolder.entries))
            .after(.typed("blue"))
        let song = try #require(filtered.currentEntry(allowing: .all))
        #expect(song == blue)

        let checkingSong = filtered.after(.chose(song))
        #expect(checkingSong.request != nil)

        // They type something else before the check ends. Its late failure must not be shown.
        let changedMind = checkingSong.after(.typed("notes")).after(.failed("This location no longer exists."))
        #expect(BrowserState(changedMind)
                == BrowserState(phase: .choosing(musicFolder, problem: nil), query: "notes", highlighted: blue.url,
                                requestNumber: checkingSong.requestNumber))
        #expect(changedMind.request == nil)

        // Blue is still highlighted but no longer shown, so Return now chooses the notes.
        let document = try #require(changedMind.currentEntry(allowing: .all))
        #expect(BrowserState(changedMind.after(.chose(document)))
                == BrowserState(phase: .checking(musicFolder, file: notes.url), query: "notes", highlighted: notes.url,
                                requestNumber: checkingSong.requestNumber + 1))
    }

    @Test("Someone looks in a folder, goes back up, and closes the picker before the listing arrives")
    func lookingAroundThenClosing() {
        let insideAlbums = FileBrowser().after(.openedFolder(music)).after(.listed(musicFolder.entries))
            .after(.typed("alb")).after(.highlighted(albums.url)).after(.chose(albums)).after(.listed([]))
        #expect(BrowserState(insideAlbums)
                == BrowserState(phase: .choosing(FileBrowser.Folder(url: albums.url, entries: []), problem: nil),
                                query: "", highlighted: nil, requestNumber: FileBrowser().requestNumber + 2))

        let closedEarly = insideAlbums.after(.openedParent).after(.closed).after(.listed(musicFolder.entries))
        #expect(BrowserState(closedEarly)
                == BrowserState(phase: .closed, query: "", highlighted: nil,
                                requestNumber: insideAlbums.requestNumber + 1))
        #expect(closedEarly.request == nil)
    }
}

/// Everything a browser stores, so that a change to a field that should have stayed the same fails too.
private struct BrowserState {
    let phase: FileBrowser.Phase
    let query: String
    let highlighted: URL?
    let requestNumber: Int
}

extension BrowserState {
    init(_ browser: FileBrowser) {
        self.init(phase: browser.phase, query: browser.query, highlighted: browser.highlighted,
                  requestNumber: browser.requestNumber)
    }
}

extension BrowserState: Equatable {
    /// The specification does not make the picker's phases comparable, but their printed form shows every value.
    static func == (first: Self, second: Self) -> Bool {
        String(reflecting: first) == String(reflecting: second)
    }
}

/// A path on an imaginary disk. The hint keeps Foundation from looking at the real one.
private func location(_ path: String) -> URL {
    URL(filePath: path, directoryHint: .notDirectory)
}
