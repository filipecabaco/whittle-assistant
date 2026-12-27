#!/bin/sh
# Installs Whittle Assistant: a panel of widgets and a chat on Whittle's models,
# as the Whittle Assistant app, the whittle-assistant command, and the Raycast
# extension when Raycast is on this Mac.
#
#   curl -fsSL https://filipecabaco.github.io/whittle-assistant/install.sh | sh
#
# It checks that Whittle is on this Mac (and offers to install it if it isn't),
# downloads the latest release from GitHub, checks each file against the
# SHA-256 published with it, and puts:
#   Whittle Assistant.app in ~/Applications
#   whittle-assistant next to whittle, in ~/.local/bin
#   the Raycast extension in ~/.local/share/whittle-assistant/raycast, which
#   Raycast imports once you agree; skipped when Raycast isn't installed.
# Run it again to update. No sudo, no Node, no npm, no Elixir, and your shell's
# files are left alone.
#
# Coming from whittle-apps, it moves what's in ~/.local/share/whittle-apps to
# ~/.local/share/whittle-assistant without overwriting anything, renames its micro folder to widgets, and
# removes the old whittle-apps and whittle-micro commands.
#
# WHITTLE_ASSISTANT_APPS=DIR puts the app somewhere other than ~/Applications,
# and WHITTLE_ASSISTANT_APP=no leaves the app out.
# WHITTLE_ASSISTANT_VERSION=v0.1.N picks a release (WHITTLE_APPS_VERSION still
# works), WHITTLE_ASSISTANT_HOME=DIR keeps everything in DIR,
# WHITTLE_ASSISTANT_DOWNLOAD=URL downloads from somewhere else, such as a
# mirror, and WHITTLE_PREFIX=DIR is where Whittle is, as for its installer.
set -eu

fail() { echo "$1" >&2; exit 1; }

if [ "$(uname -s)" != Darwin ] || [ "$(uname -m)" != arm64 ]; then
  if [ "$(uname -s)" = Darwin ] && [ "$(sysctl -n hw.optional.arm64 2>/dev/null)" = 1 ]; then
    fail "This shell runs under Rosetta. Open a terminal that doesn't, and try again."
  fi
  fail "Whittle runs on Macs with Apple silicon only. This is $(uname -s) on $(uname -m)."
fi

# Raycast is optional: without it, the app and the command are installed and the extension isn't.
raycast=yes
if [ ! -d /Applications/Raycast.app ] && [ ! -d "$HOME/Applications/Raycast.app" ]; then
  raycast=no
fi

# Piped from curl, the script's input isn't the keyboard, so questions are asked on the terminal.
asked() {
  (: </dev/tty) 2>/dev/null || return 1
  printf '%s [y/N] ' "$1" >/dev/tty
  read -r answer </dev/tty || return 1
  case $answer in [yY]*) return 0 ;; *) return 1 ;; esac
}

# The extension runs `whittle` from ~/.local/bin, as Whittle's installer puts it there.
whittle=${WHITTLE_PREFIX:-$HOME/.local}/bin/whittle
if [ ! -x "$whittle" ]; then
  echo "Whittle isn't installed. The assistant needs it: it's what answers."
  if asked "Install Whittle now, from https://filipecabaco.github.io/whittle/install.sh?"; then
    curl -fsSL https://filipecabaco.github.io/whittle/install.sh | sh || fail "Whittle didn't install."
  else
    fail "Install it first: curl -fsSL https://filipecabaco.github.io/whittle/install.sh | sh"
  fi
  [ -x "$whittle" ] || fail "Whittle isn't at $whittle. Set WHITTLE_PREFIX to where it is."
fi

case $("$whittle" list --json 2>/dev/null || true) in
  \[*) echo "ok: Whittle answers ($("$whittle" version 2>/dev/null || echo "unknown version"))" ;;
  *) fail "Whittle didn't answer, or it's too old for the assistant. Update it: curl -fsSL https://filipecabaco.github.io/whittle/install.sh | sh" ;;
esac

version=${WHITTLE_ASSISTANT_VERSION:-${WHITTLE_APPS_VERSION:-}}
if [ -n "$version" ]; then
  from=https://github.com/filipecabaco/whittle-assistant/releases/download/$version
else
  from=https://github.com/filipecabaco/whittle-assistant/releases/latest/download
fi
from=${WHITTLE_ASSISTANT_DOWNLOAD:-$from}
home=${WHITTLE_ASSISTANT_HOME:-$HOME/.local/share/whittle-assistant}
dest=$home/raycast
bin=$(dirname "$whittle")

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

# Downloads one file of the release into $tmp, checked against the SHA-256 published with it.
fetch() {
  echo "Downloading $from/$1"
  curl -fsSL -o "$tmp/$1" "$from/$1" || fail "Couldn't download $1."
  curl -fsSL -o "$tmp/$1.sha256" "$from/$1.sha256" || fail "Couldn't download the SHA-256 of $1."
  want=$(cut -d ' ' -f 1 <"$tmp/$1.sha256")
  got=$(shasum -a 256 "$tmp/$1" | cut -d ' ' -f 1)
  [ "$want" = "$got" ] || fail "The SHA-256 of $1 doesn't match the one published with it, so nothing was installed."
}

# The whittle-assistant command. It goes next to whittle.
fetch whittle-assistant-aarch64-darwin
chmod 755 "$tmp/whittle-assistant-aarch64-darwin"
"$tmp/whittle-assistant-aarch64-darwin" version >/dev/null 2>&1 || fail "whittle-assistant didn't start on this Mac, so it wasn't installed."

name="whittle-raycast.tar.gz"
if [ "$raycast" = yes ]; then fetch "$name"; fi

# The app: Whittle Assistant.app, zipped with ditto. It carries its own backend.
app_name="Whittle Assistant.app"
apps=${WHITTLE_ASSISTANT_APPS:-$HOME/Applications}
app_zip=whittle-assistant-app-aarch64-darwin.zip
case ${WHITTLE_ASSISTANT_APP:-yes} in
  no | NO | 0 | false) with_app=no ;;
  *) with_app=yes ;;
esac
if [ "$with_app" = yes ]; then
  fetch "$app_zip"
  mkdir -p "$tmp/app"
  ditto -x -k "$tmp/$app_zip" "$tmp/app" || fail "Couldn't unpack $app_zip, so the app wasn't installed."
  [ -x "$tmp/app/$app_name/Contents/MacOS/whittle_assistant_app" ] || fail "$app_zip has no $app_name in it, so it wasn't installed."
  # Signed here, for this Mac only, with no account: macOS shows notifications only from an app that's signed whole.
  if ! { codesign --force -s - "$tmp/app/$app_name/Contents/MacOS/whittle_assistant_app" &&
    codesign --force -s - "$tmp/app/$app_name"; } >/dev/null 2>&1; then
    echo "Couldn't sign the app, so notifications for scheduled jobs come from Whittle instead, and can't be clicked."
  fi
fi

# whittle-apps kept everything in ~/.local/share/whittle-apps, with widgets in
# micro. Each thing in it moves to the new place, unless the new place has one
# of that name already: nothing is overwritten, and what stays is named. Only
# for the usual place; with WHITTLE_ASSISTANT_HOME set, the old one is left alone.
old=$HOME/.local/share/whittle-apps
if [ -z "${WHITTLE_ASSISTANT_HOME:-}" ] && [ -d "$old" ]; then
  mkdir -p "$home"
  for item in "$old"/* "$old"/.[!.]*; do
    [ -e "$item" ] || continue
    base=$(basename "$item")
    if [ -e "$home/$base" ]; then
      echo "Left $item where it is: $home/$base is there already."
    else
      mv "$item" "$home/$base"
    fi
  done
  if rmdir "$old" 2>/dev/null; then echo "Moved $old to $home"; fi
fi
if [ -d "$home/micro" ] && [ ! -e "$home/widgets" ]; then
  mv "$home/micro" "$home/widgets"
  echo "Your micro apps are widgets now, in $home/widgets"
fi

mv "$tmp/whittle-assistant-aarch64-darwin" "$bin/whittle-assistant"
echo "Installed $bin/whittle-assistant ($("$bin/whittle-assistant" version))"

# The old commands, whittle-apps and whittle-micro, are removed: whittle-assistant replaces both.
for old_cmd in whittle-apps whittle-micro; do
  if [ -e "$bin/$old_cmd" ]; then
    rm -f "$bin/$old_cmd"
    echo "Removed $bin/$old_cmd: it's whittle-assistant now."
  fi
done

mkdir -p "$home"

# Replaced whole, so a file a newer release dropped doesn't linger. A copy
# that's open keeps running until it's quit; the next start is the new one.
if [ "$with_app" = yes ]; then
  mkdir -p "$apps"
  rm -rf "$apps/$app_name"
  mv "$tmp/app/$app_name" "$apps/$app_name"
  echo "Installed $apps/$app_name"
  # whittle-assistant can't look in Applications from its sandbox, so this says where the app went, for status.
  printf '%s\n' "$apps/$app_name" >"$home/app"
fi

if [ "$raycast" = yes ]; then
  mkdir -p "$tmp/raycast"
  tar -xzf "$tmp/$name" -C "$tmp/raycast"
  [ -f "$tmp/raycast/package.json" ] || fail "The download has no package.json, so it wasn't installed."

  rm -rf "$dest"
  mv "$tmp/raycast" "$dest"
  echo "Installed the extension in $dest"
  echo

  # whittle-assistant has Raycast import it, and says what to do if nothing opens.
  # It can only see ~/.local/share/whittle-assistant; elsewhere, this says what to do.
  WHITTLE_ASSISTANT_HOME="$home" "$bin/whittle-assistant" raycast 2>/dev/null || cat <<EOT
Run Import Extension in Raycast and choose:
  $dest
EOT
else
  echo "Raycast isn't installed, so its extension was left out. Install Raycast and run this again to add it."
fi

cat <<EOT

To open the panel and the chat: open Whittle Assistant from $apps, or run
  whittle-assistant open
To make a widget from a terminal:
  whittle-assistant widget make "which docker containers are running"
To see what's installed: whittle-assistant status
EOT
