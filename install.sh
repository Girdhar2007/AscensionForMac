#!/usr/bin/env bash
# Download, build, and install Ascension.app on macOS.
# Usage:
#   curl -fsSL https://raw.githubusercontent.com/Girdhar2007/AscensionForMac/main/install.sh | bash

set -eu

WORK_DIR=""

cleanup() {
    if [ -n "$WORK_DIR" ] && [ -d "$WORK_DIR" ]; then
        rm -rf "$WORK_DIR"
    fi
}

trap cleanup EXIT INT TERM

usage() {
    cat <<'EOF'
Install Ascension for Mac from GitHub.

Usage:
  install.sh [options]

Options:
  --dir <path>    Install directory (default: /Applications, falls back to ~/Applications)
  --ref <ref>     Git branch, tag, or commit to install (default: main)
  --repo <slug>   GitHub repository in owner/name format (default: Girdhar2007/AscensionForMac)
  --no-launch     Do not launch Ascension.app after installing
  -h, --help      Show this help message
EOF
}

log() {
    printf '==> %s\n' "$1"
}

fail() {
    printf 'Error: %s\n' "$1" >&2
    exit 1
}

main() {
    REPO="${ASCENSION_REPO:-Girdhar2007/AscensionForMac}"
    REF="${ASCENSION_REF:-main}"
    INSTALL_DIR="${ASCENSION_INSTALL_DIR:-}"
    NO_LAUNCH="${ASCENSION_NO_LAUNCH:-0}"

    while [ $# -gt 0 ]; do
        case "$1" in
            --dir)
                [ $# -ge 2 ] || fail "--dir requires a path"
                INSTALL_DIR="$2"
                shift 2
                ;;
            --ref)
                [ $# -ge 2 ] || fail "--ref requires a branch, tag, or commit"
                REF="$2"
                shift 2
                ;;
            --repo)
                [ $# -ge 2 ] || fail "--repo requires owner/name"
                REPO="$2"
                shift 2
                ;;
            --no-launch)
                NO_LAUNCH=1
                shift
                ;;
            -h|--help)
                usage
                exit 0
                ;;
            *)
                fail "Unknown option: $1 (run with --help for usage)"
                ;;
        esac
    done

    if [ "$(uname -s)" != "Darwin" ]; then
        fail "Ascension is only supported on macOS."
    fi

    MACOS_VERSION="$(sw_vers -productVersion)"
    MACOS_MAJOR="${MACOS_VERSION%%.*}"
    if [ "$MACOS_MAJOR" -lt 26 ] 2>/dev/null; then
        fail "Ascension requires macOS 26 or newer (detected macOS $MACOS_VERSION)."
    fi

    if ! command -v swift >/dev/null 2>&1; then
        fail "Swift toolchain not found. Install Xcode or run 'xcode-select --install' and try again."
    fi

    if [ -z "$INSTALL_DIR" ]; then
        if [ -w "/Applications" ]; then
            INSTALL_DIR="/Applications"
        else
            INSTALL_DIR="$HOME/Applications"
            mkdir -p "$INSTALL_DIR"
        fi
    else
        mkdir -p "$INSTALL_DIR"
    fi

    WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/ascension-install.XXXXXX")"
    SRC_DIR="$WORK_DIR/src"
    mkdir -p "$SRC_DIR"

    ARCHIVE_URL="https://github.com/${REPO}/archive/${REF}.tar.gz"
    log "Downloading ${REPO} (${REF})..."
    if curl -fsSL "$ARCHIVE_URL" -o "$WORK_DIR/source.tar.gz"; then
        tar -xzf "$WORK_DIR/source.tar.gz" -C "$SRC_DIR" --strip-components=1
    elif command -v git >/dev/null 2>&1; then
        log "Archive download failed; trying git clone..."
        git clone --depth 1 --branch "$REF" "https://github.com/${REPO}.git" "$SRC_DIR" \
            || git clone --depth 1 --branch "$REF" "git@github.com:${REPO}.git" "$SRC_DIR"
    else
        fail "Failed to download ${ARCHIVE_URL}"
    fi

    if [ ! -f "$SRC_DIR/scripts/build-app.sh" ]; then
        fail "Downloaded package is missing scripts/build-app.sh"
    fi

    log "Building Ascension.app (this may take a moment on first build)..."
    zsh "$SRC_DIR/scripts/build-app.sh"

    BUILT_APP="$SRC_DIR/build/Ascension.app"
    if [ ! -d "$BUILT_APP" ]; then
        fail "Build succeeded but $BUILT_APP was not found."
    fi

    TARGET_APP="${INSTALL_DIR%/}/Ascension.app"
    log "Installing to ${TARGET_APP}..."
    if [ -d "$TARGET_APP" ]; then
        pkill -x Ascension 2>/dev/null || true
        rm -rf "$TARGET_APP"
    fi

    ditto "$BUILT_APP" "$TARGET_APP"
    xattr -dr com.apple.quarantine "$TARGET_APP" 2>/dev/null || true

    log "Installed ${TARGET_APP}"
    if [ "$NO_LAUNCH" != "1" ]; then
        open "$TARGET_APP"
        log "Launched Ascension (look for the mountain icon in your menu bar)."
    fi
}

main "$@"
