"""Capture real Neovim TUI output and compose two xterm.js terminals."""

import base64
import os
import sys
from pathlib import Path

from playwright.sync_api import sync_playwright

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
sys.path.insert(0, str(ROOT / "tests/pty"))
from run import PtySession  # noqa: E402


def capture(page, name, rows, cols, *, theme=None):
    pipeline = name == "pipeline"
    session = PtySession(
        [
            os.environ.get("NVIM", "nvim"),
            "-u",
            str(HERE / "init.lua"),
            "-i",
            "NONE",
            "-n",
            str(HERE / f"{name}.md"),
        ],
        cwd=ROOT,
        rows=rows,
        cols=cols,
    )
    try:
        session.pump(0.5)
        command = "Compare" if theme else "Promo"
        dark = theme == "dark" if theme else not pipeline
        session.send(f":lua {command}({str(dark).lower()})\r", wait=0.4)
        if pipeline:
            session.send(":MdLive inspect\r", wait=0.25)
        if session.process.poll() is not None:
            raise RuntimeError("Neovim exited before capture")
        screen = page.evaluate(
            "replay",
            dict(
                id="notes" if theme else name,
                rows=rows,
                cols=cols,
                data=base64.b64encode(session.output).decode(),
            ),
        )
        expected = (
            ("Tree-sitter ├", "Table Row 3 / 3", "Unicode flowcharts")
            if pipeline
            else (
                "󰊤 GitHub",
                "󰗃 YouTube",
                "☑ Style links",
                "- [x] Reveal",
                "┌─ lua",
                ":MdLive toggle",
                ":MdLive inspect",
            )
        )
        if theme:
            expected = (
                "SOURCE",
                "[guide](README.md)",
                "☑ Style links",
                "┌─ lua",
                "booktabs",
            )
            if screen.count("- [x] Reveal the current line") != 2:
                raise RuntimeError(f"Missing cursor anti-conceal in {theme}: {screen}")
        status = screen.splitlines()[-1]
        if not all(item in status for item in ("NORMAL", f"{name}.md", "mdlive: on")):
            raise RuntimeError(f"Missing Neovim status line in {name}: {screen}")
        if not all(marker in screen for marker in expected):
            raise RuntimeError(
                f"Incomplete {name} frame. Check Neovim and run make install for Meruni.\n{screen}"
            )
    finally:
        session.close()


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
        page = browser.new_page(
            viewport={"width": 1280, "height": 640}, device_scale_factor=2
        )
        page.goto((HERE / "card.html").as_uri())
        capture(page, "notes", 26, 49)
        capture(page, "pipeline", 29, 65)
        png = page.screenshot(scale="css")
        page.screenshot(path=out / "social-preview@2x.png")
        if len(png) >= 1_000_000:
            raise RuntimeError("Social preview exceeds the GitHub upload limit")
        target = out / "social-preview.png"
        target.write_bytes(png)
        print(target)
        page.evaluate("document.body.className = 'hero'")
        page.screenshot(
            path=out / "hero.png", clip={"x": 0, "y": 0, "width": 1024, "height": 640}
        )
        for theme in ("dark", "light"):
            page.reload()
            page.evaluate(
                """theme => {
                document.body.className = 'compare ' + theme
                document.querySelector('#notes header').textContent = 'Markdown source    /    mdlive.nvim'
            }""",
                theme,
            )
            capture(page, "example", 27, 133, theme=theme)
            page.screenshot(path=out / f"compare-{theme}.png")
        browser.close()


if __name__ == "__main__":
    main()
