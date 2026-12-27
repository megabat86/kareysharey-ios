"""Configure only the notification entitlements allowed by Codemagic's signing profile."""
from datetime import datetime, timezone
from pathlib import Path
import plistlib
import subprocess

from check_release import BUNDLE, require

TIME = "com.apple.developer.usernotifications.time-sensitive"
CRITICAL = "com.apple.developer.usernotifications.critical-alerts"


def installed_profiles():
    library = Path.home() / "Library"
    for root in ("Developer/Xcode/UserData", "MobileDevice"):
        for path in (library / root / "Provisioning Profiles").glob("*.mobileprovision"):
            result = subprocess.run(["security", "cms", "-D", "-i", path], capture_output=True)
            if result.returncode == 0:
                yield plistlib.loads(result.stdout)


def capabilities(profiles):
    # ios_signing installs one named profile. If multiple copies match, only
    # claim capabilities that are safe whichever one use-profiles selects.
    matches = []
    now = datetime.now(timezone.utc).replace(tzinfo=None)  # plistlib reads naive UTC dates
    for profile in profiles:
        entitlements = profile.get("Entitlements", {})
        if (entitlements.get("application-identifier", "").partition(".")[2] == BUNDLE
                and profile.get("ExpirationDate", datetime.min) > now
                and not profile.get("ProvisionedDevices") and not profile.get("ProvisionsAllDevices")
                and not entitlements.get("get-task-allow")):
            matches.append({key for key in (TIME, CRITICAL) if entitlements.get(key) is True})
    return set.intersection(*matches) if matches else set()


def configure(spec, allowed):
    local = f"        {TIME}: true\n"
    require(spec.count(local) == 1, "Check notification defaults in project.yml")
    spec = spec.replace(local, "".join(f"        {key}: true\n" for key in (TIME, CRITICAL) if key in allowed))
    flags = " ".join(flag for key, flag in [(CRITICAL, "KS_CRITICAL_ALERTS"), (TIME, "KS_TIME_SENSITIVE")] if key in allowed)
    if flags:
        target = f"        PRODUCT_BUNDLE_IDENTIFIER: {BUNDLE}\n"
        require(spec.count(target) == 1, "Check app target in project.yml")
        spec = spec.replace(target, target + f'        SWIFT_ACTIVE_COMPILATION_CONDITIONS: "$(inherited) {flags}"\n')
    return spec


if __name__ == "__main__":
    allowed = capabilities(installed_profiles())
    project = Path("project.yml")
    project.write_text(configure(project.read_text(), allowed))
    for key in (TIME, CRITICAL):
        print(f"{key} {'requested' if key in allowed else 'omitted (no matching grant)'}")
