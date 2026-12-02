#!/usr/bin/env python3
"""Record motion-affected dashboard demos from a release binary."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import tempfile

from terminal_capture import CursorVisibility, Resize, record_session


ROOT = Path(__file__).resolve().parents[2]
UP, DOWN, RIGHT, LEFT = b"\x1b[A", b"\x1b[B", b"\x1b[C", b"\x1b[D"
TAB, RETURN, ESCAPE = b"\t", b"\r", b"\x1b"
BACK_TAB, HOME, END = b"\x1b[Z", b"\x1b[H", b"\x1b[F"
THEME = b"\x14"
# Historical clips went from light directly to default. Current demos cycle via btop.
ADVANCE_TWO_THEMES = THEME * 2
COMPACT = Resize(36, 18)
FORMS_VALIDATION_LABELS = (
    "Error: Timeout must be shorter than the interval.",
    "Error: Use whole minutes from 1 to 60.",
)

RECIPES = {
    "maps": (
        ["Singapore", "span 0.0300"],
        [
            ("request the demo route", ["Route ready", "span 0.0400"], b"g", 1.5),
            ("zoom route", ["Route ready", "span 0.0280"], b"+", 1.5),
            ("pan route", ["Center 1.287, 103.863", "span 0.0280"], RIGHT, 1.5),
            ("open place search", ["Place search", "Return submits", CursorVisibility.VISIBLE], b"/", 1),
            ("move focus from search field", ["Place search", CursorVisibility.HIDDEN], TAB),
            ("restore focus to search field", ["Place search", CursorVisibility.VISIBLE], BACK_TAB),
            ("dismiss place search", ["Route ready"], ESCAPE, 1.5, ["Place search"]),
            ("set route start at map centre", ["Requested start set"], b"1", 1.5),
            ("request unsupported route", ["No route for these locations"], b"2", 1.5),
            ("restore demo route", ["Route ready", "span 0.0400"], b"g", 1.5),
        ],
    ),
    "dashboard": (
        ["agent workspace", "4 of 4 items", "paused"],
        [
            ("select Review Agent", ["Ready when you are."], DOWN, 1),
            ("select Test Agent", ["A simulated test failed"], DOWN, 1),
            ("filter agents", ["1 of 4 items", "Docs Agent"], b"/docs", 1),
            ("clear agent filter", ["4 of 4 items", "All checks passed"], ESCAPE, 1),
            ("open palette", ["Open agent report"], b"\x0b"),
            ("select next command", ["Open agent report"], DOWN),
            ("select previous command", ["Open agent report"], UP),
            ("filter report command", ["Open agent report"], b"report", 1),
            ("open Docs Agent report", ["agent report", "Docs Agent"], RETURN, 1.5),
            ("close Docs Agent report", ["agent workspace", "Docs Agent", "4 of 4 items"], ESCAPE, 1),
        ],
    ),
    "markdown": (
        ["agent workspace", "4 of 4 items"],
        [
            ("filter to Docs Agent", ["1 of 4 items", "Docs Agent"], b"/docs"),
            ("focus Docs Agent", ["1 of 4 items"], RETURN),
            ("open report", ["agent report", "Table example"], RETURN, 1),
            ("focus first link", ["agent report"], TAB),
            ("activate file link", ["Link: Docs/Design.md"], RETURN),
            ("focus second link", ["agent report"], TAB),
            ("activate section link", ["Link: #outcome"], RETURN),
            ("focus section link again", ["Link: #outcome"], BACK_TAB),
            ("read to end", ["End of report."], END, 1),
            ("read the outcome heading", ["Outcome"], UP * 3),
            ("reveal the Swift example", ["struct RunSummary: View"], UP * 12, 1),
            ("focus report table", ["Stage", "Compile", "12.8 s"], TAB),
            ("read checks and shell example", ["Example workflow"], DOWN * 12),
            ("focus shell code", ["swift build"], TAB),
            ("focus Swift code", ["struct RunSummary: View"], TAB),
            ("scroll Swift code right", ["component at a time."], RIGHT * 24, 1),
            ("cycle theme with code scrolled", ["component at a time."], THEME, 1),
            ("restore Swift indentation", ["struct RunSummary: View"], LEFT * 24, 1),
            ("restore the default theme", ["Link: #outcome"], ADVANCE_TWO_THEMES),
            ("focus report scroll view", ["Link: #outcome"], TAB),
            ("return to report start", ["Table example"], HOME),
            ("cycle theme before compact reading", ["Table example"], THEME),
            ("resize report to compact", ["agent report", "enter link", "esc back"], COMPACT, 1),
            ("focus compact file link", ["agent report"], TAB),
            ("activate compact file link", ["Link: Docs/Design.md"], RETURN),
            ("read to compact end", ["End of report."], END, 1),
            ("return to compact start", ["Read the project docs"], HOME),
            ("close compact report", ["agent workspace", "1 of 4 items"], ESCAPE),
            ("restore wide workspace", ["agent workspace", "1 of 4 items"], Resize(76, 30), 1),
            ("open commands for the selected agent", ["Open agent report"], b"\x0b"),
            ("move command highlight", ["Open agent report"], DOWN),
            ("return to the filtered workspace", ["agent workspace", "1 of 4 items"], ESCAPE),
        ],
    ),
    "choices": (
        ["chio / choices", "1 / 2"],
        [
            ("filter languages", ["1 of 4 items"], b"/rust"),
            ("focus result", ["Rust"], RETURN),
            ("open capabilities", ["2 / 2"], RETURN),
            ("filter capabilities", ["1 of 6 items"], b"build"),
            ("focus build", ["Build"], RETURN),
            ("check build", ["1 selected"], b" "),
            ("clear query", ["6 of 6 items"], ESCAPE),
            ("filter for test", ["1 hidden"], b"/test"),
            ("focus test", ["Test"], RETURN),
            ("check test", ["2 selected"], b" "),
            ("show both checked choices", ["[x] Build", "[x] Test", "Deploy", "6 of 6 items"], ESCAPE, 1),
            ("save choices", ["Saved: Rust", "Build, Test"], b"\x13", 1),
        ],
    ),
    "feedback": (
        ["Ready to publish", "Publish", "Discard"],
        [
            ("press publish", ["Publish report?"], RETURN),
            ("dismiss prompt", ["Ready to publish"], ESCAPE, 0.5, ["Publish report?"]),
            ("reopen prompt", ["Publish report?"], RETURN),
            ("focus message", ["Publish report?"], TAB),
            ("focus cancel", ["Publish report?"], TAB),
            ("focus confirm", ["Publish report?"], TAB),
            ("confirm publish", ["Report published", "Published · ready to share"], RETURN),
            ("wait for toast to dismiss", ["Report published"], b"", 0.5, ["Published · ready to share"]),
            ("request discard", ["Discard report?"], b"\x04"),
            ("focus discard message", ["Discard report?"], TAB),
            ("focus keep", ["Discard report?"], TAB),
            ("focus discard", ["Discard report?"], TAB),
            ("confirm discard", ["Ready to publish"], RETURN, 1),
        ],
    ),
    "tabs": (
        ["Workspace overview", "←→ choose"],
        [
            ("focus Run demo", ["Workspace overview", "F6 tabs"], b"\t", 0.8),
            ("focus tab strip", ["←→ choose"], b"\x1b[17~", 0.8),
            ("focus Agents tab", ["Workspace overview"], b"\x1b[C", 0.8, ["Agent directory"]),
            ("select Agents tab", ["Agent directory"], b" ", 0.8),
            ("return focus to tab strip", ["←→ choose"], b"\x1b[17~", 0.8),
            ("focus Overview tab", ["Agent directory"], b"\x1b[D", 0.8),
            ("select Overview tab", ["Workspace overview"], b" ", 1),
        ],
    ),
    "text-entry": (
        ["chio / text entry", "Notes", "nothing persisted"],
        [
            ("enter made-up value", ["••••••••"], b"ChioDemo482!", 0.6),
            ("focus editor", ["Notes"], b"\t", 0.7),
            ("enter notes", ["Draft release notes"], b"Draft release notes", 0.6),
            ("focus Save button", ["Save"], b"\t", 0.8),
            ("activate Save", ["Accepted", "password cleared", "Draft release notes"], b"\r", 0.8, ["••••"]),
            ("lock editor", ["Inputs locked", "Draft release notes"], b"\x04", 1),
            ("unlock editor", ["^D lock", "Draft release notes"], b"\x04", 1, ["Inputs locked"]),
        ],
    ),
    "files": (
        ["file selection", "report.txt", "drafts"],
        [
            ("filter files", ["1 of 4 items"], b"/report"),
            ("focus result", ["report.txt"], RETURN),
            ("confirm file", ["Selected file", "report.txt", "Choose another file"], RETURN),
            ("reopen picker", ["Filter files", "drafts"], b"\x0f"),
            ("cancel while keeping file", ["Cancelled", "report.txt"], b"\x07"),
            ("reopen picker from native button", ["Filter files", "drafts"], RETURN, 1),
        ],
    ),
    "forms": (
        ["grouped forms", "Saved: Chio · manual"],
        [
            ("edit workspace name", ["Chio Desk", "Unsaved changes"], END + b" Desk"),
            ("focus automatic runs", ["Automatic runs"], TAB),
            ("enable automatic runs", ["[✓] On"], b" "),
            ("focus interval", ["Interval"], TAB),
            ("shorten interval", ["Interval", "Unsaved changes"], END + b"\x7f\x7f3"),
            ("focus timeout", ["Timeout"], TAB),
            ("submit mismatched durations", ["Timeout must be shorter"], b"\x13", 1.5),
            ("correct timeout", ["Unsaved changes"], END + b"\x7f1"),
            ("save corrected settings", ["Saved: Chio Desk · every 3m, timeout 1m"], b"\x13", 1),
            ("enter invalid timeout", ["Unsaved changes"], END + b"\x7fbad"),
            ("submit invalid timeout", ["Use whole minutes"], b"\x13", 1.5),
            ("cancel unsaved draft", ["Cancelled", "Saved: Chio Desk · every 3m, timeout 1m"], b"\x18"),
            ("cycle theme", ["Cancelled"], THEME, 1),
            ("resize form to compact", ["Automation", "Saved: Chio Desk"], COMPACT, 1),
            ("save in compact form", ["Saved locally"], b"\x13", 1),
            ("restore wide form", ["Saved: Chio Desk · every 3m, timeout 1m"], Resize(76, 30), 1),
        ],
    ),
    "inbox": (
        ["review inbox", "12 of 12 items", "Queue"],
        [
            ("resize queue to compact", ["Queue", "12 of 12 items", "#214 · Chio"], COMPACT, 1, ["^P preview"]),
            ("expand both panes", ["Preview", "Clamp compact panel width"], Resize(240, 50), 1),
            ("restore regular wide queue", ["Preview", "12 of 12 items"], Resize(100, 30), 1),
            ("select next review", ["#215 · SwiftTUI"], DOWN),
            ("sort queue and retain selection", ["Repository", "#215 · SwiftTUI"], b"\x13"),
            ("hide wide preview", ["Restore reader focus after dismissal", "#215 · SwiftTUI"], b"\x10", 1, ["╭ Preview"]),
            ("restore wide preview", ["Preview", "#215 · SwiftTUI"], b"\x10"),
            ("filter by review ID", ["1 of 12 items"], b"/214"),
            ("focus filtered review", ["#214"], RETURN),
            ("open review", ["review #214"], RETURN),
            ("read to end", ["End of local review."], END, 1),
            ("return to review start", ["Keep selection when search changes"], HOME),
            ("cycle reader theme", ["review #214"], THEME, 1),
            ("return to inbox", ["review inbox", "1 of 12 items", "#214 · Chio"], ESCAPE),
            ("resize filtered queue to compact", ["1 of 12 items", "#214 · Chio"], COMPACT, 1, ["^P preview"]),
            ("clear query", ["12 of 12 items"], ESCAPE),
            ("cycle to drafts", ["Drafts (4)", "4 of 4 items"], b"\x07"),
            ("cycle to all reviews", ["All (16)", "16 of 16 items"], b"\x07"),
            ("show empty search results", ["No matches.", "0 of 16 items"], b"/no-match", 1),
            ("clear empty search", ["16 of 16 items", "#214 · Chio"], ESCAPE),
            ("restore recent sort", ["Recent", "#214 · Chio"], b"\x13"),
            ("restore both panes", ["Preview", "All (16)", "16 of 16 items"], Resize(100, 30), 1),
            ("restore the default theme", ["Preview", "All (16)"], ADVANCE_TWO_THEMES, 1),
        ],
    ),
    "diff": (
        ["chio / changes", "Split · hunk 1/3"],
        [
            ("next hunk", ["Split · hunk 2/3", "@@ -39,3 +43,4 @@"], b"]", 1),
            ("next hunk", ["Split · hunk 3/3"], b"]", 1),
            ("focus next hunk button", ["Split · hunk 3/3"], TAB),
            ("focus preceding hunk button", ["Split · hunk 3/3"], b"\x1b[Z"),
            ("switch to unified", ["Unified · hunk 3/3"], b"\x0c"),
            ("previous unified hunk", ["Unified · hunk 2/3"], b"[", 1),
            ("cycle diff theme", ["Unified · hunk 2/3"], THEME, 1),
            ("read compact unified diff", ["Unified · hunk 2/3", "^Q quit"], COMPACT, 1),
            ("restore wide unified diff", ["Unified · hunk 2/3"], Resize(100, 30), 1),
            ("restore the default theme", ["Unified · hunk 2/3"], ADVANCE_TWO_THEMES),
            ("switch back to split", ["Split · hunk 2/3"], b"\x0c"),
            ("return to first hunk", ["Split · hunk 1/3"], b"\x1b[17~["),
            ("show Unicode file", ["Fixtures/Unicode.swift"], b"\x06"),
            ("show empty added file", ["Empty file added."], b"\x06", 1),
            ("show empty deleted file", ["Empty file deleted."], b"\x06"),
            ("show rename summary", ["Renamed from", "No textual changes."], b"\x06", 1),
            ("show binary summary", ["Binary content"], b"\x06", 1),
            ("return to first file", ["Sources/Greeting.swift", "Split · hunk 1/3"], b"\x06", 1),
        ],
    ),
    "keyboard-help": (
        ["keyboard help", "Runs: 0"],
        [
            ("open help", ["Keyboard shortcuts"], b"?"),
            ("focus Close", ["Keyboard shortcuts", "Close"], TAB),
            ("close help", ["Runs: 0"], ESCAPE, 0.5, ["Keyboard shortcuts"]),
            ("search agents", ["1 of 4 items"], b"/Review"),
            ("focus matching agent", ["Review Agent"], RETURN),
            ("run local action", ["Runs: 1"], b"\x12"),
            ("reopen contextual help", ["Keyboard shortcuts"], b"?", 1),
            ("return to filtered results", ["Runs: 1", "1 of 4 items"], ESCAPE, 0.5, ["Keyboard shortcuts"]),
        ],
    ),
    "pagination": (
        ["run history", "1–3 of 23"],
        [
            ("filter history", ["1–3 of 6"], b"build"),
            ("focus page size picker", ["Rows per page"], TAB),
            ("focus page controls", ["1–3 of 6"], TAB),
            ("focus next page", ["1–3 of 6"], TAB),
            ("open next page", ["4–6 of 6", "Build 13"], RETURN),
            ("reset history", ["1–3 of 23"], b"\x12"),
            ("focus page size again", ["Rows per page"], TAB),
            ("increase rows per page", ["1–5 of 23"], RIGHT, 1),
            ("cycle history theme", ["1–5 of 23"], THEME, 1),
            ("return focus to filter", ["Filter history"], BACK_TAB),
            ("show empty history search", ["No matching runs.", "No pages", "0 items"], b"zzzz", 1),
            ("restore history with new page size", ["1–5 of 23"], b"\x12", 1),
        ],
    ),
    "timers": (
        ["time studio", "0:00", "0:20"],
        [
            ("press stopwatch Start", ["Running"], RETURN),
            ("start countdown alongside stopwatch", ["Running"], b"c", 2.1),
            ("press stopwatch Pause", ["Resume", "Running"], RETURN),
            ("pause countdown independently", ["Resume", "Paused"], b"c", 0.5, ["Running"]),
            ("resume countdown independently", ["Running", "Paused"], b"c", 1.2),
            ("reset both clocks", ["0:00", "0:20"], b"r", 0.5, ["Running"]),
            ("focus stopwatch Reset", ["Stopwatch", "0:20"], TAB),
            ("focus countdown Start", ["Countdown"], TAB),
            ("press countdown Start", ["Running"], RETURN),
            ("show countdown advancing", ["0:19", "Running"]),
            ("wait for countdown expiry", ["0:00", "Complete", "Time is up."], b"", 1.5, ["Running"], 25),
            ("reset after expiry", ["0:00", "0:20", "Paused"], b"r"),
            ("cycle to next theme", ["0:20"], THEME),
            ("cycle to third theme", ["0:20"], THEME),
            ("return to starting theme", ["0:20"], THEME),
            ("resize clocks to compact", ["Stopwatch", "Countdown", "0:20"], COMPACT, 1, ["Every second counts"]),
            ("start compact stopwatch", ["Running"], b"s"),
            ("start compact countdown", ["0:19", "Running"], b"c"),
            ("reset compact clocks", ["0:00", "0:20"], b"r", 0.5, ["Running"]),
            ("restore wide clocks", ["Every second counts", "0:20"], Resize(76, 30), 1),
        ],
    ),
    "tree": (
        ["project tree", "Expanded folders: 3 / 6"],
        [
            ("collapse Sources", ["Expanded folders: 2 / 6"], RETURN),
            ("restore Sources", ["SearchableList.swift"], b" "),
            ("focus nested folder", ["SearchableList.swift"], TAB),
            ("focus child folder", ["SearchableList.swift"], TAB),
            ("collapse child", ["Expanded folders: 2 / 6"], b" ", 0.5, ["SearchableList.swift"]),
            ("cycle theme", ["Expanded folders: 2 / 6"], THEME),
            ("resize tree to compact", ["Expanded folders: 2 / 6"], COMPACT, 0.5, ["SearchableList.swift"]),
            ("reopen compact child", ["Expanded folders: 3 / 6", "SearchableList.swift"], b" ", 1),
            ("restore wide tree", ["Expanded folders: 3 / 6", "SearchableList.swift"], Resize(76, 28), 1),
        ],
    ),
    "viewport": (
        ["activity viewport", "Row 1 · Col 1"],
        [
            ("scroll down", ["Row 2 · Col 1"], DOWN),
            ("scroll right", ["Row 2 · Col 2"], RIGHT),
            ("jump to start", ["Row 1 · Col 1"], HOME),
            ("scroll down again", ["Row 3 · Col 1"], DOWN * 2),
            ("scroll one column right", ["Row 3 · Col 2"], RIGHT),
            ("scroll to column 14", ["Row 3 · Col 14"], RIGHT * 12, 1),
            ("cycle theme at current position", ["Row 3 · Col 14"], THEME, 1),
            ("resize log to compact", ["Row 3 · Col 14"], COMPACT, 1, ["A little room"]),
            ("jump to end at compact size", ["Row 32 · Col 14"], END),
            ("show last event at left edge", ["40  ✓  Docs agent", "Row 32 · Col 1"], LEFT * 13, 1),
            ("jump back to start at compact size", ["Row 1 · Col 1"], HOME),
            ("scroll before resetting", ["Row 1 · Col 2"], RIGHT),
            ("focus next viewport", ["activity viewport"], TAB),
            ("focus next control", ["activity viewport"], TAB),
            ("focus Back to start", ["Back to start"], TAB),
            ("reset scroll", ["Row 1 · Col 1"], RETURN),
            ("restore wide log", ["Row 1 · Col 1", "A little room"], Resize(76, 27), 1),
            ("focus the wide log", ["Row 1 · Col 1"], b"\x1b[17~"),
            ("focus the wide Back to start button", ["Back to start"], TAB, 1),
        ],
    ),
    # The current reading is matched at its boxed row, because the maximum
    # reference caption repeats the same value elsewhere on screen.
    "instruments": (
        ["│ 8.0 °C", "Mean 20.8 °C", "^Q quit"],
        [
            ("next sample", ["│ 32.0 °C", "Sample 2/"], b"n", 0.9),
            ("next sample", ["│ 10.0 °C", "Sample 3/"], b"n", 0.9),
            ("next sample", ["│ 36.0 °C", "Sample 4/"], b"n", 1),
            ("missing reading", ["Unavailable", "Maximum 36.0 °C"], b"m", 0.9),
            ("restore reading", ["│ 36.0 °C", "Sample 4/"], b"m", 0.9, ["Unavailable"]),
            ("empty history", ["Response time · empty"], b"g"),
            ("restore history", ["Response time · milliseconds"], b"g", 1),
        ],
    ),
    "metrics": (
        ["62%", "71%", "Bars", "^Q quit"],
        [
            ("next sample", ["12%", "15%"], b"n", 1),
            ("dial gauges", ["Dials", "12%"], b"v", 0.9),
            ("next sample", ["87%", "84%"], b"n", 0.9),
            ("next sample", ["22%", "25%"], b"n", 0.9),
            ("next sample", ["94%", "92%"], b"n", 1),
            ("history with gaps", ["History: gaps"], b"g"),
            ("empty history", ["History: empty"], b"g"),
            ("restore history", ["History: full", "94%"], b"g", 1),
        ],
    ),
}

SIZES = {
    "choices": (76, 27),
    "dashboard": (100, 36),
    "diff": (100, 30),
    "feedback": (76, 20),
    "inbox": (100, 30),
    "maps": (100, 30),
    "pagination": (76, 27),
    "tabs": (76, 24),
    "text-entry": (76, 24),
    "tree": (76, 28),
    "viewport": (76, 27),
}
STILL_PHASES = {
    "choices": "show both checked choices", "maps": "request the demo route", "keyboard-help": "open help",
    "markdown": "focus Swift code", "pagination": "open next page",
}


def capture(binary, output, example, theme, fixture, preview_only):
    expected, steps = RECIPES[example]
    width, height = SIZES.get(example, (76, 30))
    flags = ["--paused"] if example in ("dashboard", "markdown") else [f"--{example}"]
    if example == "maps":
        flags = ["--map", "street"]
    if example == "files":
        flags.extend(["--directory", str(fixture)])
    quit_key = b"q" if example in ("dashboard", "markdown", "maps") else b"\x11"
    name = f"{example}-{theme}"
    still_phase = STILL_PHASES.get(example, "initial")
    if preview_only:
        steps = [] if still_phase == "initial" else steps[:next(
            index + 1 for index, step in enumerate(steps) if step[0] == still_phase)]
        if example == "markdown":
            steps = [*steps, ("close wide report", ["agent workspace"], ESCAPE)]
    session = record_session([str(binary), *flags, "--theme", theme], output, name,
                             width, height, expected, steps,
                             still_phase=still_phase, quit_key=quit_key,
                             validation_labels=FORMS_VALIDATION_LABELS if example == "forms" else ())
    assert not session["diagnostics"], f"{name}: {session['diagnostics']}"
    print(f"PASS: {name} ({width} × {height}), clean exit and terminal restoration", flush=True)
    return session


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", type=Path)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--examples", choices=tuple(RECIPES), nargs="+",
                        default=["instruments", "metrics"], help="Capture these demos (default: instruments and metrics).")
    parser.add_argument("--maps-binary", type=Path, help="Existing release chio-maps executable.")
    args = parser.parse_args()
    binary, output = args.binary.resolve(), args.output.resolve()
    if not binary.is_file() or not os.access(binary, os.X_OK):
        parser.error("Supply the existing executable release binary; build it separately first.")
    if output.is_relative_to(ROOT) and not output.is_relative_to(ROOT / ".build"):
        parser.error("Output must be outside the checkout or beneath ignored .build.")
    if output.exists() and (not output.is_dir() or any(output.iterdir())):
        parser.error("Choose a fresh output directory; existing captures are never replaced.")
    maps_binary = None
    if "maps" in args.examples:
        maps_binary = args.maps_binary.resolve() if args.maps_binary else None
        if maps_binary is None or not maps_binary.is_file() or not os.access(maps_binary, os.X_OK):
            parser.error("Supply an existing executable file with --maps-binary for the Maps example.")
    output.mkdir(parents=True, exist_ok=True)
    # The picker displays its absolute directory. Keep even that path synthetic.
    with tempfile.TemporaryDirectory(prefix="chio-showcase-synthetic-", dir="/tmp") as directory:
        fixture = Path(directory)
        (fixture / "drafts").mkdir()
        for name in ("README-demo.txt", "report.txt", "sample.json"):
            (fixture / name).write_text("Synthetic showcase fixture\n")
        sessions = []
        for example in args.examples:
            executable = maps_binary if example == "maps" else binary
            recording_theme = "light" if example == "feedback" else "default"
            for theme in ("default", "light", "btop"):
                preview_only = example not in ("instruments", "metrics") and theme != recording_theme
                sessions.append(capture(executable, output, example, theme, fixture, preview_only))
    evidence = dict(binary_sha256=hashlib.sha256(binary.read_bytes()).hexdigest(),
                    synthetic_only=True, sessions=sessions)
    if maps_binary:
        evidence["maps_binary_sha256"] = hashlib.sha256(maps_binary.read_bytes()).hexdigest()
    (output / "evidence.json").write_text(json.dumps(evidence, indent=2) + "\n")
    print(f"PASS: {len(sessions)} sessions with clean exit and terminal restoration in {output}")


if __name__ == "__main__":
    main()
