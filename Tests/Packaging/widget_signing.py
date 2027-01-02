"""Include the extension only with a valid distribution pair for the shared group."""
from datetime import datetime, timezone
from pathlib import Path
import re
from notification_signing import BUNDLE, installed_profiles
from check_release import require

WIDGET = BUNDLE + ".CareWidget"
GROUP = "group.com.kareysharey.app"
GRANT = "com.apple.security.application-groups"


def supports_widget(profiles):
    teams = {BUNDLE: set(), WIDGET: set()}
    now = datetime.now(timezone.utc).replace(tzinfo=None)
    for profile in profiles:
        ent = profile.get("Entitlements", {})
        prefix, _, bundle = ent.get("application-identifier", "").partition(".")
        if (bundle not in teams or not prefix or profile.get("ProvisionedDevices")
                or profile.get("ProvisionsAllDevices") or ent.get("get-task-allow")
                or profile.get("ExpirationDate", datetime.min) <= now):
            continue
        if GROUP not in ent.get(GRANT, []):
            continue
        teams[bundle].add(ent.get("com.apple.developer.team-identifier", prefix))
    return bool(teams[BUNDLE] & teams[WIDGET])


def configure(spec, ready):
    if ready:
        return spec
    # Existing app releases can continue while the portal provisions the extension.
    spec = re.sub(r"(?ms)^  CareWidget:\n.*?(?=^schemes:)", "", spec)
    spec = spec.replace("    dependencies:\n      - target: CareWidget\n        embed: true\n", "")
    spec = spec.replace(f"        {GRANT}: [{GROUP}]\n", "")
    require("CareWidget" not in spec and GRANT not in spec, "Check widget target settings")
    return spec


if __name__ == "__main__":
    ready = supports_widget(installed_profiles())
    project = Path("project.yml")
    project.write_text(configure(project.read_text(), ready))
    Path(".widget-build").write_text("included" if ready else "omitted")
    print("Widget enabled" if ready else f"APP ONLY: need profiles for {BUNDLE} and {WIDGET} with {GROUP}")
