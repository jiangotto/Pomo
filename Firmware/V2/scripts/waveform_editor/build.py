#!/usr/bin/env python3
"""Build a standalone, offline Pomo MI editor (Python standard library only)."""
import argparse
import base64
import json
from pathlib import Path

import sys
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "transport"))
from lut_upload import read_mi


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("input", nargs="?", type=Path, help="optional MI to embed")
    parser.add_argument("--frames", type=int, help="actual phase count for embedded MI, 1..64")
    parser.add_argument("-o", "--output", type=Path, default=Path("mi-waveform-editor.html"))
    args = parser.parse_args()
    if bool(args.input) != (args.frames is not None):
        parser.error("input MI and --frames must be supplied together")
    if args.frames is not None and not 1 <= args.frames <= 64:
        parser.error("--frames must be 1..64")
    root = Path(__file__).resolve().parent
    try:
        initial = None if args.input is None else {
            "name": args.input.name, "frames": args.frames,
            "bytes": list(read_mi(args.input)),
        }
        encoded = base64.b64encode(json.dumps(initial, ensure_ascii=True).encode()).decode()
        html = (root / "index.html").read_text(encoding="utf-8")
        html = html.replace('<script src="core.js"></script>',
                            '<script>window.INITIAL_B64="' + encoded + '";</script>\n<script>' +
                            (root / "core.js").read_text(encoding="utf-8") + '</script>')
        html = html.replace('<script src="editor.js"></script>',
                            '<script>' + (root / "editor.js").read_text(encoding="utf-8") + '</script>')
        args.output.write_text(html, encoding="utf-8")
    except (OSError, ValueError) as exc:
        parser.error(str(exc))
    print(f"Open {args.output.resolve()} in a browser; no server or network required.")


if __name__ == "__main__":
    main()
