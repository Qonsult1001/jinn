#!/bin/sh
# ==============================================================================
#  jinn installer for macOS and Linux
#  https://github.com/Qonsult1001/jinn
# ==============================================================================
#
#  Run it:
#
#      curl -fsSL https://github.com/Qonsult1001/jinn/releases/latest/download/install.sh | sh
#
#  What it does, in order:
#
#      1. Works out which build this computer needs (macOS or Linux, Intel/AMD
#         or ARM). On an Apple silicon Mac it picks the ARM build even when the
#         terminal itself runs under Rosetta.
#      2. Downloads that build and the release's checksum list from GitHub.
#      3. Checks the download against the checksum. A missing or wrong
#         checksum stops the install; nothing is changed on the computer.
#      4. Installs jinn, replacing an older copy in one step.
#      5. Runs the new jinn once to prove it works.
#      6. Tells you the one line to add if the folder is not on your PATH.
#
#  Optional settings (put them before "sh", e.g.  ... | JINN_VERSION=v1.2.3 sh):
#
#      JINN_VERSION       Install this exact version. Default: the version this
#                         script was published with, or the latest release.
#      JINN_INSTALL_DIR   Install into this folder. Default: ~/.local/bin
#
#  Plain POSIX sh: works with dash, bash, zsh and busybox. Needs no root.
#  Safe to run again: if the same build is already installed it says so and
#  changes nothing.
# ==============================================================================

# -e: stop at the first failure. -u: treat a misspelt variable as an error.
set -eu

REPO="https://github.com/Qonsult1001/jinn"
PUBLISHED_VERSION="v0.1.0-factory"   # filled in when a release is published

# ---- small helpers -----------------------------------------------------------

step() { printf '  > %s\n' "$*"; }
good() { printf '  ok %s\n' "$*"; }
note() { printf '     %s\n' "$*"; }
fail() {
  printf '\njinn was not installed: %s\n\n' "$*" >&2
  exit 1
}

# Download with three attempts. Uses curl when there is one, otherwise wget.
fetch() {
  url="$1"
  out="$2"
  attempt=1
  while :; do
    if command -v curl >/dev/null 2>&1; then
      curl -fsSL "$url" -o "$out" && return 0
    elif command -v wget >/dev/null 2>&1; then
      wget -q "$url" -O "$out" && return 0
    else
      fail "curl or wget is needed to download jinn."
    fi
    [ "$attempt" -ge 3 ] && return 1
    sleep $((attempt * 2))
    attempt=$((attempt + 1))
  done
}

# SHA-256 of a file, with whichever tool this system has.
sha256_of() {
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "$1" | awk '{print $1}'
  elif command -v shasum >/dev/null 2>&1; then
    shasum -a 256 "$1" | awk '{print $1}'
  elif command -v openssl >/dev/null 2>&1; then
    openssl dgst -sha256 "$1" | awk '{print $NF}'
  fi
}

# The version a jinn program reports; empty if it cannot be run.
version_of() {
  "$1" --version 2>/dev/null | head -n 1 | sed -n 's/.*\(v\{0,1\}[0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*[^ ]*\).*/\1/p'
}

main() {
  # ---- 1. what does this computer need? --------------------------------------

  case "$(uname -s)" in
    Linux) os="linux" ;;
    Darwin) os="darwin" ;;
    *) fail "this installer is for macOS and Linux. On Windows use: irm $REPO/releases/latest/download/install.ps1 | iex" ;;
  esac

  case "$(uname -m)" in
    x86_64 | amd64) arch="amd64" ;;
    arm64 | aarch64) arch="arm64" ;;
    *) fail "unsupported processor type: $(uname -m). jinn needs a 64-bit Intel/AMD or ARM processor." ;;
  esac
  # A terminal running under Rosetta on an Apple silicon Mac reports x86_64.
  # The ARM build is the right one for that machine.
  if [ "$os" = "darwin" ] && [ "$arch" = "amd64" ]; then
    if [ "$(sysctl -n sysctl.proc_translated 2>/dev/null || echo 0)" = "1" ]; then
      arch="arm64"
    fi
  fi

  # Which release to take the files from.
  version="${JINN_VERSION:-$PUBLISHED_VERSION}"
  case "$version" in "" | *VERSION*) version="latest" ;; esac
  if [ "$version" = "latest" ]; then
    from="$REPO/releases/latest/download"
  else
    from="$REPO/releases/download/$version"
  fi

  asset="jinn-$os-$arch"
  install_dir="${JINN_INSTALL_DIR:-$HOME/.local/bin}"
  target="$install_dir/jinn"

  printf '\nInstalling jinn (%s, %s/%s)\n' "$version" "$os" "$arch"
  note "from $REPO"
  note "into $install_dir"
  printf '\n'

  # Everything is downloaded into a private temporary folder, removed again
  # however this script ends, and only moved into place after the checksum.
  tmp="$(mktemp -d 2>/dev/null || mktemp -d -t jinn-install)"
  trap 'rm -rf "$tmp"' EXIT
  trap 'exit 130' INT TERM

  # ---- 2. download -----------------------------------------------------------

  step "Downloading $asset"
  fetch "$from/$asset" "$tmp/jinn" || fail "could not download $from/$asset"
  fetch "$from/checksums.txt" "$tmp/checksums.txt" \
    || fail "could not download the release checksums, so the download cannot be trusted. Nothing was installed."

  # ---- 3. verify -------------------------------------------------------------

  # checksums.txt has one line per file:  <sha256>  <file name>
  expected="$(awk -v f="$asset" '$2 == f {print $1}' "$tmp/checksums.txt" | head -n 1 | tr 'A-F' 'a-f')"
  [ -n "$expected" ] || fail "the release has no checksum for $asset. Nothing was installed."
  actual="$(sha256_of "$tmp/jinn" | tr 'A-F' 'a-f')"
  [ -n "$actual" ] || fail "sha256sum, shasum or openssl is needed to check the download. Nothing was installed."
  if [ "$expected" != "$actual" ]; then
    fail "the download does not match its checksum (expected $expected, got $actual). Nothing was installed. Try again; if it keeps failing, your network may be altering downloads."
  fi
  good "Checksum verified"

  # ---- 4. install ------------------------------------------------------------

  before=""
  if [ -f "$target" ]; then
    # Same file already installed? Then there is nothing to do.
    if [ "$(sha256_of "$target" | tr 'A-F' 'a-f')" = "$expected" ]; then
      good "This build is already installed ($(version_of "$target"))"
      already_current=1
    else
      before="$(version_of "$target")"
    fi
  fi

  if [ -z "${already_current:-}" ]; then
    mkdir -p "$install_dir" || fail "could not create $install_dir. Set JINN_INSTALL_DIR to a folder you can write to."
    chmod 755 "$tmp/jinn"
    # macOS marks downloaded programs as quarantined and refuses to start
    # them from a terminal. The mark is not needed after the checksum passed.
    if [ "$os" = "darwin" ] && command -v xattr >/dev/null 2>&1; then
      xattr -d com.apple.quarantine "$tmp/jinn" 2>/dev/null || true
    fi
    # Put the new file next to the old one first, then rename over it. A rename
    # within one folder is a single step, so jinn is never half-written, and a
    # running jinn daemon keeps its old copy until it restarts.
    cp "$tmp/jinn" "$target.new" || fail "could not write to $install_dir."
    chmod 755 "$target.new"
    mv -f "$target.new" "$target"

    # ---- 5. prove it works ---------------------------------------------------

    after="$(version_of "$target")"
    [ -n "$after" ] || fail "jinn was copied to $target but would not start."
    if [ -n "$before" ]; then good "Updated jinn $before -> $after"; else good "Installed jinn $after"; fi
  fi

  # ---- 6. PATH ---------------------------------------------------------------

  case ":$PATH:" in
    *":$install_dir:"*) ;;
    *)
      # Name the right start-up file for the shell this person uses.
      case "${SHELL:-}" in
        */zsh) profile="~/.zshrc" ; line="export PATH=\"$install_dir:\$PATH\"" ;;
        */fish) profile="~/.config/fish/config.fish" ; line="fish_add_path $install_dir" ;;
        */bash) profile="~/.bashrc" ; line="export PATH=\"$install_dir:\$PATH\"" ;;
        *) profile="your shell's start-up file" ; line="export PATH=\"$install_dir:\$PATH\"" ;;
      esac
      printf '\n'
      note "$install_dir is not on your PATH yet. Add this line to $profile, then open a new terminal:"
      note "  $line"
      ;;
  esac

  printf '\nNext: connect this computer to your Design Factory server.\n'
  printf '  jinn setup self-host --server-url <your server address> --app-url <your server address>\n'
  note "Design Factory shows this command with your addresses filled in:"
  note "open Runtimes, then \"Add a machine\"."
  printf '\n'
}

# Everything runs inside main, called on the last line, so a download that is
# cut off part-way can never run half a script.
main "$@"
