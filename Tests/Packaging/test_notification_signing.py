from datetime import datetime
from pathlib import Path
import plistlib
import unittest
from unittest.mock import patch

from notification_signing import BUNDLE, CRITICAL, TIME, capabilities, configure, installed_profiles


def profile(keys, bundle=BUNDLE):
    grants = {"application-identifier": "TEAM." + bundle, **dict.fromkeys(keys, True)}
    return {"Entitlements": grants, "ExpirationDate": datetime(2099, 1, 1)}


class NotificationSigningTests(unittest.TestCase):
    def test_capabilities_and_swift_condition_stay_in_sync(self):
        spec = (Path(__file__).resolve().parents[2] / "project.yml").read_text()
        for keys in (set(), {TIME}, {CRITICAL}, {TIME, CRITICAL}):
            with self.subTest(keys=keys):
                result = configure(spec, capabilities([profile(keys)]))
                for key in (TIME, CRITICAL):
                    self.assertEqual(f"{key}: true" in result, key in keys)
                self.assertEqual("KS_CRITICAL_ALERTS" in result, CRITICAL in keys)
                self.assertEqual("KS_TIME_SENSITIVE" in result, TIME in keys)
                self.assertIn("com.apple.developer.applesignin: [Default]", result)

    def test_only_matching_profiles_with_boolean_grants(self):
        both = profile({TIME, CRITICAL})
        self.assertEqual(capabilities([both, profile({TIME})]), {TIME})
        invalid = profile(set())
        invalid["Entitlements"].update({TIME: False, CRITICAL: "true"})
        for bad in (invalid, profile({CRITICAL}, "other." + BUNDLE),
                    dict(both, ExpirationDate=datetime.min), dict(both, ProvisionedDevices=["device"]),
                    dict(both, ProvisionsAllDevices=True)):
            self.assertFalse(capabilities([bad]))
        self.assertFalse(capabilities([]))

    @patch("notification_signing.subprocess.run")
    @patch("notification_signing.Path.home")
    def test_both_profile_locations(self, home, run):
        from tempfile import TemporaryDirectory
        with TemporaryDirectory() as folder:
            home.return_value = Path(folder)
            for root in ("Developer/Xcode/UserData", "MobileDevice"):
                path = Path(folder) / "Library" / root / "Provisioning Profiles" / "app.mobileprovision"
                path.parent.mkdir(parents=True)
                path.touch()
            run.return_value.returncode = 0
            run.return_value.stdout = plistlib.dumps(profile({TIME}))
            self.assertEqual(capabilities(installed_profiles()), {TIME})
            self.assertEqual(run.call_count, 2)
            run.return_value.returncode = 1
            self.assertFalse(capabilities(installed_profiles()))
