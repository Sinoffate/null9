#!/usr/bin/env bash
# Puts the licence notice of Opus, which is inside WebRTC, into the app. Run it before a
# build that you give to others. The owner wants this text in the app but not in the
# repository, so do not commit the result.
#
# With --check it changes nothing, and fails if the app in app/build has no such notice.
set -euo pipefail
cd "$(dirname "$0")/../app"

# The commit of Chromium that the DEPS file of our WebRTC version names.
address=https://raw.githubusercontent.com/chromium/chromium/36ff404216656d0a28613012d6a6920c575e9832/third_party/opus/src/COPYING
hash=01e1167d54a096d123cf6dfbbeb19587278845c6481d2d66d545669846079551

if [ "${1:-}" = --check ]; then
  found=0
  while IFS= read -r notices; do
    found=1
    # Not "grep -q", which stops reading early and makes gzip fail.
    if ! gzip -dc < "$notices" | grep "Xiph.Org, Skype Limited" > /dev/null; then
      echo "$notices has no notice for Opus. Run scripts/opus_notice.sh before the build." >&2
      exit 1
    fi
  done < <(find build -path '*flutter_assets*' -name NOTICES.Z)
  [ "$found" = 1 ] || { echo "There is no app in app/build." >&2; exit 1; }
  echo "The app has the notice of Opus."
  exit
fi

folder=$(mktemp -d)
trap 'rm -r "$folder"' EXIT
curl -fsSL --retry 8 --retry-all-errors --connect-timeout 20 -o "$folder/notice" "$address"
echo "$hash  $folder/notice" | sha256sum --check --quiet
{ printf 'Opus\n\n'; cat "$folder/notice"; } > licenses/opus.txt
echo "Added the notice of Opus."
