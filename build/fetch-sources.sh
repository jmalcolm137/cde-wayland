#!/usr/bin/env bash
# fetch-sources.sh — clone the upstream sources (and fetch imake if missing).
#
# Reads pinned revisions from versions.lock. Idempotent: existing checkouts are
# updated to the pinned revision.
set -euo pipefail
source "$(dirname -- "${BASH_SOURCE[0]}")/lib.sh"

# shellcheck source=/dev/null
source "$PROJECT_ROOT/versions.lock"

log "CDE-on-Wayland source fetch"
printf '    cache : %s\n' "$CDE_CACHE"
printf '    xlib  : %s @ %s\n' "$XLIB_WAYLAND_REPO" "$XLIB_WAYLAND_REF"
printf '    cde   : %s @ %s\n' "$CDE_REPO" "$CDE_REF"
printf '    cow   : %s @ %s\n' "$COW_REPO" "$COW_REF"
printf '    river : %s @ %s\n' "$RIVER_REPO" "$RIVER_REF"

require_cmd git
mkdir -p "$CDE_CACHE/src"

# xlib-wayland lives in its own repository; only fetch it when we are not
# already pointed at a local checkout (e.g. a sibling working tree).
if [ ! -f "$XLIB_WAYLAND/meson.build" ]; then
    fetch_src "$XLIB_WAYLAND_REPO" "$XLIB_WAYLAND_REF" "$XLIB_WAYLAND"
else
    log "using local xlib-wayland checkout: $XLIB_WAYLAND"
fi

fetch_src "$CDE_REPO"   "$CDE_REF"   "$CDE_SRC"
fetch_src "$COW_REPO"   "$COW_REF"   "$COW_SRC"
fetch_src "$RIVER_REPO" "$RIVER_REF" "$RIVER_SRC"

# libXt and Open Motif are release tarballs, not repositories: they are built
# against the shim, so a distro copy cannot be used.  Download, verify and
# unpack them into the source cache.
fetch_tarball() {
    local name="$1" url="$2" sha="$3" dest="$4" version="$5"
    if [ -f "$dest/configure" ]; then
        ok "$name $version already unpacked in $dest"
        return 0
    fi
    log "fetching $name $version"
    local tmp root
    tmp="$(mktemp -d)"
    curl -fsSL "$url" -o "$tmp/src.tar" || die "cannot download $url"
    echo "$sha  $tmp/src.tar" | sha256sum -c - >/dev/null 2>&1 || \
        die "$name: checksum mismatch for $url"
    tar -xf "$tmp/src.tar" -C "$tmp" || die "$name: cannot unpack the archive"
    root="$(find "$tmp" -mindepth 1 -maxdepth 1 -type d | head -1)"
    [ -n "$root" ] || die "$name: unexpected archive layout"
    mkdir -p "$dest"
    cp -a "$root/." "$dest/"
    rm -rf "$tmp"
    ok "$name $version unpacked in $dest"
}

require_cmd curl
fetch_tarball "libXt"      "$LIBXT_URL" "$LIBXT_SHA256" "$LIBXT_SRC" "$LIBXT_VERSION"
fetch_tarball "Open Motif" "$MOTIF_URL" "$MOTIF_SHA256" "$MOTIF_SRC" "$MOTIF_VERSION"

# ---------------------------------------------------------------------------
# Build tools missing on a minimal/modern host.  We do not require root: on a
# pacman-based system we unpack the package into $CDE_PREFIX/tools, which the
# build scripts add to PATH.
# ---------------------------------------------------------------------------

# rpcgen: CDE generates XDR/RPC stubs at build time (lib/csa, lib/tt).
ensure_rpcgen() {
    if command -v rpcgen >/dev/null 2>&1; then
        ok "system rpcgen found: $(command -v rpcgen)"
        return 0
    fi
    if [ -x "$CDE_PREFIX/tools/rpcgen" ]; then
        ok "rpcgen already unpacked in $CDE_PREFIX/tools"
        return 0
    fi
    if command -v pacman >/dev/null 2>&1; then
        local url tmp
        url="$(pacman -Sp --print-format '%l' rpcsvc-proto 2>/dev/null | head -1)"
        if [ -n "$url" ]; then
            log "unpacking rpcsvc-proto (rpcgen) into $CDE_PREFIX/tools"
            tmp="$(mktemp -d)"
            # Never execute a binary from the package unless its detached
            # pacman signature verifies against the local keyring.
            if command -v pacman-key >/dev/null 2>&1 &&
               curl -fsSL "$url" -o "$tmp/pkg.zst" &&
               curl -fsSL "$url.sig" -o "$tmp/pkg.zst.sig" &&
               pacman-key --verify "$tmp/pkg.zst.sig" "$tmp/pkg.zst" \
                   >/dev/null 2>&1 &&
               tar --zstd -xf "$tmp/pkg.zst" -C "$tmp"; then
                mkdir -p "$CDE_PREFIX/tools"
                cp -a "$tmp/usr/bin/." "$CDE_PREFIX/tools/" 2>/dev/null || true
                rm -rf "$tmp"
                [ -x "$CDE_PREFIX/tools/rpcgen" ] && ok "rpcgen unpacked" && return 0
            else
                rm -rf "$tmp"
                warn "could not verify rpcsvc-proto package signature; not unpacking it"
            fi
        fi
    fi
    warn "rpcgen not found and could not be unpacked automatically."
    warn "Install it (Arch: rpcsvc-proto) before build-cde.sh."
}

if command -v imake >/dev/null 2>&1; then
    ok "system imake found: $(command -v imake)"
else
    ok "no system imake; CDE's bundled imake will be bootstrapped (build-cde.sh)."
fi

ensure_rpcgen
ok "sources ready"
