"""Check and sign a draft release on the owner's own computer. See docs/releasing.md."""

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
FILES = {
    "windows-x64": "null9-windows-x64.exe",
    "linux-x64": "null9-linux-x64.tar.gz",
    "android": ANDROID,
}
LIST = "null9-update.json"
SIGNATURE = f"{LIST}.minisig"
PUBLIC_KEYS = "app/release-keys"


class Refused(Exception):
    pass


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
    """The tagged commit and the merged pull requests it came from."""
    commit = commit_of(f"tags/{tag}")
    main = commit_of("heads/main")
    if api(f"compare/{commit}...{main}")["status"] not in ("ahead", "identical"):
        raise Refused(f"{commit} is not on main.")
    pulls = [
        pull for pull in api(f"commits/{commit}/pulls")
        if pull["merged_at"] and pull["base"]["ref"] == "main"
    ]
    if not pulls:
        raise Refused(f"{commit} did not come from a merged pull request.")
    return commit, pulls


def check_draft(tag):
    release = json.loads(run("gh", "release", "view", tag, "-R", REPO, "--json", "isDraft,assets"))
    if not release["isDraft"]:
        raise Refused(f"{tag} is already published.")
    names = {asset["name"] for asset in release["assets"]}
    if names != set(FILES.values()):
        raise Refused(
            f"The draft holds {', '.join(sorted(names)) or 'no files'} instead of the three "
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


def sign_list(folder, tag, key, public_keys):
    run(
        "minisign", "-S", "-H", "-s", key, "-m", folder / LIST, "-x", folder / SIGNATURE,
        "-t", f"Null9 {tag}", capture=False,
    )
    # The app refuses the old kind of signature, which starts with "Ed".
    signature = (folder / SIGNATURE).read_text(encoding="utf-8").splitlines()[1]
    if base64.b64decode(signature)[:2] != b"ED":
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


def sign(tag, keys, backup):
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

    commit, pulls = check_commit(tag)
    check_draft(tag)
    folder = Path(tempfile.mkdtemp(prefix=f"null9-{tag}-"))
    for name in FILES.values():
        run("gh", "release", "download", tag, "-R", REPO, "-D", folder, "-p", name)
        check_proof(folder / name, tag, commit)

    print(f"GitHub built Null9 {tag} from commit {commit}, which is on main.")
    for pull in pulls:
        print(f"  {pull['title']}\n  {pull['html_url']}")
    if not ask(f"Is this the change that was reviewed? Type {tag} to sign it:", tag):
        raise Refused("Nothing was signed.")

    certificate = repo_file(f"{PUBLIC_KEYS}/android.sha256", commit).strip()
    sign_android(folder / ANDROID, keystore, certificate)
    write_list(folder, tag)
    # People update from the last release, so that one has to accept the signature.
    previous = last_release()
    trusted = commit_of(f"tags/{previous}") if previous else commit
    public_keys = [repo_file(f"{PUBLIC_KEYS}/{name}.pub", trusted) for name in ("main", "backup")]
    sign_list(folder, tag, update_key, public_keys)

    print(f"Signed. The files are in {folder}")
    print("You can disconnect the drive with the keys now.")
    if not ask("Type yes to put them in the draft release:", "yes"):
        return
    run(
        "gh", "release", "upload", tag, "-R", REPO, "--clobber",
        folder / ANDROID, folder / LIST, folder / SIGNATURE,
    )
    print(f"Done. Read the draft and publish it: https://github.com/{REPO}/releases")


def main():
    parser = argparse.ArgumentParser(description="Check and sign a draft release.")
    parser.add_argument("version", help="such as 0.3.0")
    parser.add_argument("--keys", type=Path, required=True, help="the folder with the keys")
    parser.add_argument(
        "--backup", action="store_true", help="sign with the backup key, to replace the main one",
    )
    options = parser.parse_args()
    sign(options.version, options.keys, options.backup)


if __name__ == "__main__":
    try:
        main()
    except Refused as error:
        sys.exit(f"Stopped: {error}")
