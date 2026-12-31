# File selection

**Status:** Accepted; shipped in 0.1.0. These contracts remain current.

Add reusable directory browsing and checked confirmation of one file without promising confinement or reserving the file.

## File selection

`FilePicker` chooses one existing readable regular file through native searchable
selection plus directory loading/navigation, eligibility, errors/retry and explicit
confirmation. Browsing/filtering/cancel preserve the committed URL. Confirmation
commits only after checks; rejected binding writes keep the picker open with
feedback. Confirm/cancel makes the picker inactive; dismiss/recreate for another choice.

The start directory is not confinement. Inputs are absolute local file URLs;
dot components normalize lexically and Parent stops at `/`. File/directory
symlinks are followed outside the starting directory; display/returned paths retain
the chosen symlink route. Broken links, unreadable/special files cannot confirm.
Directories sort first, then case-insensitive names with deterministic ties.
Dot/filesystem-hidden entries require opt-in visibility.

`FileExtensionFilter.all` allows regular files; `.only([])` allows none;
`.only([""])` includes extensionless files. Matching uses the chosen filename's
extension case-insensitively without a leading dot. Authored sets are not trimmed
or repaired; directories stay navigable. Search is current-folder-only. Changed
start-directory/hidden policy reloads; theme/geometry preserve folder/filter.

The view keeps one `FileBrowser` value for the phase, query, and highlighted row.
`FileBrowser.after` handles navigation, edits, and request results.
`FileBrowser.currentEntry` applies extension and search rules to find the row
that Return acts on. `FileLocation` checks and normalizes paths.

`FilePicker` runs each numbered request through a native task. Before using a
result, it checks for cancellation and matches the request against the mounted
state. It writes the selection binding and calls the application callbacks.
`FileDirectoryReader` reads and checks paths off the main actor.

Confirmation rechecks current kind/readability without opening/reading contents,
reserving an inode or guaranteeing a later application open. The example reads
local listings without modifying files. Plain snapshots cannot await loading and
are rejected rather than pretending to contain a loaded listing.

## Implementation and verification

- [FilePicker.swift](../../Sources/Chio/FilePicker/Presentation/FilePicker.swift)
- [FileBrowser.swift](../../Sources/Chio/FilePicker/Domain/FileBrowser.swift)
- [FileLocation.swift](../../Sources/Chio/FilePicker/Domain/FileLocation.swift)
- [FileDirectoryReader.swift](../../Sources/Chio/FilePicker/Execution/FileDirectoryReader.swift)
- [FileBrowserSpecTests.swift](../../Tests/ChioTests/FilePicker/Domain/FileBrowserSpecTests.swift)
- [FilePickerTests.swift](../../Tests/ChioTests/FilePicker/Presentation/FilePickerTests.swift)
