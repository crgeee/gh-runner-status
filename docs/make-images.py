#!/usr/bin/env python3
"""Regenerate docs/images/*.svg from the real dashboard running docs/demo.sh.

Standard library only. Usage: python3 docs/make-images.py
"""
import fcntl, html, os, pty, re, select, struct, termios, time
from concurrent.futures import ProcessPoolExecutor
from pathlib import Path

DOCS = Path(__file__).resolve().parent
OUT = DOCS / "images"
COLS, LINES = 150, 22
CW, LH, FS, PAD, BAR = 7.8, 18, 13, 18, 30

BASE = ["#3b4048", "#f7768e", "#73daca", "#e0af68", "#7aa2f7", "#bb9af7", "#7dcfff", "#c0caf5"]
BRIGHT = ["#7a8199", "#ff6b81", "#5ff0b0", "#ffd75f", "#89b4fa", "#d2a6ff", "#6fe3ff", "#ffffff"]
LIGHT = ["#24292f", "#cf222e", "#1a7f37", "#9a6700", "#0550ae", "#8250df", "#1b7c83", "#57606a"]
SCHEMES = {
    "dark": dict(bg="#16181f", bar="#22252f", fg="#d5d9e6", dim="#8088a0", c=BASE, b=BRIGHT),
    "neon": dict(bg="#120b1e", bar="#1f1433", fg="#e8e3f5", dim="#8d80a8", c=BASE, b=BRIGHT),
    "light": dict(bg="#ffffff", bar="#eaeef2", fg="#24292f", dim="#6e7781", c=LIGHT, b=LIGHT),
}


def xterm(n):
    if n < 16:
        return (BASE + BRIGHT)[n]
    if n >= 232:
        return "#" + f"{8 + (n - 232) * 10:02x}" * 3
    n -= 16
    return "#" + "".join(f"{0 if v == 0 else 55 + v * 40:02x}" for v in (n // 36, n // 6 % 6, n % 6))


def record(theme, keys, seconds):
    """Run the demo in a pseudo-terminal; return its output."""
    env = dict(os.environ, GH_RUNNER_STATUS_THEME=theme, TERM="xterm-256color")
    pid, fd = pty.fork()
    if pid == 0:
        os.execvpe("bash", ["bash", str(DOCS / "demo.sh")], env)
    fcntl.ioctl(fd, termios.TIOCSWINSZ, struct.pack("HHHH", LINES, COLS, 0, 0))
    start, out, keys = time.time(), b"", list(keys)
    keys.append((seconds, "q"))
    while time.time() - start < seconds + 5:
        if keys and time.time() - start >= keys[0][0]:
            os.write(fd, keys.pop(0)[1].encode())
        if select.select([fd], [], [], 0.05)[0]:
            try:
                data = os.read(fd, 65536)
            except OSError:
                break
            if not data:
                break
            out += data
    os.waitpid(pid, 0)
    return out.decode("utf8", "replace").replace("\r", "")


def frames(raw):
    # Drop anything printed after the frame, such as the goodbye line.
    return [f.split("\x1b[J")[0] for f in raw.split("\x1b[H")[1:] if "REPO" in f]


def cells(frame, scheme):
    """Parse one frame into lines of (text, fill, bold, reverse) runs."""
    fill, bold, dim, rev, lines, cur = None, False, False, False, [], []
    frame = re.sub(r"\x1b\[(\?[0-9]+[hl]|[JK])", "", frame)
    for part in re.split(r"(\x1b\[[0-9;]*m|\n)", frame):
        if part == "\n":
            lines.append(cur)
            cur = []
        elif part.startswith("\x1b["):
            codes = [int(c or 0) for c in part[2:-1].split(";")]
            while codes:
                c = codes.pop(0)
                if c == 0: fill, bold, dim, rev = None, False, False, False
                elif c == 1: bold = True
                elif c == 2: dim = True
                elif c == 7: rev = True
                elif c == 38: codes.pop(0); fill = xterm(codes.pop(0))
                elif 30 <= c <= 37: fill = scheme["c"][c - 30]
                elif 90 <= c <= 97: fill = scheme["b"][c - 90]
        elif part:
            cur.append((part, scheme["dim"] if dim else fill or scheme["fg"], bold, rev))
    lines.append(cur)
    while lines and not lines[-1]:
        lines.pop()
    return lines


def body(lines, scheme, cols):
    out = []
    for row, runs in enumerate(lines):
        col, y = 0, BAR + PAD + row * LH + FS
        if any(r[3] for r in runs):
            out.append(f'<rect x="{PAD - 6}" y="{y - FS - 1}" width="{cols * CW + 12:.0f}" height="{LH}" rx="3" '
                       f'fill="{scheme["c"][4]}" fill-opacity=".28"/>')
        for text, fill, bold, _ in runs:
            text = text[: cols - col]
            # One element per word group keeps columns aligned in any font.
            for m in re.finditer(r"\S+(?: \S+)*", text):
                x = PAD + (col + m.start()) * CW
                t = m.group(0)
                out.append(f'<text x="{x:.1f}" y="{y}" fill="{fill}"{" font-weight=\"600\"" if bold else ""} '
                           f'textLength="{len(t) * CW:.1f}" lengthAdjust="spacingAndGlyphs">{html.escape(t)}</text>')
            col += len(text)
    return "".join(out)


def svg(name, shots, theme, alt, hold=1.0, cols=COLS):
    scheme = SCHEMES[theme]
    parsed = [cells(s, scheme) for s in shots]
    w = round(cols * CW + PAD * 2)
    h = BAR + PAD * 2 + max(map(len, parsed)) * LH
    style, groups, n = "", "", len(parsed)
    if n > 1:
        total = n * hold
        style = "<style>.f{visibility:hidden;animation:%.1fs step-end infinite}" % total
        for i in range(n):
            a, b = 100 * i / n, 100 * (i + 1) / n
            style += f"@keyframes k{i}{{0%{{visibility:{'visible' if i == 0 else 'hidden'}}}" + (
                f"{a:.3f}%{{visibility:visible}}" if i else "") + (
                f"{b:.3f}%{{visibility:hidden}}" if i < n - 1 else "") + "}" + f".f{i}{{animation-name:k{i}}}"
        style += "@media(prefers-reduced-motion:reduce){.f{animation:none}.f0{visibility:visible}}</style>"
    for i, p in enumerate(parsed):
        groups += f'<g class="f f{i}">{body(p, scheme, cols)}</g>' if n > 1 else body(p, scheme, cols)
    dots = "".join(f'<circle cx="{18 + i * 18}" cy="15" r="5.5" fill="{c}"/>'
                   for i, c in enumerate(("#ff5f56", "#ffbd2e", "#27c93f")))
    (OUT / name).write_text(
        f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {w} {h}" width="{w}" height="{h}" role="img" '
        f'font-family="ui-monospace,SFMono-Regular,Menlo,Consolas,\'DejaVu Sans Mono\',monospace" font-size="{FS}">'
        f"<title>{html.escape(alt)}</title>{style}"
        f'<rect width="{w}" height="{h}" rx="10" fill="{scheme["bg"]}"/>'
        f'<path d="M0 {BAR}V10a10 10 0 0 1 10-10H{w - 10}a10 10 0 0 1 10 10V{BAR}z" fill="{scheme["bar"]}"/>{dots}'
        f'<text x="{w / 2}" y="19" text-anchor="middle" font-size="12" fill="{scheme["dim"]}">gh runner-status</text>'
        f"{groups}</svg>\n")
    print(f"{name}: {n} frame(s), {(OUT / name).stat().st_size // 1024} KB")


def main():
    OUT.mkdir(exist_ok=True)
    down = "\x1b[B"
    jobs = {
        "live": ("dark", [(9.2, down), (10.2, down), (11.2, down), (12.2, "s")], 14),
        "info": ("dark", [(5.0, "i")], 7),
        "light": ("light", [], 6),
        "neon": ("neon", [], 6),
    }
    with ProcessPoolExecutor(len(jobs)) as pool:
        raw = {k: f.result() for k, f in {k: pool.submit(record, *v) for k, v in jobs.items()}.items()}
    svg("dashboard.svg", frames(raw["live"])[-14:], "dark",
        "Live dashboard: running jobs, CPU trend, and selecting a runner with the arrow keys")
    shot = raw["info"][raw["info"].index("studio-1\n  Repo:"):]
    svg("details.svg", [shot[: shot.index("\n\n")]], "dark", "Details for one runner", cols=78)
    for theme in ("light", "neon"):
        svg(f"theme-{theme}.svg", frames(raw[theme])[-1:], theme, f"Dashboard in the {theme} theme")


if __name__ == "__main__":
    main()
