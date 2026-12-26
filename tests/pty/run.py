"""Verify real Neovim 0.13 PTY screen cells, anti-conceal, editing, narrow splits, inspect float, and scrolling."""

import errno
import fcntl
import json
import os
import pty
import select
import struct
import subprocess
import tempfile
import termios
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]

FIXTURE = """\
# Heading One

- Bullet item
- [ ] Pending task
- [x] Done task

> [!NOTE]
> Restrained callout body

---

See [Neovim](https://neovim.io) and `inline`.

| Name | Status | Description |
| :--- | :---: | ---: |
| engine | ready | Row-indexed diff |
| table | stable | Booktabs rules |
| wide | wrapped | Zero conceal_lines cell wrapping keeps long descriptions readable without scrolling glitches |
| code | framed | Unicode box |

```lua
local answer = 42
```

![](docs/hero.png)

Bottom parking line.
"""


class PtySession:
    def __init__(
        self, args: list[str], cwd: Path, *, rows: int = 36, cols: int = 100
    ) -> None:
        self.master, slave = pty.openpty()
        self.output = bytearray()
        self.pending = b""
        self.replies = {
            b"\x1b]11;?": b"\x1b]11;rgb:ffff/ffff/ffff\x1b\\",
            b"\x1b[5n": b"\x1b[0n",
            b"\x1b[c": b"\x1b[?1;2c",
        }
        try:
            fcntl.ioctl(
                slave, termios.TIOCSWINSZ, struct.pack("HHHH", rows, cols, 0, 0)
            )
            self.process = subprocess.Popen(
                args,
                cwd=cwd,
                stdin=slave,
                stdout=slave,
                stderr=slave,
                env={**os.environ, "TERM": "xterm-256color"},
            )
        finally:
            os.close(slave)

    def pump(self, duration: float) -> None:
        deadline = time.monotonic() + duration
        while time.monotonic() < deadline:
            remaining = max(0.01, deadline - time.monotonic())
            if not select.select([self.master], [], [], min(0.05, remaining))[0]:
                if self.process.poll() is not None:
                    break
                continue
            try:
                chunk = os.read(self.master, 65536)
            except OSError as error:
                if error.errno != errno.EIO:
                    raise
                break
            if not chunk:
                break
            self.output.extend(chunk)
            data = self.pending + chunk
            for query, reply in self.replies.items():
                for _ in range(data.count(query)):
                    os.write(self.master, reply)
            self.pending = b""
            for query in self.replies:
                for size in range(1, len(query)):
                    if data.endswith(query[:size]) and size > len(self.pending):
                        self.pending = data[-size:]

    def send(self, keys: str, wait: float = 0.12) -> None:
        os.write(self.master, keys.encode("utf-8"))
        self.pump(wait)

    def finish(self, timeout: float = 5.0) -> int:
        deadline = time.monotonic() + timeout
        while self.process.poll() is None and time.monotonic() < deadline:
            self.pump(0.05)
        if self.process.poll() is None:
            self.process.kill()
            self.process.wait()
            raise AssertionError(
                f"PTY session timed out:\n{self.output.decode(errors='replace')[-4000:]}"
            )
        return self.process.returncode

    def close(self) -> None:
        if self.process.poll() is None:
            self.process.kill()
            self.process.wait()
        os.close(self.master)


def main() -> None:
    with tempfile.TemporaryDirectory(prefix="mdlive-pty-") as directory:
        root = Path(directory)
        fixture = root / "sample.md"
        report = root / "report.json"
        fixture.write_text(FIXTURE, encoding="utf-8")

        session = PtySession(
            [
                os.environ.get("NVIM", "nvim"),
                "-u",
                str(ROOT / "tests/pty/session.lua"),
                "-i",
                "NONE",
                "-n",
                str(fixture),
            ],
            cwd=ROOT,
        )
        try:
            session.pump(0.4)
            # 1. Park cursor on bottom line and capture full rendered screen.
            session.send("G")
            session.send(":lua MdLiveCapture('rendered')\r")

            # 2. Move onto bullet line (line 3) via real motion: anti-conceal reveals '- ' and hides '•'.
            session.send("3G")
            session.send(":lua MdLiveCapture('anti_conceal')\r")

            # 3. Enter Insert mode on line 21 (opening code fence): fence anti-conceals cleanly.
            session.send("21Gi")
            session.send("", wait=0.15)
            session.send("\x1b")
            session.send(":lua MdLiveCapture('fence_cursor')\r")

            # 3b. Move onto empty-alt image line (line 25): anti-conceal reveals raw image syntax.
            session.send("25G")
            session.send(":lua MdLiveCapture('image_cursor')\r")

            # 4. Toggle off and back on, then park cursor at bottom.
            session.send(":MdLive toggle\r")
            session.send(":lua MdLiveCapture('disabled')\r")
            session.send(":MdLive toggle\r")
            session.send("G")
            session.send(":lua MdLiveCapture('reenabled')\r")

            # 5. Narrow split (18 cols < 21-col box): both table and code box degrade cleanly.
            session.send(":vsplit\r")
            session.send(":vertical resize 18\r")
            session.send(":lua MdLiveCapture('narrow')\r")
            session.send(":close\r")

            # 6. Inspect float on table row (line 16), then close with 'q' after entering or cursor move.
            session.send("16G2l")
            session.send(":MdLive inspect\r")
            session.send(":lua MdLiveCapture('inspect')\r")
            session.send("j")

            # 7. Scroll across buffer and verify zero duplicate table rows.
            session.send("G")
            session.send("gg")
            session.send(":lua MdLiveCapture('scroll_up')\r")

            # 8. With the cursor below the table, scroll right and back, then toggle while scrolled.
            session.send(":setlocal nowrap\r")
            session.send("G04zl")
            session.send(":lua MdLiveCapture('scroll_right')\r")
            session.send("0")
            session.send(":lua MdLiveCapture('scroll_left')\r")
            session.send("4zl")
            session.send(":MdLive toggle\r")
            session.send(":MdLive toggle\r")
            session.send(":lua MdLiveCapture('reenabled_right')\r")

            session.send(f":lua MdLiveSave({json.dumps(str(report))})\r")
            session.send(":qa!\r")
            code = session.finish()
            terminal = session.output.decode(errors="replace")
        finally:
            session.close()

        assert code == 0, terminal[-4000:]
        assert "Error detected" not in terminal, terminal[-4000:]

        data = json.loads(report.read_text(encoding="utf-8"))
        for key in ("rendered", "reenabled"):
            screen = data[key]
            assert "# Heading One" in screen, screen
            assert "• Bullet item" in screen, screen
            assert "☐ Pending task" in screen, screen
            assert "☑ Done task" in screen, screen
            assert "▎ NOTE" in screen, screen
            assert "———" in screen, screen
            assert "━━━" in screen, screen
            assert "───" in screen, screen
            assert "┌─ lua " in screen, screen
            assert "└" in screen, screen
            assert "https://neovim.io" not in screen, screen
            assert "scrolling glitches" in screen, screen
            assert "hero.png" in screen, screen
            assert "![](docs/hero.png)" not in screen, screen

        # Anti-conceal on bullet line reveals '- Bullet item' and removes '• Bullet item'.
        assert "- Bullet item" in data["anti_conceal"], data["anti_conceal"]
        assert "• Bullet item" not in data["anti_conceal"], data["anti_conceal"]
        assert "☐ Pending task" in data["anti_conceal"], data["anti_conceal"]

        # Anti-conceal on opening code fence reveals raw ```lua without stale ┌─ border.
        assert "```lua" in data["fence_cursor"], data["fence_cursor"]
        assert "┌─ lua " not in data["fence_cursor"], data["fence_cursor"]

        # Anti-conceal on empty-alt image reveals raw Markdown syntax.
        assert "![](docs/hero.png)" in data["image_cursor"], data["image_cursor"]

        # Disabled mode restores raw Markdown source.
        assert "- [ ] Pending task" in data["disabled"], data["disabled"]
        assert "```lua" in data["disabled"], data["disabled"]
        assert "![](docs/hero.png)" in data["disabled"], data["disabled"]

        # Narrow split drops left/right box corners cleanly.
        assert "┌─ lua " not in data["narrow"], data["narrow"]

        # Inspect float shows Codex Key/Value card for table row.
        assert "Table Row" in data["inspect"], data["inspect"]
        assert "Row-indexed diff" in data["inspect"], data["inspect"]

        # Scrolling back to top shows each table row exactly once (zero duplicate lines).
        assert data["scroll_up"].count("Row-indexed diff") == 1, data["scroll_up"]
        assert data["scroll_up"].count("Booktabs rules") == 1, data["scroll_up"]

        # The inline header rule, virtual separators and wrapped tail all move by four cells.
        for marker in ("━━━", "───", "scrolling glitches"):
            row = next(line for line in data["rendered"].splitlines() if marker in line)
            for key in ("scroll_right", "reenabled_right"):
                assert row[4:].ljust(len(row)) in data[key].splitlines(), data[key]
            assert row in data["scroll_left"].splitlines(), data["scroll_left"]

        # Buffer source lines remain untouched.
        assert data["source"] == FIXTURE.splitlines()

    print("PTY terminal test passed")


if __name__ == "__main__":
    main()
