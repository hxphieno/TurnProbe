"""Check the actual local MoonBit archive against the tracked source tree."""
import hashlib
from pathlib import Path
import subprocess
import re
import tempfile
import zipfile

if not __debug__:
    raise RuntimeError("Assertions must be enabled")

manifest = Path("moon.mod").read_text()
module = re.search(r'^name\s*=\s*"([^"]+)"', manifest, re.M).group(1)
version = re.search(r'^version\s*=\s*"([^"]+)"', manifest, re.M).group(1)
archive = Path("_build/publish") / (module.replace("/", "-") + "-" + version + ".zip")
tracked = subprocess.check_output(["git", "ls-files", "-z"]).decode().split("\0")
expected = {p for p in tracked if p and not any(i.startswith(".") for i in Path(p).parts)}
with zipfile.ZipFile(archive) as z:
    names = set(z.namelist())
    assert len(names) == len(z.namelist())
    assert expected == names, ("missing", sorted(expected - names), "extra", sorted(names - expected))
    assert {"LICENSE", "moon.mod", "README.md", "turnprobe", "examples/codex.jsonl"} <= names
    for name in sorted(names):
        p = Path(name)
        assert not p.is_symlink() and p.is_file()
        assert z.read(name) == p.read_bytes(), name
        if p.stat().st_mode & 0o111:
            assert (z.getinfo(name).external_attr >> 16) & 0o111, name
    print("Verified %d source files and executable modes" % len(names))
    # Build a separate native consumer from the ZIP, not the working tree.
    with tempfile.TemporaryDirectory(dir=".tools/tmp") as temp:
        root = Path(temp)
        z.extractall(root / "library")
        consumer = root / "consumer"
        consumer.mkdir()
        (root / "moon.work").write_text('members = ["library", "consumer"]\n')
        (consumer / "moon.mod").write_text(
            f'name = "sample/consumer"\nversion = "0.1.0"\nimport {{ "{module}@{version}" }}\n'
        )
        (consumer / "moon.pkg").write_text(f'import {{ "{module}" @turnprobe }} for "test"\n')
        # Run the actual user-facing example from the archive in its own module.
        example = root / "library/examples/consumer_test.mbt"
        (consumer / example.name).write_bytes(example.read_bytes())
        subprocess.run(["moon", "test", "--frozen", "--deny-warn", "--target", "native", "-j", "1", "consumer"],
                       check=True, cwd=root, timeout=150)
print("SHA256", hashlib.sha256(archive.read_bytes()).hexdigest())
