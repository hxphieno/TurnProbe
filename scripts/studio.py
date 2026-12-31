"""Bundle only tracked program assets, synthetic samples and core notices."""
import base64
import hashlib
import html
import json
import os
from pathlib import Path

ui = Path("studio")
core = Path(os.environ.get("MOON_HOME", str(Path.home() / ".moon"))) / "lib/core"
source = Path("_build/js/release/build/studio/studio.js").read_bytes()
samples = {name: Path("examples", name + ".jsonl").read_text(encoding="utf8")
           for name in ("retry", "reconciled", "codex", "damaged")}
parts = {
    "STYLE": (ui / "style.css").read_text(encoding="utf8"),
    "BUNDLE": base64.b64encode(source).decode("ascii"),
    "SAMPLES": json.dumps(samples).replace("<", r"\u003c"),
    "WORKER": (ui / "worker.js").read_text(encoding="utf8"),
    "APP": (ui / "app.js").read_text(encoding="utf8"),
    "LICENSES": html.escape("\n\n".join(p.read_text(encoding="utf8") for p in
                                     [Path("LICENSE"), core / "LICENSE", core / "NOTICE"])),
}
parts["APPHASH"] = base64.b64encode(hashlib.sha256(parts["APP"].encode("utf8")).digest()).decode("ascii")
page = (ui / "index.html").read_text(encoding="utf8")
for key, data in parts.items():
    marker = "<!--" + key + "-->"
    if page.count(marker) != 1:
        raise ValueError("Missing or duplicate template marker " + key)
    page = page.replace(marker, data)
out = Path("_build/studio/TurnProbe.html")
out.parent.mkdir(parents=True, exist_ok=True)
out.write_text(page, encoding="utf8")
print("Open locally:", out.resolve())
