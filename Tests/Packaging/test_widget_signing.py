from datetime import datetime
from pathlib import Path
import plistlib
import tempfile
import unittest
from zipfile import ZipFile

from check_release import BUNDLE, PREFIX, SCREENS, verify
from widget_signing import GROUP, GRANT, WIDGET, configure, supports_widget


def profile(bundle, team="TEAM"):
    return {"Entitlements": {"application-identifier": team + "." + bundle, GRANT: [GROUP]},
            "ExpirationDate": datetime(2099, 1, 1)}


class WidgetSigningChecks(unittest.TestCase):
    def test_require_both_profiles(self):
        app, widget = profile(BUNDLE), profile(WIDGET)
        self.assertTrue(supports_widget([app, widget]))
        for other in [profile(WIDGET, "OTHER"), dict(widget, ProvisionedDevices=["device"]),
                      dict(widget, ExpirationDate=datetime.min), profile(BUNDLE)]:
            self.assertFalse(supports_widget([app, other]))
        del app["Entitlements"][GRANT]
        self.assertFalse(supports_widget([app, widget]))

    def test_target_and_fallback(self):
        original = (Path(__file__).resolve().parents[2] / "project.yml").read_text()
        self.assertEqual(configure(original, True), original)
        self.assertEqual(original.count(GROUP), 2)
        fallback = configure(original, False)
        self.assertNotIn(GRANT, fallback)
        self.assertNotIn("CareWidget", fallback)
        self.assertIn("schemes:", fallback)
        self.assertIn("com.apple.developer.applesignin", fallback)

    def test_export(self):
        sha = "1" * 40
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            archive = folder / "Test.ipa"
            app = "Payload/KareySharey.app/"
            ext = app + "PlugIns/CareWidget.appex/"
            info = dict(CFBundleIdentifier=BUNDLE, CFBundleExecutable="Main", CFBundleVersion="7",
                        CFBundleShortVersionString="1.0", CFBundleURLTypes=[dict(CFBundleURLSchemes=["kareysharey"])])
            with ZipFile(archive, "w") as ipa:
                ipa.writestr(app + "Info.plist", plistlib.dumps(info))
                ipa.writestr(app + "Main", " ".join((*SCREENS, PREFIX + sha)))
            with self.assertRaisesRegex(ValueError, "extension missing"):
                verify(folder, sha, "7", widget=True)
            with ZipFile(archive, "a") as ipa:
                info.update(CFBundleIdentifier=WIDGET,
                            NSExtension=dict(NSExtensionPointIdentifier="com.apple.widgetkit-extension"))
                ipa.writestr(ext + "Info.plist", plistlib.dumps(info))
                ipa.writestr(ext + "CareWidget", b"fixture")
            verify(folder, sha, "7", widget=True)
