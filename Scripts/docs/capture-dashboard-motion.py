#!/usr/bin/env python3
"""Record the synthetic Instruments and Metrics examples from a release binary."""
import argparse
import hashlib
import importlib.util
import json
import os
from pathlib import Path


ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location("appearance_capture", ROOT / "Scripts/docs/capture-appearance.py")
appearance = importlib.util.module_from_spec(spec)
spec.loader.exec_module(appearance)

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


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", type=Path)
    parser.add_argument("--output", type=Path, required=True)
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
    for example, (expected, steps) in RECIPES.items():
        for theme in ("default", "light", "btop"):
            name = f"{example}-{theme}"
            session = appearance.record_session([str(binary), f"--{example}", "--theme", theme],
                                                output, name, 76, 30, expected, steps)
            assert not session["diagnostics"], f"{name}: {session['diagnostics']}"
            sessions.append(session)
    evidence = dict(binary_sha256=hashlib.sha256(binary.read_bytes()).hexdigest(),
                    synthetic_only=True, sessions=sessions)
    (output / "evidence.json").write_text(json.dumps(evidence, indent=2) + "\n")
    print(f"PASS: {len(sessions)} sessions with clean exit and terminal restoration in {output}")


if __name__ == "__main__":
    main()
