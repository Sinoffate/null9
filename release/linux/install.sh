#!/bin/sh
# Installs Null9 for you alone, without administrator rights. To update by hand, run the
# one from a newer archive. The app switches the "current" link when it updates itself.
set -eu

here=$(cd "$(dirname "$0")" && pwd)
data=${XDG_DATA_HOME:-$HOME/.local/share}
base=$data/null9
id=io.github.sinoffate.null9

if [ "$(id -u)" -eq 0 ]; then
  echo "Run this as yourself, not as root." >&2
  exit 1
fi

version=$(sed -n 's/.*"version":"\([0-9.]*\(-test\.[0-9]*\)\{0,1\}\)".*/\1/p' "$here/data/flutter_assets/version.json")
if [ -z "$version" ]; then
  echo "This archive is not complete. Download it again." >&2
  exit 1
fi

missing=$(LD_LIBRARY_PATH=$here/lib ldd "$here/null9" "$here/null9-share" "$here/null9-words" "$here/null9-terminal" "$here"/lib/*.so 2>/dev/null | sed -n 's/^\t\(.*\) => not found$/\1/p' | sort -u)
if [ -n "$missing" ]; then
  echo "Your system does not have these libraries that Null9 needs:" >&2
  echo "$missing" >&2
  echo "Install them, then run this again:" >&2
  echo "  Ubuntu: sudo apt install libgtk-3-0 libpulse0 libsecret-1-0" >&2
  echo "  Arch:   sudo pacman -S gtk3 libpulse libsecret" >&2
  exit 1
fi

icons=$data/icons/hicolor/scalable/apps
mkdir -p "$base" "$data/applications" "$icons" "$HOME/.local/bin"
new=$(mktemp -d "$base/new.XXXXXX")
trap 'rm -rf "$new"' EXIT
cp -R "$here/." "$new"
chmod 755 "$new"
rm -rf "${base:?}/$version"
mv "$new" "$base/$version"
ln -sfn "$version" "$base/current.new"
mv -T "$base/current.new" "$base/current"
ln -sf "$base/current/null9" "$HOME/.local/bin/null9"

cp "$here/null9.svg" "$icons/$id.svg"
# Desktops know the app by this file's name, for shortcuts and notifications.
cat > "$data/applications/$id.desktop" <<END
[Desktop Entry]
Type=Application
Name=Null9
Comment=Voice, screen sharing and text chat
Exec="$base/current/null9" %u
MimeType=x-scheme-handler/null9;
Icon=$id
Categories=Network;Chat;
StartupWMClass=$id
END
# So that the links of invites open it. Not every desktop needs or has this.
update-desktop-database -q "$data/applications" 2>/dev/null || true

echo "Null9 $version is installed. Start it from your apps, or run: $HOME/.local/bin/null9"
