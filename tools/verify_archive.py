"""Inspect the Release app produced by Xcode, with or without signing."""
from pathlib import Path
import plistlib
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]


def require(ok, reason):
    if not ok:
        raise SystemExit(reason)


def verify(archive):
    project, = ROOT.glob("*.xcodeproj")
    name = project.stem
    bundle = "com.keremsekerci." + name.lower()
    versions = set(re.findall(r"MARKETING_VERSION = ([0-9.]+);", (project / "project.pbxproj").read_text()))
    require(len(versions) == 1, "Inconsistent target versions.")
    app = archive / "Products/Applications" / (name + ".app")
    require(app.is_dir() and (archive / "Info.plist").is_file(), "No iPhone archive.")
    info = plistlib.loads((app / "Info.plist").read_bytes())
    require(info.get("CFBundleIdentifier") == bundle and info.get("CFBundlePackageType") == "APPL",
            "Unexpected app identifier or package type.")
    require(info["CFBundleShortVersionString"] in versions and re.fullmatch(r"[0-9]+", info["CFBundleVersion"]),
            "Check app version and build number.")
    require(info.get("CFBundleSupportedPlatforms") == ["iPhoneOS"] and 1 in info.get("UIDeviceFamily", []),
            "Expected the iPhoneOS device platform.")
    binary = app / info["CFBundleExecutable"]
    archs = subprocess.check_output(["xcrun", "lipo", "-archs", str(binary)], text=True).split()
    require("arm64" in archs, "Expected an arm64 executable.")
    require((app / "Assets.car").stat().st_size > 0, "Missing compiled assets.")
    privacy = "PrivacyInfo.xcprivacy"
    require(plistlib.loads((app / privacy).read_bytes()) == plistlib.loads((ROOT / privacy).read_bytes()),
            "Unexpected privacy manifest.")
    for resource in (ROOT / "Sources").glob("*.json"):
        require((app / resource.name).read_bytes() == resource.read_bytes(), "Check " + resource.name)
    for path in app.rglob("*"):
        require(path.suffix.lower() not in {".p8", ".p12", ".pem", ".xctest", ".storekit", ".keychain-db"},
                "Unexpected file in the app: " + path.name)
    print(f"**{name}** • iPhoneOS arm64 • {info['CFBundleShortVersionString']} "
          f"({info['CFBundleVersion']}) • {bundle} • archive checks passed")


if __name__ == "__main__":
    verify(Path(sys.argv[1]))
