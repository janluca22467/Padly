import hashlib
import json
import pathlib
import sys
import zipfile

source = pathlib.Path(sys.argv[1]).resolve()
target = pathlib.Path(sys.argv[2]).resolve()
manifest = json.loads((source / "manifest.json").read_text(encoding="utf-8"))
files = sorted(
    path for path in source.rglob("*")
    if path.is_file() and path.name not in ("manifest.json", ".DS_Store")
)
manifest["files"] = {
    path.relative_to(source).as_posix(): hashlib.sha256(path.read_bytes()).hexdigest()
    for path in files
}
with zipfile.ZipFile(target, "w", zipfile.ZIP_DEFLATED) as archive:
    archive.writestr("manifest.json", json.dumps(manifest, ensure_ascii=False, indent=2))
    for path in files:
        archive.write(path, path.relative_to(source).as_posix())
print(target)
