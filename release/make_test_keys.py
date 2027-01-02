"""Make the keys for test versions, and hand them to GitHub. See docs/releasing.md.

The owner runs this once on their own computer. It uses nothing of the keys for real
releases. The private halves go into secrets that only the branch main can use, and no copy
stays here.

  python3 -I release/make_test_keys.py versions   the keys that sign the test versions
  python3 -I release/make_test_keys.py fdroid     the key of their F-Droid list

Each makes only its own keys, and stops if GitHub has them already. To replace them, add
--replace. Everyone who uses the old ones then has to start again by hand.
"""

import base64
import hashlib
import json
import os
import re
import secrets
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

REPO = "Sinoffate/null9"
ENVIRONMENT = "test-builds"
BRANCH = "main"
SECRETS = {
    "versions": ("TEST_UPDATE_KEY", "TEST_ANDROID_KEY", "TEST_ANDROID_PASSWORD"),
    "fdroid": ("TEST_FDROID_KEY", "TEST_FDROID_PASSWORD"),
}


class Refused(Exception):
    pass


def run(*command, text=None, env=None):
    program = shutil.which(command[0])
    if not program:
        raise Refused(f"{command[0]} is not installed. docs/releasing.md lists what you need.")
    result = subprocess.run(
        [program, *map(str, command[1:])], input=text, env=env,
        capture_output=True, text=True, encoding="utf-8",
    )
    if result.returncode:
        raise Refused(f"{command[0]} failed. {(result.stderr or result.stdout or '').strip()}")
    return result.stdout


def api(path, body=None, method="GET"):
    extra = ["--input", "-"] if body is not None else []
    answer = run(
        "gh", "api", "-X", method, *extra, f"repos/{REPO}/{path}",
        text=json.dumps(body) if body is not None else None,
    )
    return json.loads(answer) if answer.strip() else None


def protect():
    """Only workflows on main may use the secrets. Stops if anything else could."""
    environment = f"environments/{ENVIRONMENT}"
    policy = {"protected_branches": False, "custom_branch_policies": True}
    api(environment, {"deployment_branch_policy": policy}, "PUT")
    rules = f"{environment}/deployment-branch-policies"

    def allowed():
        return [(rule["name"], rule.get("type", "branch")) for rule in api(rules)["branch_policies"]]

    if not allowed():
        api(rules, {"name": BRANCH, "type": "branch"}, "POST")
    if api(environment)["deployment_branch_policy"] != policy or allowed() != [(BRANCH, "branch")]:
        raise Refused(
            f"The environment {ENVIRONMENT} is open to more than {BRANCH}. Correct it in the "
            "repository's settings, under Environments."
        )


def refuse_to_replace(kind):
    """GitHub never shows a secret again, so a replaced key is gone for good."""
    kept = api(f"environments/{ENVIRONMENT}/secrets?per_page=100")["secrets"]
    # GitHub takes capital and small letters for the same.
    there = {secret["name"].upper() for secret in kept}.intersection(SECRETS[kind])
    if there:
        raise Refused(
            f"No key was changed. GitHub already has {', '.join(sorted(there))}. Only if you "
            "really want to replace them, run this again with --replace."
        )


def make_update_key(folder):
    """The public half. The app knows only Ed25519 keys, so nothing else will do."""
    # From version 2 on, minisign makes another kind unless told otherwise. Older ones don't
    # know -E.
    found = re.match(r"minisign (\d+)\.", run("minisign", "-v"))
    if not found:
        raise Refused("minisign does not say its version.")
    kind = ["-E"] if int(found[1]) >= 2 else []
    # Without a password, because it would have to lie beside the key in GitHub anyway.
    run("minisign", "-G", *kind, "-W", "-p", folder / "test.pub", "-s", folder / "test.key")
    public = (folder / "test.pub").read_text(encoding="utf-8").strip().splitlines()[-1]
    if not re.fullmatch(r"RW[A-Za-z0-9+/]{54}", public):
        raise Refused(f"Nothing was stored. The app can't use this kind of public key: {public!a}")
    return public


def keep_secret(name, value):
    # Through the input, for the same reason as the password below.
    run("gh", "secret", "set", name, "--env", ENVIRONMENT, "-R", REPO, text=value)


def make_keystore(folder, name, owner):
    """Makes an Android key and keeps it as NAME_KEY and NAME_PASSWORD. Returns its fingerprint."""
    keystore = folder / "test.p12"
    password = secrets.token_hex(32)
    # Other programs can see a command's arguments.
    env = {**os.environ, "TEST_ANDROID_PASSWORD": password}
    chosen = ("-keystore", keystore, "-alias", "null9", "-storepass:env", "TEST_ANDROID_PASSWORD")
    run(
        "keytool", "-genkeypair", *chosen, "-storetype", "PKCS12", "-keyalg", "RSA",
        "-keysize", "4096", "-validity", "10000", "-dname", f"CN={owner}", env=env,
    )
    certificate = re.search(
        r"-----BEGIN CERTIFICATE-----(.+?)-----END CERTIFICATE-----",
        run("keytool", "-exportcert", "-rfc", *chosen, env=env), re.DOTALL,
    )
    if not certificate:
        raise Refused("keytool does not show the certificate.")
    keep_secret(f"{name}_KEY", base64.b64encode(keystore.read_bytes()).decode())
    keep_secret(f"{name}_PASSWORD", password)
    return hashlib.sha256(base64.b64decode(certificate[1])).hexdigest()


def main(kind, replace):
    for program in ("gh", "keytool") if kind == "fdroid" else ("gh", "minisign", "keytool"):
        if not shutil.which(program):
            raise Refused(f"{program} is not installed. docs/releasing.md lists what you need.")
    protect()
    if not replace:
        refuse_to_replace(kind)
    with tempfile.TemporaryDirectory() as name:
        folder = Path(name)
        if kind == "fdroid":
            public = make_keystore(folder, "TEST_FDROID", "Null9 test versions")
        else:
            public = make_update_key(folder)
            keep_secret("TEST_UPDATE_KEY", (folder / "test.key").read_text(encoding="utf-8"))
            make_keystore(folder, "TEST_ANDROID", "Null9 test")
    print("Done. The secret keys are in GitHub, and no copy is left on this computer.")
    print("Hand over this line. It is public:")
    print(public)


if __name__ == "__main__":
    kind, *more = sys.argv[1:] or [None]
    if kind not in SECRETS or more not in ([], ["--replace"]):
        sys.exit(__doc__)
    try:
        main(kind, replace=bool(more))
    except Refused as error:
        sys.exit(str(error))
