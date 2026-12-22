#!/usr/bin/env python3
"""Fast, offline validation of essential project resources before the Xcode build."""
import json
import plistlib
import re
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

root = Path(__file__).resolve().parents[1]
app = root / "NightSound"
project = root / "NightSound.xcodeproj" / "project.pbxproj"
scheme = root / "NightSound.xcodeproj" / "xcshareddata" / "xcschemes" / "NightSound.xcscheme"

def check():
    info = plistlib.loads((app / "Info.plist").read_bytes())
    assert info.get("NSMicrophoneUsageDescription"), "Missing microphone permission string"
    assert "audio" in info.get("UIBackgroundModes", []), "Background audio mode is missing"
    privacy = plistlib.loads((app / "PrivacyInfo.xcprivacy").read_bytes())
    assert privacy["NSPrivacyTracking"] is False, "Unexpected tracking declaration"
    for manifest in (app / "Assets.xcassets").rglob("Contents.json"):
        json.loads(manifest.read_text())
    icon_manifest = json.loads((app / "Assets.xcassets" / "AppIcon.appiconset" / "Contents.json").read_text())
    for item in icon_manifest["images"]:
        assert (app / "Assets.xcassets" / "AppIcon.appiconset" / item["filename"]).is_file(), "App icon missing"
    source = project.read_text()
    for swift_file in app.glob("*.swift"):
        assert swift_file.name in source, f"Source not referenced in Xcode project: {swift_file.name}"
    assert 'IPHONEOS_DEPLOYMENT_TARGET = 17.0' in source, "Unexpected deployment target"
    ids = set(re.findall(r"^\s*([A-F0-9]{24}) = \{\s*isa = ", source, re.M))
    refs = set(re.findall(r"\b[A-F0-9]{24}\b", source))
    assert refs <= ids, f"Unresolved Xcode project object IDs: {refs - ids}"
    tree = ET.parse(scheme)
    for ref in tree.iter("BuildableReference"):
        assert ref.attrib["BlueprintIdentifier"] in ids, "Scheme target not found in project"
    print("OK: plist, privacy manifest, assets, source references, shared scheme, background audio.")
    print("This is a static preflight; Xcode compilation and real iPhone testing are separate.")
if __name__ == "__main__":
    try:
        check()
    except Exception as error:
        print(f"Project preflight failed: {error}", file=sys.stderr)
        sys.exit(1)
