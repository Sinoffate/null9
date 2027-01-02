"""Check and sign a draft release on the owner's own computer. See docs/releasing.md.

Someone who controls the GitHub account can change this file. Run a copy that is kept with
the keys, and read what changed before you replace it.
"""

import argparse
import base64
import hashlib
import json
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

REPO = "Sinoffate/null9"
WORKFLOW = f"{REPO}/.github/workflows/release.yml"
TAG = re.compile(r"(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)")
ANDROID = "null9-android.apk"
# The same app for the processor that nearly every phone has. small_android.py makes it.
SMALL_ANDROID = "null9-android-arm64.apk"
FILES = {
    "windows-x64": "null9-windows-x64.exe",
    "linux-x64": "null9-linux-x64.tar.gz",
    # The same archive packed smaller. Apps from before it, and computers without xz, take the other.
    "linux-x64-xz": "null9-linux-x64.tar.xz",
    "android": ANDROID,
    "android-arm64": SMALL_ANDROID,
    # deploy/updater/update.sh installs it. Apps pass over it.
    "server-linux-x64": "null9-server-linux-x64.tar.gz",
}
LIST = "null9-update.json"
SIGNATURE = f"{LIST}.minisig"
PUBLIC_KEYS = "app/release-keys"
UPDATE_KEYS = ("main.pub", "backup.pub")
# What the owner signed last, kept with the keys because GitHub could be made to lie.
RECORD = "last-signed.json"
# The two commits up to this one are older than the rule that needs a pull request.
START = "a361c4402c04b067131d606c6d5fcd1393a8ef43"


class Refused(Exception):
    pass


def printable(text):
    """Others choose this text. It must not move the cursor and hide another line."""
    return "".join(character if character.isprintable() else "?" for character in text)


def run(*command, capture=True):
    """Run a program. Without capture, it can ask for a password."""
    program = shutil.which(command[0])
    if not program:
        raise Refused(f"{command[0]} is not installed. docs/releasing.md lists what you need.")
    result = subprocess.run(
        [program, *map(str, command[1:])], text=True, encoding="utf-8",
        stdout=subprocess.PIPE if capture else None,
        stderr=subprocess.PIPE if capture else None,
    )
    if result.returncode:
        raise Refused(f"{command[0]} failed. {(result.stderr or '').strip()}".strip())
    return result.stdout


def api(path):
    return json.loads(run("gh", "api", f"repos/{REPO}/{path}"))


def repo_file(path, commit):
    return run(
        "gh", "api", "-H", "Accept: application/vnd.github.raw+json",
        f"repos/{REPO}/contents/{path}?ref={commit}",
    )


def commit_of(ref):
    """Full names, because a branch could have the same name as a tag."""
    target = api(f"git/ref/{ref}")["object"]
    while target["type"] == "tag":
        target = api(f"git/tags/{target['sha']}")["object"]
    return target["sha"]


def check_commit(tag):
    commit = commit_of(f"tags/{tag}")
    main = commit_of("heads/main")
    if api(f"compare/{commit}...{main}")["status"] not in ("ahead", "identical"):
        raise Refused(f"{commit} is not on main.")
    return commit


def pulls_since(base, commit):
    """The merged pull request of every commit after base, newest first."""
    pulls, listed = [], []
    while commit != base:
        if not listed:
            listed = api(f"commits?sha={commit}&per_page=100")
        entry = listed.pop(0)
        if entry["sha"] != commit or len(entry["parents"]) != 1:
            raise Refused(f"{commit} does not follow {base} in a straight line.")
        # A commit can be named in a pull request that did not put it on main.
        merged = [
            pull for pull in api(f"commits/{commit}/pulls")
            if pull["merged_at"] and pull["base"]["ref"] == "main"
            and pull["merge_commit_sha"] == commit
        ]
        if not merged:
            raise Refused(f"{commit} did not come from a merged pull request.")
        pulls += merged
        commit = entry["parents"][0]["sha"]
    return pulls


def check_draft(tag):
    release = json.loads(run("gh", "release", "view", tag, "-R", REPO, "--json", "isDraft,assets"))
    if not release["isDraft"]:
        raise Refused(f"{tag} is already published.")
    names = {asset["name"] for asset in release["assets"]}
    if names != set(FILES.values()):
        raise Refused(
            f"The draft holds {printable(', '.join(sorted(names))) or 'no files'} instead of the "
            "files that GitHub built. Delete the draft and run the release workflow again."
        )


def digest(file):
    return hashlib.sha256(file.read_bytes()).hexdigest()


def check_proof(file, tag, commit):
    """GitHub's proof that the release workflow made this file from this commit."""
    proofs = json.loads(run(
        "gh", "attestation", "verify", file, "-R", REPO,
        "--signer-workflow", WORKFLOW, "--signer-digest", commit,
        "--source-ref", f"refs/tags/{tag}", "--source-digest", commit,
        "--deny-self-hosted-runners", "--format", "json",
    ))
    # gh compares only the hash. Without the name, one real file could stand in for another.
    wanted = (file.name, digest(file))
    for proof in proofs:
        for subject in proof["verificationResult"]["statement"]["subject"]:
            if (subject["name"], subject["digest"]["sha256"]) == wanted:
                return
    raise Refused(f"GitHub's proof is not about a file named {file.name}.")


def sign_android(file, keystore, certificate):
    signed = file.with_name("signed.apk")
    run(
        "apksigner", "sign", "--ks", keystore, "--v4-signing-enabled", "false",
        "--out", signed, file, capture=False,
    )
    shown = run("apksigner", "verify", "--print-certs", signed)
    found = set(re.findall(r"certificate SHA-256 digest: ([0-9a-f]{64})", shown))
    if found != {certificate}:
        raise Refused(f"That is not the Android key in {PUBLIC_KEYS}/android.sha256.")
    signed.replace(file)


def write_list(folder, tag):
    files = [
        {
            "system": system,
            "name": name,
            "size": (folder / name).stat().st_size,
            "sha256": digest(folder / name),
        }
        for system, name in FILES.items()
    ]
    text = json.dumps({"format": 1, "version": tag, "files": files}, indent=2)
    (folder / LIST).write_text(text + "\n", encoding="utf-8", newline="\n")


def last_release():
    """The newest published version, or None before the first one."""
    tags = [
        release["tag_name"] for release in api("releases?per_page=100")
        if not release["draft"] and not release["prerelease"] and TAG.fullmatch(release["tag_name"])
    ]
    return max(tags, key=lambda tag: [int(n) for n in tag.split(".")], default=None)


def last_signed(keys):
    """The version and commit that the owner signed last, or None before the first one."""
    try:
        record = json.loads((keys / RECORD).read_text(encoding="utf-8"))
        return record["version"], record["commit"]
    except FileNotFoundError:
        return None


def update_keys(commit):
    return {name: repo_file(f"{PUBLIC_KEYS}/{name}", commit).split() for name in UPDATE_KEYS}


def check_update_keys(tag, commit, signed, keys, new_keys):
    """Apps will trust whoever holds the keys in this version, so they must be the owner's."""
    def own(folder):
        try:
            return {name: (folder / name).read_text(encoding="utf-8").split()
                    for name in UPDATE_KEYS}
        except FileNotFoundError as error:
            raise Refused(f"{error.filename} is missing.") from None

    released = update_keys(commit)
    if signed is None:
        if released != own(keys):
            raise Refused(f"The update keys in {tag} are not the ones in {keys}.")
        return
    if released == update_keys(signed[1]):
        return
    print(f"WARNING: {tag} replaces the update keys of {signed[0]}. Apps that install it will")
    print("trust only the new ones. If you did not make new keys, stop and tell the team.")
    if not new_keys:
        raise Refused("If you made new keys, run this again with --new-keys and their folder.")
    if released != own(new_keys):
        raise Refused(f"The update keys in {tag} are not the ones in {new_keys}.")
    if not ask("Did you make new keys? Type replace keys to go on:", "replace keys"):
        raise Refused("Nothing was signed.")


def sign_list(folder, tag, key, public_keys):
    run(
        "minisign", "-S", "-H", "-s", key, "-m", folder / LIST, "-x", folder / SIGNATURE,
        "-t", f"Null9 {tag}", capture=False,
    )
    # The app takes only the kind that starts with "ED": not the old one, "Ed", and not the one
    # that minisign 2 makes with its new kind of key, "SL".
    signature = (folder / SIGNATURE).read_text(encoding="utf-8").splitlines()[1]
    kind = base64.b64decode(signature)[:2]
    if kind == b"SL":
        raise Refused("The app can't use this kind of key. docs/releasing.md says how to make one.")
    if kind != b"ED":
        raise Refused("This minisign makes old-style signatures. Install version 0.11 or newer.")
    for public_key in public_keys:
        file = folder / "public.key"
        file.write_text(public_key, encoding="utf-8")
        try:
            run("minisign", "-V", "-q", "-p", file, "-m", folder / LIST, "-x", folder / SIGNATURE)
            return
        except Refused:
            continue
        finally:
            file.unlink()
    raise Refused("Apps that people already have would not accept this key. Use the other one.")


def ask(question, answer):
    return input(f"{question} ").strip() == answer


def sign(tag, keys, backup, new_keys):
    if not TAG.fullmatch(tag):
        raise Refused(f"A release is three numbers, such as 0.3.0, not {tag}.")
    update_key = keys / ("null9-backup.key" if backup else "null9-main.key")
    keystore = keys / "null9-android.p12"
    for file in (update_key, keystore):
        if not file.is_file():
            raise Refused(f"{file} is missing. Is the drive with the keys connected?")
    for program in ("gh", "minisign", "apksigner"):
        if not shutil.which(program):
            raise Refused(f"{program} is not installed. docs/releasing.md lists what you need.")

    commit = check_commit(tag)
    signed = last_signed(keys)
    base = signed[1] if signed else START
    print("Checking every change since the last version that you signed.")
    pulls = pulls_since(base, commit)
    check_draft(tag)
    folder = Path(tempfile.mkdtemp(prefix=f"null9-{tag}-"))
    for name in FILES.values():
        run("gh", "release", "download", tag, "-R", REPO, "-D", folder, "-p", name)
        check_proof(folder / name, tag, commit)

    print(f"GitHub built Null9 {tag} from commit {commit}, which is on main.")
    print(f"Since {signed[0]}, which you signed last:" if signed else "It is the first version:")
    for pull in pulls:
        print(f"  #{pull['number']} {printable(pull['title'])}")
    print(f"All changes: https://github.com/{REPO}/compare/{base}...{commit}")
    check_update_keys(tag, commit, signed, keys, new_keys)
    if not ask(f"Do you know all of these changes? Type {tag} to sign it:", tag):
        raise Refused("Nothing was signed.")

    certificate = repo_file(f"{PUBLIC_KEYS}/android.sha256", commit).strip()
    for name in (ANDROID, SMALL_ANDROID):
        sign_android(folder / name, keystore, certificate)
    write_list(folder, tag)
    # People update from the last release, so that one has to accept the signature.
    previous = last_release()
    trusted = commit_of(f"tags/{previous}") if previous else commit
    public_keys = [repo_file(f"{PUBLIC_KEYS}/{name}", trusted) for name in UPDATE_KEYS]
    sign_list(folder, tag, update_key, public_keys)

    record = json.dumps({"version": tag, "commit": commit})
    (keys / RECORD).write_text(record + "\n", encoding="utf-8")

    print(f"Signed. The files are in {folder}")
    print("You can disconnect the drive with the keys now.")
    if not ask("Type yes to put them in the draft release:", "yes"):
        return
    run(
        "gh", "release", "upload", tag, "-R", REPO, "--clobber",
        folder / ANDROID, folder / SMALL_ANDROID, folder / LIST, folder / SIGNATURE,
    )
    print(f"Done. Read the draft and publish it: https://github.com/{REPO}/releases")


def main():
    parser = argparse.ArgumentParser(description="Check and sign a draft release.")
    parser.add_argument("version", help="such as 0.3.0")
    parser.add_argument("--keys", type=Path, required=True, help="the folder with the keys")
    parser.add_argument(
        "--backup", action="store_true", help="sign with the backup key, to replace the main one",
    )
    parser.add_argument(
        "--new-keys", type=Path, help="the folder with the new keys, if this version replaces them",
    )
    options = parser.parse_args()
    sign(options.version, options.keys, options.backup, options.new_keys)


if __name__ == "__main__":
    try:
        main()
    except Refused as error:
        sys.exit(f"Stopped: {error}")
