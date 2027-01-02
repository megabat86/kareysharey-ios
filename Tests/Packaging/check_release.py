"""Stamp a clean checkout and validate the single exported iOS application."""
import argparse
import os
from pathlib import Path
import plistlib
import re
import subprocess
from zipfile import ZipFile

BUNDLE = "com.kareysharey.app"
PREFIX = "kareysharey.revision."
SCREENS = (
    "kareysharey.records.labs.picker",
    "kareysharey.factory.photo.gallery",
    "kareysharey.calculators.in.app",
)
PLACEHOLDERS = ("Open the archive", "Explore photos and memories on the web.")


def require(condition, message):
    if not condition:
        raise ValueError(message)


def check_revision(head, expected):
    require(re.fullmatch(r"[a-f0-9]{40}", head), "Missing Git SHA")
    require(not expected or expected.lower() == head, "Codemagic checkout differs from CM_COMMIT")


def stamped(source, head):
    original = '"' + PREFIX + 'local"'
    require(source.count(original) == 1, "Expected one unstamped release marker in ReleaseInfo.swift")
    return source.replace(original, '"' + PREFIX + head + '"')


def contains(data, literal):
    return any(literal.encode(codec) in data for codec in ("utf-8", "utf-16-le", "utf-16-be"))


def verify(folder, head, number, widget=False):
    packages = list(folder.glob("*.ipa"))
    require(len(packages) == 1, "Expected exactly one exported IPA")
    with ZipFile(packages[0]) as ipa:
        names = ipa.namelist()
        plists = [name for name in names if re.fullmatch(r"Payload/[^/]+\.app/Info\.plist", name)]
        require(len(plists) == 1, "Expected one main iOS application")
        info = plistlib.loads(ipa.read(plists[0]))
        require(info["CFBundleIdentifier"] == BUNDLE, "Wrong app in IPA")
        require(str(info["CFBundleVersion"]) == number, "Unexpected build number in IPA")
        executable = info["CFBundleExecutable"]
        require(executable and "/" not in executable, "Invalid app executable name")
        path = plists[0].removesuffix("Info.plist") + executable
        require(names.count(path) == 1, "Expected a single main executable")
        binary = ipa.read(path)
        if widget:
            require(any("kareysharey" in entry.get("CFBundleURLSchemes", [])
                        for entry in info.get("CFBundleURLTypes", [])), "Missing widget URL scheme")
            widget_path = plists[0].removesuffix("Info.plist") + "PlugIns/CareWidget.appex/"
            require(widget_path + "Info.plist" in names, "CareWidget extension missing")
            extension = plistlib.loads(ipa.read(widget_path + "Info.plist"))
            require(extension.get("CFBundleIdentifier") == BUNDLE + ".CareWidget" and
                    extension.get("NSExtension", {}).get("NSExtensionPointIdentifier") == "com.apple.widgetkit-extension",
                    "Wrong widget identifier")
            require(str(extension.get("CFBundleVersion")) == number and
                    extension.get("CFBundleShortVersionString") == info.get("CFBundleShortVersionString"),
                    "Widget and app versions differ")
            require(widget_path + "CareWidget" in names, "Widget executable missing")
    for marker in (*SCREENS, PREFIX + head):
        require(contains(binary, marker), f"Missing compiled marker {marker}")
    for old in (*PLACEHOLDERS, PREFIX + "local"):
        require(not contains(binary, old), f"Stale application text found in IPA: {old}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("step", choices=("stamp", "verify"))
    step = parser.parse_args().step
    head = subprocess.check_output(["git", "rev-parse", "HEAD"], text=True).strip()
    check_revision(head, os.getenv("CM_COMMIT"))
    number = os.getenv("PROJECT_BUILD_NUMBER", "")
    require(re.fullmatch(r"[0-9]+", number), "PROJECT_BUILD_NUMBER is missing or invalid")
    if step == "stamp":
        source = Path("KareySharey/ReleaseInfo.swift")
        source.write_text(stamped(source.read_text(encoding="utf-8"), head), encoding="utf-8")
        print(f"Stamped {head} for build {number}")
    else:
        widget = Path(".widget-build").read_text().strip() == "included"
        verify(Path("build/ios/ipa"), head, number, widget=widget)
        print("Verified embedded CareWidget" if widget else "App-only export without CareWidget")
        print(f"Verified {BUNDLE} build {number} at {head} with Records, Factory and Calculators")


if __name__ == "__main__":
    main()
