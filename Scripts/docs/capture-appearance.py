#!/usr/bin/env python3
"""Capture the appearance study from a release binary in real POSIX terminals.

Writes six reviewable casts plus initial-frame casts for browser screenshots.
Add --render-previews to produce six PNGs with the vendored player and an
externally installed Node/Playwright runtime. Nothing is built or published.
Full logs and terminal-restoration evidence stay in the supplied output directory.
This probe reads only the example's fixed synthetic content; no services are used.
"""
import argparse
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess

from terminal_capture import record_session


ROOT = Path(__file__).resolve().parents[2]


def capture(binary, output, recipe, width, height, label, verify_only):
    # Move left first: native no-op End currently bubbles to ScrollView.
    # Exercise an actual End movement while keeping editing visible.
    steps = [
        ("edit", ["Field notes", "^Q quit"], b"\x05"),
        ("type", ["Field notes!"], b"\x1b[D\x1b[F!"),
        ("restore text", ["Field notes"], b"\x7f", 0.5, ["Field notes!"]),
        ("compact spacing", ["spacing: compact"], b"\x04"),
        ("roomy spacing", ["spacing: roomy"], b"\x04"),
        ("recipe spacing", ["spacing: recipe"], b"\x04"),
        ("graphs", ["Instruments", "21.4 °C"], b"\x07"),
        ("agents", ["Agents", "Build Agent"], b"\x0c", 1),
    ]
    return record_session([str(binary), "--appearance", "--treatment", recipe],
                          output, f"{recipe}-{label}", width, height,
                          ["appearance", "Build Agent", "^Q quit"], steps, verify_only)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary", type=Path)
    parser.add_argument("--output", type=Path, default=ROOT / ".build/appearance-captures")
    parser.add_argument("--verify-only", action="store_true", help="Check three 36×18 sessions; do not produce publishable clips.")
    parser.add_argument("--render-previews", action="store_true", help="Also render six PNGs; requires Node, Playwright and its Chromium browser.")
    parser.add_argument("--node", default="node", help="Node executable name or path (default: node on PATH).")
    parser.add_argument("--playwright", help="Installed Playwright module directory; otherwise Node resolves playwright normally.")
    args = parser.parse_args()
    args.binary = args.binary.resolve()
    args.output = args.output.resolve()
    if not args.binary.is_file() or not os.access(args.binary, os.X_OK):
        parser.error(f"Executable release binary not found: {args.binary}; build it separately first.")
    if args.verify_only and args.render_previews:
        parser.error("--verify-only does not produce the clips needed by --render-previews.")
    renderer = ROOT / "Scripts/docs/render-terminal-previews.cjs"
    render_command = None
    if args.render_previews:
        if args.output.is_relative_to(ROOT) and not args.output.is_relative_to(ROOT / ".build"):
            parser.error("Render output must be outside the checkout or beneath its ignored .build directory; copy reviewed media separately.")
        node = shutil.which(args.node)
        if node is None:
            parser.error("Node executable not found; supply --node with an installed runtime path.")
        if args.output.exists() and (not args.output.is_dir() or any(args.output.iterdir())):
            parser.error("Rendering requires a fresh output directory; choose a new --output.")
        render_command = [node, str(renderer)]
        if args.playwright:
            render_command.extend(["--playwright", str(Path(args.playwright).resolve())])
        try:
            subprocess.run(render_command + ["--check"], check=True, timeout=30)
        except (subprocess.CalledProcessError, subprocess.TimeoutExpired) as error:
            parser.error(f"Preview rendering prerequisite failed: {error}")
    args.output.mkdir(parents=True, exist_ok=True)
    sizes = [(36, 18, "compact")] if args.verify_only else [(100, 30, "wide"), (36, 64, "narrow")]
    results = [capture(args.binary.resolve(), args.output, recipe, width, height, label, args.verify_only)
               for recipe in ("chio", "opencode", "btop") for width, height, label in sizes]
    evidence = dict(binary_sha256=hashlib.sha256(args.binary.read_bytes()).hexdigest(),
                    synthetic_only=True, sessions=results)
    (args.output / "evidence.json").write_text(json.dumps(evidence, indent=2) + "\n")
    print(f"PASS: {len(results)} real terminal sessions with clean exit and restored settings", flush=True)
    diagnostic_count = sum(len(result["diagnostics"]) for result in results)
    if diagnostic_count:
        print(f"NOTE: {diagnostic_count} runtime warnings retained in full logs and evidence.json; trimming does not fix them.", flush=True)
    if render_command:
        initial_casts = [str(args.output / f"{result['name']}-initial.cast") for result in results]
        subprocess.run(render_command + initial_casts, check=True, timeout=180)
        print(f"PASS: six PNG previews in {args.output}; inspect clips, stills and full logs before copying media.")


if __name__ == "__main__":
    main()
