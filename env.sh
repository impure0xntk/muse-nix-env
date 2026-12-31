# source this in every shell that uses nix (mount namespaces are per-exec in this VM)
ENV_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
DEV="$(dirname "$ENV_DIR")"
mkdir -p "$DEV/nix-root" /nix 2>/dev/null
mountpoint -q /nix 2>/dev/null || mount --bind "$DEV/nix-root" /nix
export PATH="$HOME/.nix-profile/bin:$PATH"
# VM taints network-fetched files with unremovable xattrs; Nix aborts
# when canonicalising store paths without this shim (see .c source).
[ -f "$ENV_DIR/no-xattr-remove.so" ] && export LD_PRELOAD="$ENV_DIR/no-xattr-remove.so${LD_PRELOAD:+:$LD_PRELOAD}"
# Builders that chmod downloaded/unpacked files fail with EPERM on the
# tainted home filesystem; build on tmpfs instead.
mkdir -p /tmp/nix-builds
mountpoint -q /tmp/nix-builds 2>/dev/null || mount -t tmpfs -o size=4G,mode=755 tmpfs /tmp/nix-builds 2>/dev/null || true
export NIX_CONFIG="build-dir = /tmp/nix-builds"
