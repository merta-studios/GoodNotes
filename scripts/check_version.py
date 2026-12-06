"""Check that the iPadOS app source package (IPA build) and the integer release agree.

Run from the repository root: python3 scripts/check_version.py
No network, Xcode, third-party packages, or code generation required.
"""
from pathlib import Path
import json
import re

root = Path(__file__).resolve().parent.parent
raw_version = (root / "VERSION").read_text().strip()
assert re.fullmatch(r"[1-9][0-9]*", raw_version), "VERSION must be a positive whole number"
number = int(raw_version)
name = f"GoodNotesBetaV{number}"
projects = list(root.glob("*.swiftpm"))
assert projects == [root / f"{name}.swiftpm"], f"Expected exactly {name}.swiftpm, found {projects}"
project = projects[0]
manifest = (project / "Package.swift").read_text()
assert manifest.count(f'name: "{name}"') == 2, "Package and application names differ from VERSION"
assert f'displayVersion: "{number}"' in manifest, "Display version differs from VERSION"
assert f'bundleVersion: "{number}"' in manifest, "Bundle version differs from VERSION"
# From V30 onward the V29 identifier is deliberately stable: changing it on
# every Playgrounds release created a new iOS preferences sandbox.
identifier = f"de.mertastudios.goodnotes.betav{number if number < 30 else 29}"
assert f'bundleIdentifier: "{identifier}"' in manifest
assert f"struct {name}App: App" in (project / "Sources" / f"{name}App.swift").read_text()
assert f"**Aktuelle Version: {number}**" in (root / "VERSIONS.md").read_text()
extra_plist = re.search(r'additionalInfoPlistContentFilePath: "([^"]+)"', manifest)
if extra_plist:
    import plistlib
    path = project / extra_plist.group(1)
    assert path.is_file(), f"Missing app privacy manifest: {path}"
    assert plistlib.loads(path.read_bytes()).get("NSPhotoLibraryAddUsageDescription"), (
        "The photo-save button requires a user-facing add-to-Photos usage description")
for contents in (project / "Resources").rglob("Contents.json"):
    for image in json.loads(contents.read_text()).get("images", []):
        assert (contents.parent / image["filename"]).is_file(), f"Missing asset: {contents}"
print(f"OK: {name} (whole-number version {number}, one project, all assets present)")
