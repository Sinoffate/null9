"""Make the F-Droid list for test versions from what is published. See docs/decisions/0031.

  python3 -I release/fdroid_list.py SITE

SITE becomes the website that GitHub Pages serves. Needs gh, minisign, apksigner, keytool and
aapt. The key comes from the variables TEST_FDROID_KEY and TEST_FDROID_PASSWORD.
"""

import base64
import hashlib
import html
import json
import re
import shutil
import sys
import tempfile
import time
import zipfile
from datetime import datetime
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))

import sign  # noqa: E402
import test_builds  # noqa: E402

PACKAGE = "io.github.sinoffate.null9"
# F-Droid keeps this address, so it can't change without everyone adding the list again.
ADDRESS = "https://sinoffate.github.io/null9/fdroid/repo"
REPO_PATH = "fdroid/repo"
# F-Droid reads the list every 4 hours, and several versions can come out meanwhile. An app
# that the older list names should still be there. GitHub Pages holds at most 1 GB.
KEEP = 3
FINGERPRINT = "release/fdroid-test.sha256"
NAME = "Null9 test versions"
WARNING = (
    "These come out after every change and have faults. They are less protected than stable "
    "versions: whoever took over Null9's GitHub account could send you a harmful one."
)
# The format of the list, which F-Droid calls index version 2.
FORMAT = 20002


def wanted_fingerprint():
    text = test_builds.read(FINGERPRINT).strip()
    if not re.fullmatch(r"[0-9a-f]{64}", text):
        raise sign.Refused(f"{FINGERPRINT} is not a SHA-256 fingerprint in small letters.")
    return text


def signed_file(folder, tag):
    """What the signed list of a release says about its Android app."""
    key = test_builds.ROOT / "app/release-keys/test.pub"
    sign.run("minisign", "-V", "-q", "-p", key, "-m", folder / sign.LIST, "-x", folder / sign.SIGNATURE)
    listed = json.loads((folder / sign.LIST).read_text(encoding="utf-8"))
    # Otherwise an older release could pass for this one.
    if listed["version"] != tag:
        raise sign.Refused(f"The signed list of {tag} is for another version.")
    (found,) = [file for file in listed["files"] if file["name"] == sign.ANDROID]
    return found["sha256"], found["size"]


def fetch(release, folder):
    """Download the app of a release, and refuse it unless the test key signed for it."""
    tag = release["tag_name"]
    here = folder / tag
    here.mkdir()
    for name in (sign.LIST, sign.SIGNATURE, sign.ANDROID):
        sign.run("gh", "release", "download", tag, "-R", sign.REPO, "-D", here, "-p", name)
    file = here / sign.ANDROID
    if (sign.digest(file), file.stat().st_size) != signed_file(here, tag):
        raise sign.Refused(f"The Android app of {tag} is not the one that was signed.")
    return file


def certificates(file, *extra):
    shown = sign.run("apksigner", "verify", "--print-certs", *extra, file)
    return sorted(set(re.findall(r"certificate SHA-256 digest: ([0-9a-f]{64})", shown)))


def manifest(file, tag):
    """What F-Droid needs to know of an app before it downloads it."""
    shown = sign.run("aapt", "dump", "badging", file)

    def one(pattern):
        found = re.search(pattern, shown, re.MULTILINE)
        if not found:
            raise sign.Refused(f"The Android app of {tag} does not say {pattern}.")
        return found[1]

    def every(kind):
        return re.findall(rf"^\s*{kind}: name='([^']+)'(?: maxSdkVersion='(\d+)')?", shown, re.MULTILINE)

    def permissions(kind):
        return [{"name": name, **({"maxSdkVersion": int(most)} if most else {})}
                for name, most in every(kind)]

    if one(r"^package: name='([^']+)'") != PACKAGE or one(r" versionName='([^']+)'") != tag:
        raise sign.Refused(f"The Android app of {tag} has another name or version.")
    # aapt guesses features from permissions. Android itself doesn't demand those.
    implied = {name for name, _ in every("uses-implied-feature")}
    return {
        "versionName": tag,
        "versionCode": int(one(r" versionCode='(\d+)'")),
        "usesSdk": {
            "minSdkVersion": int(one(r"^sdkVersion:'(\d+)'")),
            "targetSdkVersion": int(one(r"^targetSdkVersion:'(\d+)'")),
        },
        "signer": {"sha256": certificates(file)},
        "usesPermission": permissions("uses-permission"),
        "usesPermissionSdk23": permissions("uses-permission-sdk-23"),
        "nativecode": re.findall(r"'([^']+)'", one(r"^native-code: (.*)$")),
        "features": [{"name": name} for name, _ in every("uses-feature") if name not in implied],
    }


def milliseconds(release):
    return int(datetime.fromisoformat(release["published_at"].replace("Z", "+00:00")).timestamp() * 1000)


def about(repo, name):
    file = repo / name
    return {"name": f"/{name}", "sha256": sign.digest(file), "size": file.stat().st_size}


def write_index(repo, releases, folder, now):
    versions = {}
    for release in releases:
        tag = release["tag_name"]
        name = f"null9-{tag}.apk"
        shutil.copyfile(fetch(release, folder), repo / name)
        file = about(repo, name)
        versions[file["sha256"]] = {
            "added": milliseconds(release), "file": file, "manifest": manifest(repo / name, tag),
            "whatsNew": {"en-US": f"Changes: https://github.com/{sign.REPO}/releases/tag/{tag}"},
        }
    newest = next(iter(versions.values()))
    shutil.copyfile(test_builds.ROOT / "app/icon/null9-1024.png", repo / "icon.png")
    icon = {"en-US": about(repo, "icon.png")}
    page = f"https://github.com/{sign.REPO}"
    index = {
        "repo": {
            "name": {"en-US": NAME}, "description": {"en-US": WARNING}, "icon": icon,
            "address": ADDRESS, "timestamp": now,
        },
        "packages": {PACKAGE: {
            "metadata": {
                # The name that the app has on the phone. With another one, Android 14 and newer
                # refuse what the person just allowed, and F-Droid asks a second time.
                "name": {"en-US": "Null9"},
                "summary": {"en-US": "Test versions of voice, screen sharing and text chat"},
                "description": {"en-US": WARNING},
                "added": min(version["added"] for version in versions.values()),
                "lastUpdated": newest["added"],
                "webSite": page, "sourceCode": page, "issueTracker": f"{page}/issues",
                "changelog": f"{page}/releases", "authorName": "nullHybrid", "icon": icon,
                "preferredSigner": newest["manifest"]["signer"]["sha256"][0],
                "categories": [],
            },
            "versions": versions,
        }},
    }
    write_json(repo / "index-v2.json", index)
    write_json(repo / "entry.json", {
        "timestamp": now, "version": FORMAT,
        "index": {**about(repo, "index-v2.json"), "numPackages": 1},
    })


def write_json(file, value):
    file.write_text(json.dumps(value, indent=1) + "\n", encoding="utf-8", newline="\n")


def sign_entry(repo, keys):
    """Sign as F-Droid's own tool does: a JAR with only the entry, which names the index's hash."""
    keystore = keys / "fdroid.p12"
    keystore.write_bytes(base64.b64decode(test_builds.from_secret("TEST_FDROID_KEY")))
    test_builds.from_secret("TEST_FDROID_PASSWORD")
    with zipfile.ZipFile(repo / "entry.jar", "w", zipfile.ZIP_DEFLATED) as jar:
        jar.write(repo / "entry.json", "entry.json")
    sign.run(
        "apksigner", "sign", "--min-sdk-version", "23", "--max-sdk-version", "24",
        "--v1-signing-enabled", "true", "--v2-signing-enabled", "false",
        "--v3-signing-enabled", "false", "--v4-signing-enabled", "false",
        "--ks", keystore, "--ks-key-alias", "null9", "--ks-pass", "env:TEST_FDROID_PASSWORD",
        repo / "entry.jar",
    )


def check(repo, folder, tags, fingerprint):
    """Follow the list as a phone does, from the fingerprint in the guide down to each app."""
    jar = repo / "entry.jar"
    if certificates(jar, "--min-sdk-version", "24", "--max-sdk-version", "24") != [fingerprint]:
        raise sign.Refused(f"The key in GitHub is not the one in {FINGERPRINT}.")
    with zipfile.ZipFile(jar) as opened:
        entry = json.loads(opened.read("entry.json"))

    def read(said):
        content = (repo / said["name"].removeprefix("/")).read_bytes()
        if (hashlib.sha256(content).hexdigest(), len(content)) != (said["sha256"], said["size"]):
            raise sign.Refused(f"{said['name']} is not the file that the list names.")
        return content

    index = json.loads(read(entry["index"]))
    versions = index["packages"][PACKAGE]["versions"].values()
    if [version["manifest"]["versionName"] for version in versions] != tags:
        raise sign.Refused("The list does not have the versions that it should.")
    for version in versions:
        read(version["file"])
        tag = version["manifest"]["versionName"]
        if (version["file"]["sha256"], version["file"]["size"]) != signed_file(folder / tag, tag):
            raise sign.Refused(f"The list has another Android app than the release {tag}.")


def page(fingerprint):
    """For a phone whose camera opened the picture code in the browser."""
    address = f"{ADDRESS}?fingerprint={fingerprint.upper()}"
    link = address.replace("https://", "fdroidrepos://", 1)
    groups = " ".join(re.findall("....", fingerprint.upper()))
    guide = f"https://github.com/{sign.REPO}/blob/main/docs/installing.md#test-versions-through-f-droid"
    return f"""<!DOCTYPE html>
<html lang="en">
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="referrer" content="no-referrer">
<title>{NAME}</title>
<style>
body {{ font: 1.1rem/1.5 system-ui, sans-serif; max-width: 36rem; margin: 2rem auto; padding: 0 1rem; color-scheme: light dark }}
code {{ overflow-wrap: anywhere }}
</style>
<h1>{NAME}</h1>
<p>This is a list for the Android app <a href="https://f-droid.org">F-Droid</a>.</p>
<p>{html.escape(WARNING)}</p>
<p><a href="{link}">Add it to F-Droid</a></p>
<p>If nothing happens, install F-Droid first, or add this address there by hand:</p>
<p><code>{address}</code></p>
<p>F-Droid shows this fingerprint. It has to be the same as in <a href="{guide}">the guide</a>:</p>
<p><code>{groups}</code></p>
</html>
"""


def make(site):
    fingerprint = wanted_fingerprint()
    releases = sign.api("releases?per_page=100")
    tags = test_builds.published(releases)[:KEEP]
    if not tags:
        raise sign.Refused("No test version is out.")
    by_tag = {release["tag_name"]: release for release in releases}
    repo = site / REPO_PATH
    repo.mkdir(parents=True)
    with tempfile.TemporaryDirectory() as name:
        folder = Path(name)
        write_index(repo, [by_tag[tag] for tag in tags], folder, int(time.time() * 1000))
        sign_entry(repo, folder)
        check(repo, folder, tags, fingerprint)
    (repo / "index.html").write_text(page(fingerprint), encoding="utf-8", newline="\n")
    print(f"The list has {', '.join(tags)}.")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    try:
        make(Path(sys.argv[1]))
    except sign.Refused as error:
        sys.exit(f"::error::{error}")
