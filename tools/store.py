# /// script
# dependencies = ["pyjwt", "cryptography", "pillow"]
# ///
"""orbit's App Store setup and page, written to App Store Connect with the API key (no web forms).

  uv run tools/store.py setup          # bundle ID and the iOS and Mac Catalyst App Store profiles (installed locally)
  uv run tools/store.py listing        # texts, category, age rating, price, territories, review notes
  uv run tools/store.py shots <dir>    # only update screenshots: iphone-*.png, ipad-*.png (tools/store-shots.sh)
  uv run tools/store.py build          # puts the newest processed build of the version on it
  uv run tools/store.py submit         # sends the version to App Review
Add --mac to any of the last four for the Mac version (Mac Catalyst, same record): its own texts, review notes,
mac-*.png screenshots (tools/mac-shots.sh) and build. The name, subtitle, category and age rating are shared.

The app record itself is created once by hand in App Store Connect: the API can't create apps. App Privacy is a web
form too; the answer is "Data Not Collected". Idempotent: run it again after changing the text below. Set the Orbit review contact in App Store Connect before updating review notes."""

import argparse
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
VERSION = "1.1.5"
SITE = "https://orbit.cobanov.dev"

TEXT = {
    "en-US": {
        "name": "orbit: 3D Model Viewer",
        "whatsNew": "Open Draco-compressed GLB and glTF models, plus standalone .drc meshes and colored point clouds. All decoding happens locally, even offline.",
        "subtitle": "Meshes, scans and animations",
        "keywords": "obj,mtl,stl,glb,gltf,zip,ply,fbx,usdz,3mf,step,iges,wireframe,cad,draco,drc,point cloud,print",
        "promo": "Open a model, inspect its textures and scrub through its animations. Try all eight sample models offline.",
        "description": f"""Open a 3D file from Files, Mail or AirDrop. Select the model and its textures together, or open a ZIP to keep the folders intact.

Drag to orbit and pinch to zoom. Switch between Material, Clay and Wireframe to inspect a mesh. Pause an animation, scrub through it or play several clips in sequence.

Explore eight included models. Unfold the solar panels on Satellite, inspect the printed faceplate on Pulse, or look at Caldera as a cloud of colored points.

Orbit opens Draco-compressed GLB and glTF models, including textures and animations. Open a standalone DRC file to inspect a mesh or a point cloud.

Orbit previews GLB, glTF, OBJ with MTL, STL, USDZ, 3MF, PLY, compatible FBX, STEP and IGES files. CAD surfaces are converted to triangles for viewing. On compatible iPhones and iPads, open a USDZ directly to see it in your surroundings.

Models open locally. Use Settings to clear your recent files. No account, ads or in-app purchases.

For noncommercial use under PolyForm Noncommercial 1.0.0.
License and credits at {SITE}/license
Privacy policy at {SITE}/privacy""",
    },
}
MAC_TEXT = {locale: t | {"description": t["description"]
    .replace("Files, Mail or AirDrop", "Finder, Mail or AirDrop")
    .replace("pinch to zoom", "scroll to zoom")
    .replace(" On compatible iPhones and iPads, open a USDZ directly to see it in your surroundings.", "")}
    for locale, t in TEXT.items()}
COMMON_REVIEW = """Orbit is an offline 3D file viewer. No account, special hardware, subscription or purchase is needed. All eight original samples are included in the app.

1. Under Sample models, open Satellite. Use the clip menu to select Deploy or Track, then pause and scrub. Open Turbine and switch to Clay or Wireframe. Info shows geometry details.
2. Open Pulse to try a ZIP containing OBJ, MTL and two PNG textures. Gearset shows a multi-part 3MF, Caldera a colored PLY point cloud, Helix an STL and Lumen a USDZ.
3. Open Model accepts local files. For assets with dependencies, select the files together or open a ZIP. STEP and IGES are triangulated locally. The extended readers use bundled WebKit content. No model is sent to a server.
4. Settings includes theme, Clear Recents, developer links, privacy and license details. Use Snapshot in the viewer to share an image. This build adds offline support for Draco-compressed GLB and glTF files and standalone .drc meshes and point clouds."""
REVIEW_NOTES = COMMON_REVIEW + """
5. Rotate an iPad to see the gallery rearrange. On a compatible physical device, open Lumen and choose View in AR. Quick Look uses the camera for this optional feature. Tap Done above the preview to return to Lumen. You can open AR again without reopening the model."""
MAC_REVIEW_NOTES = COMMON_REVIEW + """
5. Resize the window to see the gallery rearrange. Use File > Open or drag a model from Finder. The sandbox client entitlement allows the WebKit process to start. The embedded viewer loads its code and model data locally."""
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
    if not KEY_ID or not ISSUER:
        sys.exit("Missing App Store Connect credentials")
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
        if found[0]["attributes"]["versionString"] != VERSION:
            raise SystemExit("A different App Store version is being prepared. Leaving it unchanged.")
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
        for field, limit in (("name", 30), ("subtitle", 30), ("keywords", 100), ("promo", 170), ("description", 4000), ("whatsNew", 4000)):
            assert len(t[field]) <= limit, f"{locale} {field}: {len(t[field])} > {limit}"
    v = version(app)
    # The first App Store release has no What's New field.
    history = api("GET", f"/v1/apps/{app}/appStoreVersions?filter[platform]={PLATFORM}&limit=200")["data"]
    published_states = {"READY_FOR_SALE", "REPLACED_WITH_NEW_VERSION",
                        "DEVELOPER_REMOVED_FROM_SALE", "REMOVED_FROM_SALE"}
    is_update = any(i["id"] != v["id"] and i["attributes"]["appStoreState"] in published_states
                    for i in history)
    patch("appStoreVersions", v["id"], {"versionString": VERSION, "copyright": f"{time.gmtime().tm_year} Mert Cobanov",
                                        "releaseType": "AFTER_APPROVAL"})
    info = next(i for i in api("GET", f"/v1/apps/{app}/appInfos")["data"]
                if i["attributes"].get("appStoreState") != "READY_FOR_SALE")
    for locale, t in texts.items():
        upsert_locale(f"/v1/appInfos/{info['id']}/appInfoLocalizations", "appInfoLocalizations", "appInfos", info["id"],
                      locale, {"name": t["name"], "subtitle": t["subtitle"], "privacyPolicyUrl": f"{SITE}/privacy"})
        upsert_locale(f"/v1/appStoreVersions/{v['id']}/appStoreVersionLocalizations", "appStoreVersionLocalizations",
                      "appStoreVersions", v["id"], locale,
                      {"description": t["description"], "keywords": t["keywords"], "promotionalText": t["promo"],
                       **({"whatsNew": t["whatsNew"]} if is_update else {}),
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
    mine = api("GET", f"/v1/appStoreVersions/{version_id}/appStoreReviewDetail", ok404=True)
    detail = (mine or {}).get("data")
    fields = ("contactFirstName", "contactLastName", "contactPhone", "contactEmail")
    if not detail or not all(detail["attributes"].get(k) for k in fields):
        sys.exit("Set the Orbit review contact in App Store Connect first.")
    patch("appStoreReviewDetails", detail["id"],
          {"demoAccountRequired": False, "notes": MAC_REVIEW_NOTES if MAC else REVIEW_NOTES})
    print("review notes updated")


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


def replace_shots(set_id, images):
    path = f"/v1/appScreenshotSets/{set_id}"
    old = api("GET", path + "/appScreenshots")["data"]
    ready = {row["attributes"].get("sourceFileChecksum"): row["id"] for row in old
             if row["attributes"]["assetDeliveryState"]["state"] == "COMPLETE"}
    if len(old) + len(images.keys() - ready.keys()) > 10:
        sys.exit("Insufficient free slots to verify replacements. Existing images kept.")
    for digest, (name, data) in images.items():
        if digest in ready:
            continue
        shot = api("POST", "/v1/appScreenshots", {"data": {"type": "appScreenshots", "attributes": {
            "fileName": name, "fileSize": len(data)}, "relationships": {"appScreenshotSet": {"data": {
                "type": "appScreenshotSets", "id": set_id}}}}})["data"]
        for op in shot["attributes"]["uploadOperations"]:
            req = urllib.request.Request(op["url"], method=op["method"],
                                         data=data[op["offset"]:op["offset"] + op["length"]],
                                         headers={h["name"]: h["value"] for h in op["requestHeaders"]})
            with urllib.request.urlopen(req, timeout=90) as response:
                response.read()
        patch("appScreenshots", shot["id"], {"uploaded": True, "sourceFileChecksum": digest})
        ready[digest] = shot["id"]

    ids = [ready[digest] for digest in images]
    for _ in range(60):
        rows = api("GET", path + "/appScreenshots")["data"]
        complete = {row["id"]: row["attributes"].get("sourceFileChecksum") for row in rows
                    if row["attributes"]["assetDeliveryState"]["state"] == "COMPLETE"}
        if all(complete.get(ready[digest]) == digest for digest in images):
            break
        time.sleep(3)
    else:
        sys.exit("Replacement images did not finish processing. Existing images kept.")
    for row in old:
        if row["id"] not in ids:
            api("DELETE", "/v1/appScreenshots/" + row["id"])
    api("PATCH", path + "/relationships/appScreenshots",
        {"data": [{"type": "appScreenshots", "id": shot_id} for shot_id in ids]})
    if [row["id"] for row in api("GET", path + "/appScreenshots")["data"]] != ids:
        sys.exit("Check screenshot order in App Store Connect.")


def shots(version_id, folder):
    from PIL import Image
    sizes = {"iphone": (1320, 2868), "ipad": (2064, 2752), "mac": (2880, 1800)}
    plans = []
    for loc in api("GET", f"/v1/appStoreVersions/{version_id}/appStoreVersionLocalizations")["data"]:
        locale = loc["attributes"]["locale"]
        source = Path(folder) / locale
        if locale == "en-US" and not source.is_dir():
            source = Path(folder)
        for prefix, kind in SHOT_SETS.items():
            images = {}
            for file in sorted(source.glob(f"{prefix}-*.png")):
                with Image.open(file) as image:
                    if image.format != "PNG" or image.size != sizes[prefix]:
                        sys.exit(f"Unexpected screenshot format or dimensions: {file.name}")
                    image.load()
                data = file.read_bytes()
                digest = hashlib.md5(data).hexdigest()
                if digest in images:
                    sys.exit(f"Duplicate screenshot: {file.name}")
                images[digest] = (file.name, data)
            if images:
                plans.append((loc["id"], kind, images))
    if not plans:
        sys.exit("No matching PNG screenshots found.")
    for loc_id, kind, images in plans:
        sets = {s["attributes"]["screenshotDisplayType"]: s["id"]
                for s in api("GET", f"/v1/appStoreVersionLocalizations/{loc_id}/appScreenshotSets")["data"]}
        set_id = sets.get(kind) or api("POST", "/v1/appScreenshotSets", {"data": {
            "type": "appScreenshotSets", "attributes": {"screenshotDisplayType": kind},
            "relationships": {"appStoreVersionLocalization": {"data": {
                "type": "appStoreVersionLocalizations", "id": loc_id}}}}})["data"]["id"]
        replace_shots(set_id, images)
        print(f"{kind}: {len(images)} screenshots verified")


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


def main(argv):
    parser = argparse.ArgumentParser(description="Manage Orbit in App Store Connect")
    commands = parser.add_subparsers(dest="command", required=True)
    for name in ("setup", "listing", "build", "submit"):
        commands.add_parser(name)
    commands.add_parser("shots").add_argument("folder", type=Path)
    args = parser.parse_args(argv)
    if args.command == "setup":
        return setup()
    app = app_id()
    if args.command == "build":
        attach_build(app, version(app)["id"])
    elif args.command == "submit":
        submit(app, version(app)["id"])
    elif args.command == "shots":
        shots(version(app)["id"], args.folder)
    elif args.command == "listing":
        listing(app)
        price_and_territories(app)


if __name__ == "__main__":
    main(sys.argv[1:])
