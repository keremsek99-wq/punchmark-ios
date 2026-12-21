"""Sign one iOS app on a disposable GitHub-hosted macOS runner."""
import base64
import datetime as dt
import os
from pathlib import Path
import plistlib
import re
import secrets
import subprocess
import sys
import tempfile
import uuid

APP = "PunchMark"
BUNDLE = "com.keremsekerci.punchmark"
TEAM = "Y2QMC43SDB"
ROOT = Path(__file__).resolve().parents[1]


def require(condition, message):
    if not condition:
        raise SystemExit(message)


def run(*args, capture=False):
    # Never log command-line arguments. Some security commands take passwords.
    p = subprocess.run(args, cwd=ROOT, stdout=subprocess.PIPE if capture else None)
    require(p.returncode == 0, f"{args[0]} failed ({p.returncode})")
    return p.stdout


def decode(value):
    try:
        return base64.b64decode("".join(value.split()), validate=True)
    except ValueError:
        raise SystemExit("Invalid base64 in signing configuration.") from None


def validate_profile(data):
    profile = plistlib.loads(data)
    ent = profile["Entitlements"]
    require(profile["TeamIdentifier"] == [TEAM] and ent.get("application-identifier") == f"{TEAM}.{BUNDLE}",
            "The profile is for a different team or app.")
    require("iOS" in profile.get("Platform", []) and not ent.get("get-task-allow")
            and not profile.get("ProvisionsAllDevices") and "ProvisionedDevices" not in profile
            and ent.get("beta-reports-active"), "An App Store distribution profile is required.")
    require(profile["ExpirationDate"] > dt.datetime.now(dt.timezone.utc).replace(tzinfo=None),
            "The distribution profile has expired.")
    uuid.UUID(profile["UUID"])
    return profile


def check_inputs(mode, number):
    require(mode in {"export-only", "upload-internal"}, "Unknown operation.")
    require(re.fullmatch(r"[1-9][0-9]{0,3}", number), "Build number must be 1 to 9999.")


def main():
    env = os.environ
    mode, number = env.get("MODE", ""), env.get("BUILD_NUMBER", "")
    check_inputs(mode, number)
    upload = mode == "upload-internal"
    require(sys.platform == "darwin" and env.get("GITHUB_EVENT_NAME") == "workflow_dispatch"
            and env.get("GITHUB_REF") == "refs/heads/main"
            and env.get("GITHUB_REPOSITORY") == "keremsek99-wq/punchmark-ios",
            "Run this workflow manually on main.")
    required = ["IOS_DIST_P12_BASE64", "IOS_DIST_P12_PASSWORD", "PROFILE_APP_BASE64"]
    api = ["ASC_KEY_ID", "ASC_ISSUER_ID", "ASC_KEY_P8_BASE64"]
    config = {name: env.pop(name, "") for name in required + api}
    missing = [name for name in required + (api if upload else []) if not config[name]]
    require(not missing, "Missing signing settings: " + ", ".join(missing))
    if upload:
        require(re.fullmatch(r"[A-Za-z0-9]{10}", config["ASC_KEY_ID"]), "Check the API key ID.")
        uuid.UUID(config["ASC_ISSUER_ID"])
        help_text = subprocess.run(["xcodebuild", "-help"], stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
        require(b"testFlightInternalTestingOnly" in help_text.stdout, "Xcode lacks the internal-only export option.")
    os.umask(0o077)
    with tempfile.TemporaryDirectory(dir=env["RUNNER_TEMP"]) as scratch:
        work = Path(scratch)
        profile_file = work / "app.mobileprovision"
        profile_file.write_bytes(decode(config["PROFILE_APP_BASE64"]))
        profile = validate_profile(run("security", "cms", "-D", "-i", profile_file, capture=True))
        folder = Path.home() / "Library/Developer/Xcode/UserData/Provisioning Profiles"
        folder.mkdir(parents=True, exist_ok=True)
        installed = folder / (profile["UUID"] + ".mobileprovision")
        p12 = work / "distribution.p12"
        p12.write_bytes(decode(config["IOS_DIST_P12_BASE64"]))
        kc = work / "build.keychain-db"
        password = secrets.token_urlsafe(36)
        old = run("security", "list-keychains", "-d", "user", capture=True).decode().splitlines()
        previous = [s.strip().strip('"') for s in old if s.strip()]
        with installed.open("xb") as out:
            out.write(profile_file.read_bytes())
        try:
            run("security", "create-keychain", "-p", password, kc)
            run("security", "set-keychain-settings", "-lut", "3600", kc)
            run("security", "unlock-keychain", "-p", password, kc)
            run("security", "import", p12, "-k", kc, "-P", config["IOS_DIST_P12_PASSWORD"],
                "-T", "/usr/bin/codesign", "-T", "/usr/bin/security")
            run("security", "set-key-partition-list", "-S", "apple-tool:,apple:,codesign:",
                "-s", "-k", password, kc, capture=True)
            run("security", "list-keychains", "-d", "user", "-s", kc, *previous)
            archive = work / f"{APP}.xcarchive"
            run("xcodebuild", "-quiet", "archive", "-project", f"{APP}.xcodeproj", "-scheme", APP,
                "-configuration", "Release", "-destination", "generic/platform=iOS",
                "-archivePath", archive, "-derivedDataPath", work / "DerivedData",
                "CODE_SIGN_STYLE=Manual", "CODE_SIGN_IDENTITY=Apple Distribution",
                "DEVELOPMENT_TEAM=" + TEAM, "CURRENT_PROJECT_VERSION=" + number,
                "PROVISIONING_PROFILE_SPECIFIER=" + profile["Name"])
            run(sys.executable, "tools/verify_archive.py", archive)
            app = archive / "Products/Applications" / f"{APP}.app"
            info = plistlib.loads((app / "Info.plist").read_bytes())
            require(info["CFBundleIdentifier"] == BUNDLE and info["CFBundleVersion"] == number,
                    "Unexpected app identity or build number.")
            run("codesign", "--verify", "--deep", "--strict", app)
            options = {"method": "app-store-connect", "destination": "upload" if upload else "export",
                       "teamID": TEAM, "signingStyle": "manual", "signingCertificate": "Apple Distribution",
                       "provisioningProfiles": {BUNDLE: profile["Name"]}, "manageAppVersionAndBuildNumber": False,
                       "uploadSymbols": True, "testFlightInternalTestingOnly": True}
            plist = work / "ExportOptions.plist"
            plist.write_bytes(plistlib.dumps(options))
            auth = []
            if upload:
                key = work / ("AuthKey_" + config["ASC_KEY_ID"] + ".p8")
                key.write_bytes(decode(config["ASC_KEY_P8_BASE64"]))
                auth = ["-authenticationKeyPath", key, "-authenticationKeyID", config["ASC_KEY_ID"],
                        "-authenticationKeyIssuerID", config["ASC_ISSUER_ID"]]
            run("xcodebuild", "-exportArchive", "-archivePath", archive, "-exportOptionsPlist",
                plist, "-exportPath", work / "Export", *auth)
            if not upload:
                require(len(list((work / "Export").glob("*.ipa"))) == 1, "No IPA was exported.")
            print(f"{APP} build {number} • {mode} completed.")
        finally:
            installed.unlink(missing_ok=True)
            if previous:
                subprocess.run(["security", "list-keychains", "-d", "user", "-s", *previous])
            if kc.exists():
                subprocess.run(["security", "delete-keychain", kc])


if __name__ == "__main__":
    main()
