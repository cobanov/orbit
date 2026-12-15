# /// script
# dependencies = ["pyjwt", "cryptography"]
# ///
"""orbit's App Store setup and page, written to App Store Connect with the API key (no web forms).

  uv run tools/store.py setup          # bundle ID and the iOS and Mac Catalyst App Store profiles (installed locally)
  uv run tools/store.py                # texts, category, age rating, price, territories, review notes
  uv run tools/store.py shots <dir>    # the same, plus the screenshots: iphone-*.png, ipad-*.png (tools/store-shots.sh)
  uv run tools/store.py build          # puts the newest processed build of the version on it
  uv run tools/store.py submit         # sends the version to App Review
Add --mac to any of the last four for the Mac version (Mac Catalyst, same record): its own texts, review notes,
mac-*.png screenshots (tools/mac-shots.sh) and build. The name, subtitle, category and age rating are shared.

The app record itself is created once by hand in App Store Connect: the API can't create apps. App Privacy is a web
form too; the answer is "Data Not Collected". Idempotent: run it again after changing the text below. The review
contact is copied from bucketmark's review details, so it is never written here."""

import base64
import hashlib
import json
import os
import subprocess
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

import jwt

# The API key's IDs come from the environment or ~/.appstoreconnect/orbit.env (ASC_KEY_ID=…, ASC_ISSUER_ID=…).
_local = Path("~/.appstoreconnect/orbit.env").expanduser()
_env = dict(line.split("=", 1) for line in _local.read_text().split("\n") if "=" in line and not line.startswith("#")) if _local.exists() else {}
KEY_ID = os.environ.get("ASC_KEY_ID") or _env.get("ASC_KEY_ID", "").strip()
ISSUER = os.environ.get("ASC_ISSUER_ID") or _env.get("ASC_ISSUER_ID", "").strip()
if not KEY_ID or not ISSUER:
    sys.exit("set ASC_KEY_ID and ASC_ISSUER_ID, or put them in ~/.appstoreconnect/orbit.env")
KEY = Path(f"~/.appstoreconnect/private_keys/AuthKey_{KEY_ID}.p8").expanduser()
TEAM = "6U58AKY6F8"
BUNDLE = "dev.cobanov.orbit"
# Profile name → type. The Mac app is the iOS app built with Mac Catalyst, signed with its own kind of profile.
PROFILES = {"orbit App Store": "IOS_APP_STORE", "orbit Mac App Store": "MAC_CATALYST_APP_STORE"}
MAC = "--mac" in sys.argv
if MAC:
    sys.argv.remove("--mac")
PLATFORM = "MAC_OS" if MAC else "IOS"
KEYCHAIN = Path("~/Library/Keychains/cobanov-signing.keychain-db").expanduser()
BUCKETMARK = "6787063089"  # whose review contact is copied
VERSION = "1.0.0"
SITE = "https://orbit.cobanov.dev"

TEXT = {
    "en-US": {
        "name": "orbit: 3D Model Viewer",
        "subtitle": "GLB & glTF, with animations",
        "keywords": "obj,stl,glb,gltf,animation,rigged,skeleton,blender,mesh,wireframe,preview,inspect,character,asset",
        "promo": "Open a .glb, .gltf, .obj or .stl file and turn it in soft studio light. Rigged models play their animations, "
                 "one clip or several in turn, with speed and loop controls.",
        "description": f"""orbit is a clean, simple viewer for 3D models on iPhone and iPad. Open a .glb, .gltf, .obj or .stl file from Files, Mail, AirDrop or any app's share button, and it appears in soft studio light with a gentle shadow, ready to turn in your hand.

• Turn it in your hand: drag to orbit, pinch to zoom, two fingers to move, double-tap to reset.
• Animations: rigged and animated models play their clips. Pick one, or several to play in turn, scrub through them, change the speed, loop them.
• See how it's made: triangles, vertices, materials, textures, bones, clips and the glTF extensions it uses, plus wireframe and skeleton views.
• Snapshot: save or share a picture of the view, or share the file itself.
• Recent files: every model you open stays a tap away.
• Light and dark: a soft studio backdrop in either theme.
• A sample robot with three animations to try right away.

Private by design: no account, no ads, no tracking. Your files never leave your device.

Supported files
• glTF 2.0 (.glb and self-contained .gltf). Export a GLB to keep textures and animations together.
• Wavefront OBJ geometry (triangles and convex polygon faces, without external MTL files or textures).
• Binary and text STL, interpreted as millimeters with Z up.

orbit is open source under the MIT license.

Privacy Policy: {SITE}/privacy""",
    },
}

# The Mac page says the same in Mac terms: click, scroll, Finder, drag and drop.
MAC_TEXT = {locale: t | {"description": t["description"]
    .replace("on iPhone and iPad. Open a .glb, .gltf, .obj or .stl file from Files, Mail, AirDrop or any app's share button,",
             "on the Mac. Open a .glb, .gltf, .obj or .stl file from the Finder, or drop one on the window,")
    .replace("ready to turn in your hand.", "ready to turn.")
    .replace("• Turn it in your hand: drag to orbit, pinch to zoom, two fingers to move, double-tap to reset.",
             "• Turn it: drag to orbit, scroll or pinch to zoom, Option-drag to move, double-click to reset.")
    .replace("loop them.", "loop them. Space plays and pauses.")
    .replace("stays a tap away.", "stays a click away.")
    .replace("Your files never leave your device.", "Your files never leave your Mac. The same app runs on iPhone and iPad.")}
    for locale, t in TEXT.items()}
REVIEW_NOTES = f"""orbit is a viewer for 3D model files (.glb, self-contained .gltf, OBJ geometry and STL). It has no account, no sign-in, no in-app purchase and makes no network requests.

To try it without your own files: on the home screen, tap "Robot" under Sample. It opens playing an animation; use the bar at the bottom to switch clips (Idle, Walk, Wave), scrub, change the speed and loop. Drag to orbit, pinch to zoom, drag with two fingers to move, double-tap to reset. The (i) button shows file and geometry details; the ⋯ menu has Reset View, Auto-Rotate, Wireframe, Show Skeleton, Snapshot and Share File.

To open your own file: tap Open Model and pick a .glb, .gltf, .obj or .stl in Files, or share one to orbit from another app. Public sample files: https://github.com/KhronosGroup/glTF-Sample-Assets (for example Models/DamagedHelmet/glTF-Binary/DamagedHelmet.glb).

The sample robot was made by the developer. glTF models are loaded with the open-source GLTFKit2 library (MIT License). Support: {SITE}/support"""

MAC_REVIEW_NOTES = f"""orbit is a viewer for 3D model files (.glb, self-contained .gltf, OBJ geometry and STL). It has no account, no sign-in, no in-app purchase and makes no network requests. The Mac app is the iPhone and iPad app built with Mac Catalyst.
To try it without your own files: in the window, click "Robot" under Sample. It opens playing an animation; use the bar at the bottom to pick clips (Idle, Walk, Wave; several can play in turn), scrub, change the speed and loop; Space plays and pauses. Drag to orbit, scroll or pinch to zoom, Option-drag to move, double-click to reset. The (i) button shows file and geometry details; the ⋯ menu has Reset View, Auto-Rotate, Wireframe, Show Skeleton, Snapshot and Share File.
To open your own file: File > Open… (⌘O), drop a .glb, .gltf, .obj or .stl on the window, or open one with orbit from the Finder. Public sample files: https://github.com/KhronosGroup/glTF-Sample-Assets (for example Models/DamagedHelmet/glTF-Binary/DamagedHelmet.glb).
The sample robot was made by the developer. glTF models are loaded with the open-source GLTFKit2 library (MIT License). Support: {SITE}/support"""
AGE = dict.fromkeys(("alcoholTobaccoOrDrugUseOrReferences", "contests", "gamblingSimulated", "gunsOrOtherWeapons",
                     "medicalOrTreatmentInformation", "profanityOrCrudeHumor", "sexualContentGraphicAndNudity",
                     "sexualContentOrNudity", "horrorOrFearThemes", "matureOrSuggestiveThemes", "violenceCartoonOrFantasy",
                     "violenceRealisticProlongedGraphicOrSadistic", "violenceRealistic"), "NONE") | dict.fromkeys(
    ("gambling", "healthOrWellnessTopics", "lootBox", "messagingAndChat", "parentalControls", "ageAssurance",
     "socialMedia", "unrestrictedWebAccess", "userGeneratedContent", "advertising"), False)

# Screenshot sets: the file prefix → App Store Connect's display type. 6.9" iPhone and 13" iPad cover every size;
# the Mac takes 2880x1800.
SHOT_SETS = {"mac": "APP_DESKTOP"} if MAC else {"iphone": "APP_IPHONE_67", "ipad": "APP_IPAD_PRO_3GEN_129"}


def api(method, path, body=None, data=None, url=None, ok404=False):
    token = jwt.encode({"iss": ISSUER, "iat": int(time.time()), "exp": int(time.time()) + 1100,
                        "aud": "appstoreconnect-v1"}, KEY.read_text(), algorithm="ES256", headers={"kid": KEY_ID})
    headers = {} if url else {"Authorization": "Bearer " + token, "Content-Type": "application/json"}
    req = urllib.request.Request(url or "https://api.appstoreconnect.apple.com" + path, method=method, headers=headers,
                                 data=data if data is not None else json.dumps(body).encode() if body else None)
    try:
        with urllib.request.urlopen(req) as r:
            out = r.read()
            return json.loads(out) if out and not url else {}
    except urllib.error.HTTPError as e:
        if ok404 and e.code == 404:
            return None
        sys.exit(f"{method} {path or url}: {e.code} {e.read().decode()[:1500]}")


def q(value):
    return urllib.parse.quote(value)


def first(path):
    data = api("GET", path)["data"]
    return data[0] if isinstance(data, list) else data


def patch(kind, id_, attrs=None, rels=None):
    data = {"type": kind, "id": id_}
    if attrs:
        data["attributes"] = attrs
    if rels:
        data["relationships"] = rels
    api("PATCH", f"/v1/{kind}/{id_}", {"data": data})


# Signing

def setup():
    bundles = api("GET", f"/v1/bundleIds?filter[identifier]={BUNDLE}")["data"]
    bundle = next((b for b in bundles if b["attributes"]["identifier"] == BUNDLE), None)
    if not bundle:
        bundle = api("POST", "/v1/bundleIds", {"data": {"type": "bundleIds", "attributes": {
            "identifier": BUNDLE, "name": "orbit", "platform": "IOS", "seedId": TEAM}}})["data"]
        print(f"bundle ID {BUNDLE}: registered ({bundle['id']})")
    else:
        print(f"bundle ID {BUNDLE}: already registered ({bundle['id']})")

    # The Apple Distribution certificate whose private key is in the signing keychain.
    pem = subprocess.run(["security", "find-certificate", "-a", "-c", "Apple Distribution", "-Z", str(KEYCHAIN)],
                         capture_output=True, text=True).stdout
    local = {line.split()[-1].lower() for line in pem.splitlines() if line.startswith("SHA-1 hash:")}
    certs = api("GET", "/v1/certificates?filter[certificateType]=DISTRIBUTION,IOS_DISTRIBUTION&limit=50")["data"]
    mine = [c for c in certs
            if hashlib.sha1(base64.b64decode(c["attributes"]["certificateContent"])).hexdigest() in local]
    if not mine:
        sys.exit(f"no distribution certificate in App Store Connect matches {KEYCHAIN}")

    for name, kind in PROFILES.items():
        profiles = api("GET", f"/v1/profiles?filter[name]={q(name)}")["data"]
        profile = next((p for p in profiles if p["attributes"]["profileState"] == "ACTIVE"), None)
        if not profile:
            profile = api("POST", "/v1/profiles", {"data": {"type": "profiles", "attributes": {
                "name": name, "profileType": kind}, "relationships": {
                "bundleId": {"data": {"type": "bundleIds", "id": bundle["id"]}},
                "certificates": {"data": [{"type": "certificates", "id": c["id"]} for c in mine]}}}})["data"]
            print(f"profile '{name}': created ({profile['id']})")
        else:
            print(f"profile '{name}': already there ({profile['id']})")
        content = base64.b64decode(profile["attributes"]["profileContent"])
        suffix = "provisionprofile" if kind.startswith("MAC") else "mobileprovision"
        for folder in ("~/Library/MobileDevice/Provisioning Profiles", "~/Library/Developer/Xcode/UserData/Provisioning Profiles"):
            path = Path(folder).expanduser() / f"{profile['attributes']['uuid']}.{suffix}"
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(content)
        print(f"profile installed: {profile['attributes']['uuid']}")


# The App Store page

def app_id():
    apps = api("GET", f"/v1/apps?filter[bundleId]={BUNDLE}")["data"]
    if not apps:
        sys.exit(f"no app record for {BUNDLE} yet: create it in App Store Connect (Apps → + → New App)")
    return apps[0]["id"]


def version(app):
    """The platform's version still being prepared; the Mac's is added to the record the first time."""
    found = api("GET", f"/v1/apps/{app}/appStoreVersions?filter[platform]={PLATFORM}"
                       "&filter[appStoreState]=PREPARE_FOR_SUBMISSION,DEVELOPER_REJECTED,REJECTED,METADATA_REJECTED")["data"]
    if found:
        return found[0]
    v = api("POST", "/v1/appStoreVersions", {"data": {"type": "appStoreVersions", "attributes": {
        "platform": PLATFORM, "versionString": VERSION}, "relationships": {"app": {"data": {"type": "apps", "id": app}}}}})["data"]
    print(f"{PLATFORM} version {VERSION}: added")
    return v


def upsert_locale(list_path, kind, parent_kind, parent_id, locale, attrs):
    existing = {l["attributes"]["locale"]: l["id"] for l in api("GET", list_path)["data"]}
    if locale in existing:
        patch(kind, existing[locale], attrs)
        return existing[locale]
    rel = parent_kind[0].lower() + parent_kind[1:-1]  # appInfos → appInfo, appStoreVersions → appStoreVersion
    return api("POST", f"/v1/{kind}", {"data": {"type": kind, "attributes": {"locale": locale} | attrs, "relationships": {
        rel: {"data": {"type": parent_kind, "id": parent_id}}}}})["data"]["id"]


def listing(app):
    texts = MAC_TEXT if MAC else TEXT
    for locale, t in texts.items():
        for field, limit in (("name", 30), ("subtitle", 30), ("keywords", 100), ("promo", 170), ("description", 4000)):
            assert len(t[field]) <= limit, f"{locale} {field}: {len(t[field])} > {limit}"
    v = version(app)
    patch("appStoreVersions", v["id"], {"versionString": VERSION, "copyright": f"{time.gmtime().tm_year} Mert Çobanoğlu",
                                        "releaseType": "AFTER_APPROVAL"})
    info = next(i for i in api("GET", f"/v1/apps/{app}/appInfos")["data"]
                if i["attributes"].get("appStoreState") != "READY_FOR_SALE")
    for locale, t in texts.items():
        upsert_locale(f"/v1/appInfos/{info['id']}/appInfoLocalizations", "appInfoLocalizations", "appInfos", info["id"],
                      locale, {"name": t["name"], "subtitle": t["subtitle"], "privacyPolicyUrl": f"{SITE}/privacy"})
        upsert_locale(f"/v1/appStoreVersions/{v['id']}/appStoreVersionLocalizations", "appStoreVersionLocalizations",
                      "appStoreVersions", v["id"], locale,
                      {"description": t["description"], "keywords": t["keywords"], "promotionalText": t["promo"],
                       "supportUrl": f"{SITE}/support", "marketingUrl": SITE})
        print(f"{locale}: name, subtitle, description, keywords, links")
    patch("appInfos", info["id"], rels={
        "primaryCategory": {"data": {"type": "appCategories", "id": "GRAPHICS_AND_DESIGN"}},
        "secondaryCategory": {"data": {"type": "appCategories", "id": "UTILITIES"}}})
    age = first(f"/v1/appInfos/{info['id']}/ageRatingDeclaration")
    patch("ageRatingDeclarations", age["id"], AGE)
    patch("apps", app, {"contentRightsDeclaration": "DOES_NOT_USE_THIRD_PARTY_CONTENT"})
    print("category (Graphics & Design, Utilities), age rating, content rights: done")
    review(v["id"])
    return v["id"]


def review(version_id):
    theirs = first(f"/v1/apps/{BUCKETMARK}/appStoreVersions?filter[platform]=IOS&limit=1")
    contact = first(f"/v1/appStoreVersions/{theirs['id']}/appStoreReviewDetail")["attributes"]
    attrs = {k: contact[k] for k in ("contactFirstName", "contactLastName", "contactPhone", "contactEmail")}
    attrs |= {"demoAccountRequired": False, "notes": MAC_REVIEW_NOTES if MAC else REVIEW_NOTES}
    mine = api("GET", f"/v1/appStoreVersions/{version_id}/appStoreReviewDetail", ok404=True)
    if mine and mine.get("data"):
        patch("appStoreReviewDetails", mine["data"]["id"], attrs)
    else:
        api("POST", "/v1/appStoreReviewDetails", {"data": {"type": "appStoreReviewDetails", "attributes": attrs,
            "relationships": {"appStoreVersion": {"data": {"type": "appStoreVersions", "id": version_id}}}}})
    print("review details: done")


def price_and_territories(app):
    if not (api("GET", f"/v1/apps/{app}/appPriceSchedule?include=manualPrices", ok404=True) or {}).get("included"):
        free = next(p for p in api("GET", f"/v1/apps/{app}/appPricePoints?filter[territory]=USA&limit=200")["data"]
                    if p["attributes"]["customerPrice"] in ("0", "0.0", "0.00"))
        api("POST", "/v1/appPriceSchedules", {"data": {"type": "appPriceSchedules", "relationships": {
            "app": {"data": {"type": "apps", "id": app}},
            "baseTerritory": {"data": {"type": "territories", "id": "USA"}},
            "manualPrices": {"data": [{"type": "appPrices", "id": "${free}"}]}}},
            "included": [{"type": "appPrices", "id": "${free}", "attributes": {"startDate": None}, "relationships": {
                "appPricePoint": {"data": {"type": "appPricePoints", "id": free["id"]}}}}]})
    print("price: free")
    if api("GET", f"/v1/apps/{app}/appAvailabilityV2", ok404=True):
        print("territories: already set")
        return
    territories = [t["id"] for t in api("GET", "/v1/territories?limit=200")["data"]]
    included = [{"type": "territoryAvailabilities", "id": f"${{{t}}}", "attributes": {"available": True},
                 "relationships": {"territory": {"data": {"type": "territories", "id": t}}}} for t in territories]
    api("POST", "/v2/appAvailabilities", {"data": {"type": "appAvailabilities", "attributes": {"availableInNewTerritories": True},
        "relationships": {"app": {"data": {"type": "apps", "id": app}}, "territoryAvailabilities": {
            "data": [{"type": "territoryAvailabilities", "id": i["id"]} for i in included]}}}, "included": included})
    print(f"territories: all {len(territories)}")


def shots(version_id, folder):
    for loc in api("GET", f"/v1/appStoreVersions/{version_id}/appStoreVersionLocalizations")["data"]:
        sets = {s["attributes"]["screenshotDisplayType"]: s["id"]
                for s in api("GET", f"/v1/appStoreVersionLocalizations/{loc['id']}/appScreenshotSets")["data"]}
        for prefix, kind in SHOT_SETS.items():
            files = sorted(Path(folder).glob(f"{prefix}-*.png"))
            if not files:
                continue
            set_id = sets.get(kind) or api("POST", "/v1/appScreenshotSets", {"data": {"type": "appScreenshotSets", "attributes": {
                "screenshotDisplayType": kind}, "relationships": {"appStoreVersionLocalization": {"data": {
                    "type": "appStoreVersionLocalizations", "id": loc["id"]}}}}})["data"]["id"]
            for old in api("GET", f"/v1/appScreenshotSets/{set_id}/appScreenshots")["data"]:
                api("DELETE", f"/v1/appScreenshots/{old['id']}")
            for f in files:
                data = f.read_bytes()
                shot = api("POST", "/v1/appScreenshots", {"data": {"type": "appScreenshots", "attributes": {
                    "fileName": f.name, "fileSize": len(data)}, "relationships": {"appScreenshotSet": {"data": {
                        "type": "appScreenshotSets", "id": set_id}}}}})["data"]
                for op in shot["attributes"]["uploadOperations"]:
                    req = urllib.request.Request(op["url"], method=op["method"], data=data[op["offset"]:op["offset"] + op["length"]],
                                                 headers={h["name"]: h["value"] for h in op["requestHeaders"]})
                    urllib.request.urlopen(req).read()
                patch("appScreenshots", shot["id"], {"uploaded": True, "sourceFileChecksum": hashlib.md5(data).hexdigest()})
            print(f"{loc['attributes']['locale']} {kind}: {len(files)} screenshots")


def attach_build(app, version_id):
    builds = api("GET", f"/v1/builds?filter[app]={app}&filter[preReleaseVersion.version]={VERSION}"
                        f"&filter[preReleaseVersion.platform]={PLATFORM}&filter[processingState]=VALID&sort=-uploadedDate&limit=1")["data"]
    if not builds:
        sys.exit(f"no processed {PLATFORM} {VERSION} build yet")
    b = builds[0]
    api("PATCH", f"/v1/appStoreVersions/{version_id}/relationships/build", {"data": {"type": "builds", "id": b["id"]}})
    print(f"build {b['attributes']['version']} is on {PLATFORM} version {VERSION}")


def submit(app, version_id):
    open_ones = api("GET", f"/v1/reviewSubmissions?filter[app]={app}&filter[platform]={PLATFORM}"
                           "&filter[state]=READY_FOR_REVIEW,UNRESOLVED_ISSUES")["data"]
    sub = open_ones[0]["id"] if open_ones else api("POST", "/v1/reviewSubmissions", {"data": {
        "type": "reviewSubmissions", "attributes": {"platform": PLATFORM},
        "relationships": {"app": {"data": {"type": "apps", "id": app}}}}})["data"]["id"]
    items = api("GET", f"/v1/reviewSubmissions/{sub}/items?include=appStoreVersion")["data"]
    if not any(i["relationships"]["appStoreVersion"]["data"] and i["relationships"]["appStoreVersion"]["data"]["id"] == version_id
               for i in items):
        api("POST", "/v1/reviewSubmissionItems", {"data": {"type": "reviewSubmissionItems", "relationships": {
            "reviewSubmission": {"data": {"type": "reviewSubmissions", "id": sub}},
            "appStoreVersion": {"data": {"type": "appStoreVersions", "id": version_id}}}}})
    patch("reviewSubmissions", sub, {"submitted": True})
    print(f"{PLATFORM} version {VERSION} sent to App Review (submission {sub})")


if __name__ == "__main__":
    command = sys.argv[1] if len(sys.argv) > 1 else ""
    if command == "setup":
        setup()
        sys.exit()
    app = app_id()
    if command == "build":
        attach_build(app, version(app)["id"])
    elif command == "submit":
        submit(app, version(app)["id"])
    else:
        vid = listing(app)
        price_and_territories(app)
        if command == "shots":
            shots(vid, sys.argv[2])
