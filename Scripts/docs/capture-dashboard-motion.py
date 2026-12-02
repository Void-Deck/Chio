#!/usr/bin/env python3
"""Record synthetic dashboard motion examples from a release binary."""
import argparse
import hashlib
import json
import os
from pathlib import Path

from terminal_capture import record_session


ROOT = Path(__file__).resolve().parents[2]

RECIPES = {
    "instruments": (
        ["21.4 °C", "Mean 20.8 °C", "^Q quit"],
        [
            ("next sample", ["22.0 °C", "Sample 2/"], b"n"),
            ("next sample", ["19.6 °C", "Sample 3/"], b"n"),
            ("next sample", ["24.8 °C", "Sample 4/"], b"n", 1),
            ("missing reading", ["Unavailable", "Maximum 24.8 °C"], b"m"),
            ("restore reading", ["24.8 °C", "Sample 4/"], b"m"),
            ("empty history", ["Response time · empty"], b"g"),
            ("restore history", ["Response time · milliseconds"], b"g", 1),
        ],
    ),
    "metrics": (
        ["62%", "71%", "Bars", "^Q quit"],
        [
            ("next sample", ["22%", "48%"], b"n", 1),
            ("dial gauges", ["Dials", "22%"], b"v"),
            ("next sample", ["28%", "48%"], b"n"),
            ("next sample", ["24%", "49%"], b"n"),
            ("next sample", ["36%", "50%"], b"n", 1),
            ("history with gaps", ["History: gaps"], b"g"),
            ("empty history", ["History: empty"], b"g"),
            ("restore history", ["History: full", "36%"], b"g", 1),
        ],
    ),
}

SHOWCASE_RECIPES = {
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
    "forms": (
        ["grouped forms", "Automatic runs", "Saved: Chio · manual"],
        [
            ("focus Automatic runs", ["Automatic runs"], b"\t", 0.9),
            ("turn on automatic runs", ["[✓] On"], b" ", 1.1),
            ("turn off automatic runs", ["[ ] Off"], b" ", 1.1),
            ("return focus to name", ["Saved: Chio · manual"], b"\x1b[Z", 1.1),
        ],
    ),
}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", type=Path)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--showcase", action="store_true", help="Capture the separate Motion showcase.")
    args = parser.parse_args()
    binary, output = args.binary.resolve(), args.output.resolve()
    if not binary.is_file() or not os.access(binary, os.X_OK):
        parser.error("Supply the existing executable release binary; build it separately first.")
    if output.is_relative_to(ROOT) and not output.is_relative_to(ROOT / ".build"):
        parser.error("Output must be outside the checkout or beneath ignored .build.")
    if output.exists() and (not output.is_dir() or any(output.iterdir())):
        parser.error("Choose a fresh output directory; existing captures are never replaced.")
    output.mkdir(parents=True, exist_ok=True)
    sessions = []
    recipes = SHOWCASE_RECIPES if args.showcase else RECIPES
    themes = ("default",) if args.showcase else ("default", "light", "btop")
    for example, (expected, steps) in recipes.items():
        height = 24 if args.showcase and example != "forms" else 30
        for theme in themes:
            name = f"{example}-{theme}"
            session = record_session([str(binary), f"--{example}", "--theme", theme],
                                     output, name, 76, height, expected, steps)
            assert not session["diagnostics"], f"{name}: {session['diagnostics']}"
            sessions.append(session)
    evidence = dict(binary_sha256=hashlib.sha256(binary.read_bytes()).hexdigest(),
                    synthetic_only=True, sessions=sessions)
    (output / "evidence.json").write_text(json.dumps(evidence, indent=2) + "\n")
    print(f"PASS: {len(sessions)} sessions with clean exit and terminal restoration in {output}")


if __name__ == "__main__":
    main()
