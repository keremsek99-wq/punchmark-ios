"""Offline project and StoreKit preflight. Simulator tests run separately."""
import json
from pathlib import Path
import plistlib
import re
import struct
import xml.etree.ElementTree as ET


ROOT = Path(__file__).resolve().parents[1]


def require(condition, message):
    if not condition:
        raise SystemExit(message)


def read(path):
    return path.read_text(encoding="utf-8")


def check_store(app, scheme, pbx):
    config = json.loads(read(ROOT / "Pro.storekit"))
    require(len(config["products"]) == 1, "Expected one Pro product")
    product = config["products"][0]
    require(product["type"] == "NonConsumable" and float(product["displayPrice"]) > 0,
            "Expected a paid, non-consumable local product")
    locales = {item["locale"]: item for item in product["localizations"]}
    require("en_US" in locales, "Missing English product details")
    if app == "LicenseMark":
        require({"es_ES", "es_MX"} <= set(locales), "Missing Spanish product details")
    for code, item in locales.items():
        require(2 <= len(item["displayName"]) <= 30 and 1 <= len(item["description"]) <= 45,
                f"Check product copy for {code}")
    catalog = read(ROOT / "Sources/ProCatalog.swift")
    for key, value in {"app": app, "id": product["productID"], "title": locales["en_US"]["displayName"]}.items():
        require(f'static let {key} = "{value}"' in catalog, f"ProCatalog.{key} does not match the local product")
    access = read(ROOT / "Sources/ProAccess.swift")
    for token in ("offer.displayPrice", "case .verified", "Transaction.currentEntitlements",
                  "Transaction.updates", "AppStore.sync()"):
        require(token in access, f"Review StoreKit handling of {token}")
    config_ref = scheme.find("LaunchAction/StoreKitConfigurationFileReference")
    require(config_ref is not None and config_ref.get("identifier") == "../../Pro.storekit"
            and scheme.find("LaunchAction").get("buildConfiguration") == "Debug"
            and len(scheme.findall(".//StoreKitConfigurationFileReference")) == 1,
            "The local StoreKit configuration belongs only to the Debug launch action")
    ref = re.search(r'(\w{24}) = \{\s*isa = PBXFileReference;\s*lastKnownFileType = text;\s*path = "?Pro\.storekit"?;', pbx)
    require(ref and "fileRef = " + ref[1] not in pbx, "Reference Pro.storekit without copying it to the app")


def check_resources(app, source, pbx):
    assets = ROOT / "Assets.xcassets"
    for folder in (assets, ROOT / "Sources", ROOT / "Tests"):
        for path in folder.rglob("*.json"):
            json.loads(read(path))
    icon = assets / "AppIcon.appiconset"
    images = json.loads(read(icon / "Contents.json"))["images"]
    entry = next((v for v in images if v["size"] == "1024x1024" and v.get("filename")), None)
    require(entry and "ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon;" in pbx, "App icon is not configured")
    png = (icon / entry["filename"]).read_bytes()
    require(png.startswith(b"\x89PNG\r\n\x1a\n") and struct.unpack(">II", png[16:24]) == (1024, 1024)
            and png[25] == 2, "Expected a 1024 x 1024 RGB PNG icon")
    manifest = plistlib.loads((ROOT / "PrivacyInfo.xcprivacy").read_bytes())
    defaults = any(entry["NSPrivacyAccessedAPIType"].endswith("UserDefaults")
                   and entry["NSPrivacyAccessedAPITypeReasons"] for entry in manifest["NSPrivacyAccessedAPITypes"])
    require(defaults == ("UserDefaults" in source or "@AppStorage" in source), "Check UserDefaults manifest")
    for capability, apps in {"Microphone": {"AybRead", "PunchMark"}, "Camera": {"PunchMark"},
                             "SpeechRecognition": {"PunchMark"}}.items():
        require((f"NS{capability}UsageDescription" in pbx) == (app in apps), f"Check {capability} usage description")


def main():
    projects = list(ROOT.glob("*.xcodeproj"))
    require(len(projects) == 1, "Expected exactly one .xcodeproj in the repository root")
    project = projects[0]
    app = project.stem
    pbx = read(project / "project.pbxproj")
    versions = re.findall(r'MARKETING_VERSION = "?([\d.]+)"?;', pbx)
    require(len(versions) == 4 and len(set(versions)) == 1, "App and test target versions must agree")
    scheme = ET.parse(project / "xcshareddata/xcschemes" / f"{app}.xcscheme")
    refs = list(scheme.iter("BuildableReference"))
    require({v.get("BlueprintName") for v in refs} == {app, app + "Tests"}, "Unexpected scheme targets")
    for ref in refs:
        target_id = re.escape(ref.get("BlueprintIdentifier", ""))
        require(ref.get("ReferencedContainer") == "container:" + project.name
                and re.search(target_id + r" = \{\s*isa = PBXNativeTarget;", pbx), "Invalid shared scheme reference")
    test = scheme.find("TestAction/Testables/TestableReference")
    require(test is not None and test.get("skipped") == "NO"
            and test.find("BuildableReference").get("BlueprintName") == app + "Tests", "Tests must be enabled")

    sources = sorted((ROOT / "Sources").rglob("*.swift"))
    tests = sorted((ROOT / "Tests").rglob("*.swift"))
    source = "\n".join(map(read, sources))
    require(source.count("@main") == 1 and source.count("ProHost {") == 1
            and "ProInfoButton(" in source and re.search(r"\bProGate(?:\(spanish: es\))? \{", source),
            "Check Swift entry point and Pro access")
    paths = {p.relative_to(ROOT).as_posix() for p in sources + tests}
    paths.update({"Assets.xcassets", "PrivacyInfo.xcprivacy"})
    paths.update(p.relative_to(ROOT).as_posix() for p in (ROOT / "Sources").rglob("*.json"))
    for name in paths:
        ref = re.search(r'(\w{24}) = \{\s*isa = PBXFileReference;[^{}]*?\bpath = "?'
                        + re.escape(name) + r'"?;', pbx)
        require(ref and "fileRef = " + ref[1] in pbx, f"Missing build reference for {name}")
    for name in re.findall(r'path = "?((?:Sources|Tests)/[^";]+)"?;', pbx):
        require((ROOT / name).is_file(), f"Missing project input {name}")
    check_resources(app, source, pbx)
    bundle = "com.keremsekerci." + app.lower()
    require(pbx.count(f"PRODUCT_BUNDLE_IDENTIFIER = {bundle};") == 2
            and pbx.count(f"PRODUCT_BUNDLE_IDENTIFIER = {bundle}.tests;") == 2
            and pbx.count("DEVELOPMENT_TEAM = Y2QMC43SDB;") == 4,
            "Check release team and bundle IDs")
    require(f'static let id = "{bundle}.pro"' in source, "Unexpected purchase identifier")
    require(scheme.find("ArchiveAction").get("buildConfiguration") == "Release", "Archive must use Release")
    check_store(app, scheme, pbx)
    count = sum(len(re.findall(r"\bfunc test\w+\(", read(path))) for path in tests)
    require(count > 0, "No XCTest methods found")
    print(f"{app} {versions[0]} preflight passed. {len(sources)} sources and {count} XCTest methods found.")


if __name__ == "__main__":
    main()
