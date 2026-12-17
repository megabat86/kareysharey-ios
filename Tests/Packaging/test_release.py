"""Run with python3 -B -m unittest discover -s Tests/Packaging."""
import plistlib
from pathlib import Path
import tempfile
import unittest
from zipfile import ZipFile

from check_release import BUNDLE, SCREENS, PREFIX, PLACEHOLDERS, check_revision, stamped, verify

SHA = "0123456789abcdef" * 2 + "12345678"
MARKERS = (*SCREENS, PREFIX + SHA, "Open KareySharey")


class ReleaseChecks(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.folder = Path(tmp.name)

    def package(self, markers=MARKERS, bundle=BUNDLE, number="24", codec="utf-8"):
        info = dict(CFBundleIdentifier=bundle, CFBundleVersion=number, CFBundleExecutable="KareySharey")
        with ZipFile(self.folder / "App.ipa", "w") as archive:
            root = "Payload/KareySharey.app/"
            archive.writestr(root + "Info.plist", plistlib.dumps(info, fmt=plistlib.FMT_BINARY))
            archive.writestr(root + "KareySharey", b"\xcf\xfa\xed\xfe" + "\x00".join(markers).encode(codec))
            # Markers in resources or an extension must not pass for the main executable.
            archive.writestr(root + "PlugIns/Demo.appex/Demo", " ".join(MARKERS))
            archive.writestr(root + "assets.txt", " ".join(MARKERS))

    def check(self):
        verify(self.folder, SHA, "24")

    def test_built_screen_markers_and_face_id_text(self):
        for encoding in ("utf-8", "utf-16-le", "utf-16-be"):
            self.package(codec=encoding)
            self.check()

    def test_each_missing_marker(self):
        for missing in (*SCREENS, PREFIX + SHA):
            with self.subTest(missing=missing):
                self.package([marker for marker in MARKERS if marker != missing])
                with self.assertRaisesRegex(ValueError, "Missing compiled"):
                    self.check()

    def test_old_placeholder_or_unstamped_build(self):
        for stale in (*PLACEHOLDERS, PREFIX + "local"):
            self.package((*MARKERS, stale))
            with self.assertRaisesRegex(ValueError, "Stale"):
                self.check()

    def test_wrong_export(self):
        for args in (dict(bundle="com.example.demo"), dict(number="23")):
            self.package(**args)
            with self.assertRaises(ValueError):
                self.check()

    def test_missing_or_multiple_ipas(self):
        with self.assertRaisesRegex(ValueError, "one exported"):
            self.check()
        self.package()
        (self.folder / "Old.ipa").touch()
        with self.assertRaisesRegex(ValueError, "one exported"):
            self.check()

    def test_checkout_and_stamp(self):
        check_revision(SHA, SHA)
        check_revision(SHA, None)
        with self.assertRaises(ValueError):
            check_revision(SHA, "1" * 40)
        with self.assertRaises(ValueError):
            check_revision(SHA[:8], None)
        sample = 'static let marker = "kareysharey.revision.local"'
        self.assertEqual(stamped(sample, SHA), sample.replace("local", SHA))
        for bad in ("", sample * 2, stamped(sample, SHA)):
            with self.assertRaises(ValueError):
                stamped(bad, SHA)
