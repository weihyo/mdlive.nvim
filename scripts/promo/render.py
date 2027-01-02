"""Capture real Neovim TUI output and compose two xterm.js terminals."""

import base64
import os
import shutil
import subprocess
import sys
from pathlib import Path
from tempfile import TemporaryDirectory

from playwright.sync_api import sync_playwright

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
MAGICK = shutil.which("magick") or "convert"
sys.path.insert(0, str(ROOT / "tests/pty"))
from run import PtySession  # noqa: E402


def start_session(path, rows, cols):
    return PtySession(
        [
            os.environ.get("NVIM", "nvim"),
            "-u",
            str(HERE / "init.lua"),
            "-i",
            "NONE",
            "-n",
            str(path),
        ],
        cwd=ROOT,
        rows=rows,
        cols=cols,
    )


def capture(page, name, rows, cols, *, inspect=False):
    pipeline = name == "pipeline"
    session = start_session(HERE / f"{name}.md", rows, cols)
    try:
        session.pump(0.5)
        session.send(f":lua Promo({str(not pipeline).lower()})\r", wait=0.4)
        if pipeline:
            # On the share card, move to the blank line above the table so every row renders.
            session.send(":MdLive inspect\r" if inspect else "{", wait=0.25)
        if session.process.poll() is not None:
            raise RuntimeError("Neovim exited before capture")
        screen = page.evaluate(
            "replay",
            dict(
                id=name,
                rows=rows,
                cols=cols,
                data=base64.b64encode(session.output).decode(),
            ),
        )
        expected = (
            (
                "Tree-sitter ├",
                "booktabs",
                "Unicode flowcharts",
                "Table Row 3 / 3" if inspect else "Diagram    meruni",
            )
            if pipeline
            else (
                "󰊤 GitHub",
                "󰐣 Commands",
                "☑ Style links",
                "- [x] Reveal",
                "┌─ lua",
                ":MdLive toggle",
                ":MdLive inspect",
            )
        )
        status = screen.splitlines()[-1]
        if not all(item in status for item in ("NORMAL", f"{name}.md", "mdlive: on")):
            raise RuntimeError(f"Missing Neovim status line in {name}: {screen}")
        if not all(marker in screen for marker in expected):
            raise RuntimeError(
                f"Incomplete {name} frame. Check Neovim and run 'mise run setup' for Meruni.\n{screen}"
            )
    finally:
        session.close()


def capture_card(browser, *, hero=False):
    width, height = (1072, 688) if hero else (1280, 640)
    page = browser.new_page(
        viewport={"width": width, "height": height}, device_scale_factor=2
    )
    page.goto((HERE / "card.html").as_uri())
    if hero:
        page.evaluate("document.body.className = 'hero'")
    capture(page, "notes", 26, 49)
    if hero:
        capture(page, "pipeline", 29, 65, inspect=True)
    else:
        capture(page, "pipeline", 22, 58)
    png = page.screenshot(omit_background=hero)
    page.close()
    return png


# Normal-mode keys, display time in centiseconds, and expected screen text.
STEPS = [
    ("3G0", 115, "󰊤 GitHub"),
    ("j", 18, "󰊤 GitHub"),
    ("j8l", 170, "[GitHub](https://github.com/weihyo/mdlive.nvim)"),
    ("j", 58, "󰊤 GitHub"),
    ("j", 66, "- [x] Style links"),
    ("j", 113, "- [x] Reveal the current line"),
    ("j", 65, "- [ ] Add a custom renderer"),
    ("j", 82, "☑ Reveal the current line"),
    ("13G3l", 145, "| Tables   | booktabs | Ready  |"),
    ("j", 95, "| Links    | icons    | Ready  |"),
    ("j", 45, "Tables     booktabs"),
    ("j", 136, "Move away to render it again."),
]


def record_cursor(browser, out):
    page = browser.new_page(viewport={"width": 840, "height": 560})
    page.goto((HERE / "card.html").as_uri())
    rows, cols = 18, 61
    page.evaluate(
        """async options => {
        document.body.className = 'cursor';
        window.writeFrame = await openTerminal(options);
    }""",
        dict(id="notes", rows=rows, cols=cols, cursor=True),
    )
    session = start_session(HERE / "cursor/notes.md", rows, cols)
    with TemporaryDirectory(dir=out) as tmp:
        folder = Path(tmp)
        frames = []
        try:
            session.pump(0.55)
            session.send(":lua Promo(true)\r", wait=0.35)
            offset = 0
            for i, (keys, delay, marker) in enumerate(STEPS):
                session.send(keys, wait=0.24)
                chunk = session.output[offset:]
                offset = len(session.output)
                screen = page.evaluate(
                    "data => window.writeFrame(data)", base64.b64encode(chunk).decode()
                )
                if marker not in screen or "mdlive: on" not in screen:
                    raise RuntimeError(f"Unexpected frame {i} after {keys}: {screen}")
                frame = f"{i}.png"
                page.screenshot(path=folder / frame, omit_background=True)
                frames.extend(["-delay", str(delay), frame])
        finally:
            session.close()
            page.close()
        # A shared palette keeps unchanged cells stable across frames.
        subprocess.run(
            [
                "ffmpeg",
                "-loglevel",
                "error",
                "-i",
                "%d.png",
                "-vf",
                "palettegen",
                "-frames:v",
                "1",
                "palette.png",
            ],
            cwd=folder,
            check=True,
        )
        name = "mdlive-cursor.gif"
        subprocess.run(
            [
                MAGICK,
                *frames,
                "-channel",
                "Alpha",
                "-threshold",
                "50%",
                "+channel",
                "+dither",
                "-remap",
                "palette.png",
                "-layers",
                "Optimize",
                "-loop",
                "0",
                name,
            ],
            cwd=folder,
            check=True,
        )
        (folder / name).replace(out / name)


def main():
    if not all(
        (HERE / asset).is_file()
        for asset in (
            "node_modules/@xterm/xterm/lib/xterm.js",
            "fonts/MapleMono-NF-Regular.ttf",
            "fonts/MapleMono-NF-Bold.ttf",
        )
    ):
        raise SystemExit(
            "Install xterm.js and Maple Mono NF first (README, Social preview)."
        )
    out = ROOT / "build/promo"
    out.mkdir(parents=True, exist_ok=True)
    with sync_playwright() as pw:
        browser = pw.chromium.launch(executable_path=os.environ.get("CHROMIUM"))
        # Downsample the terminal glyphs instead of rasterizing them at 1x.
        png = subprocess.check_output(
            [MAGICK, "png:-", "-resize", "50%", "-strip", "png:-"],
            input=capture_card(browser),
        )
        if len(png) >= 1_000_000:
            raise RuntimeError("Social preview exceeds the GitHub upload limit")
        target = out / "social-preview.png"
        target.write_bytes(png)
        print(target)
        (out / "hero.png").write_bytes(capture_card(browser, hero=True))
        record_cursor(browser, out)
        browser.close()


if __name__ == "__main__":
    main()
