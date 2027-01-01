#!/usr/bin/env bash
# Puts two licence notices into the app: of Opus, which is inside WebRTC, and of seccompiler,
# which the Linux app uses to lock in the program that reads words in pictures. Run it before
# a build that you give to others. The owner wants these texts in the app but not in the
# repository, so do not commit the result.
#
# With --check it changes nothing, and fails if the app in app/build lacks one of them.
set -euo pipefail
cd "$(dirname "$0")/../app"

# The commit of Chromium that the DEPS file of our WebRTC version names.
address=https://raw.githubusercontent.com/chromium/chromium/36ff404216656d0a28613012d6a6920c575e9832/third_party/opus/src/COPYING
hash=01e1167d54a096d123cf6dfbbeb19587278845c6481d2d66d545669846079551
# The commit that version 0.5.0 of the crate was made from.
lock_address=https://raw.githubusercontent.com/rust-vmm/seccompiler/c3cf77d65815037931ae5bc2fca010713defdc8c/LICENSE-BSD-3-Clause
lock_hash=051a73a9b3811f17c6b6ba5659d0258cee303a47af0e79ec4b05e6566e021750

if [ "${1:-}" = --check ]; then
  found=0
  while IFS= read -r notices; do
    found=1
    # Not "grep -q", which stops reading early and makes gzip fail.
    if ! gzip -dc < "$notices" | grep "Xiph.Org, Skype Limited" > /dev/null; then
      echo "$notices has no notice for Opus. Run scripts/opus_notice.sh before the build." >&2
      exit 1
    fi
    # The text that stands in for it in the repository starts differently.
    if ! gzip -dc < "$notices" | grep -A 2 "^seccompiler$" | grep "^Copyright 2021 " > /dev/null; then
      echo "$notices has no notice for seccompiler. Run scripts/opus_notice.sh before the build." >&2
      exit 1
    fi
  done < <(find build -path '*flutter_assets*' -name NOTICES.Z)
  [ "$found" = 1 ] || { echo "There is no app in app/build." >&2; exit 1; }
  echo "The app has the notices of Opus and seccompiler."
  exit
fi

folder=$(mktemp -d)
trap 'rm -r "$folder"' EXIT
get() {
  curl -fsSL --retry 8 --retry-all-errors --connect-timeout 20 -o "$folder/$1" "$2"
  echo "$3  $folder/$1" | sha256sum --check --quiet
}
get opus "$address" "$hash"
get seccompiler "$lock_address" "$lock_hash"
{ printf 'Opus\n\n'; cat "$folder/opus"; } > licenses/opus.txt
{ printf 'seccompiler\n\n'; cat "$folder/seccompiler"; } > licenses/seccompiler.txt
echo "Added the notices of Opus and seccompiler."
