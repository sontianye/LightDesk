"""Bundle the standalone controller from the same assets as the local UI."""
from pathlib import Path


def asset(name):
    return (Path("web") / name).read_text()


page = asset("index.html")
script = "\n".join(map(asset, ("direct.js", "detail.js", "app.js")))
for marker, replacement in [
    ('<link rel="stylesheet" href="/app.css" />', f'<style>{asset("app.css")}</style>'),
    ('<script src="/app.js" defer></script>', ""),
    ("</body>", f"<script>\n{script}\n</script></body>"),
    ("连接密钥", "公网连接码"),
    ("输入主机生成的密钥", "粘贴 LD2- 开头的连接码"),
]:
    if page.count(marker) != 1:
        raise SystemExit(f"Expected one occurrence of {marker!r} in viewer template")
    page = page.replace(marker, replacement)

out = Path("dist/LightDesk.html")
out.parent.mkdir(exist_ok=True)
out.write_text(page)
