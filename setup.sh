#!/usr/bin/env bash
# Idempotent setup of the NixOS / home-manager development environment
# in the Muse VM. Safe to re-run after VM replacement.
#
# Layout (all under ~/workspace/dev, which persists):
#   nix-root/          -> bind-mounted on /nix (the Nix store)
#   nixos-base/        -> clone of impure0xntk/nixos-base
#   home-manager-base/ -> clone of impure0xntk/home-manager-base
#   muse-nix-env/         -> this directory (setup, env, test host flake)
#
# Key VM facts (verified 2026-12-31):
#   - root, but mount namespaces are private per exec call, so the
#     /nix bind mount must be redone in every shell -> source env.sh
#   - /nix as a symlink is rejected by Nix; a bind mount works
#   - build sandbox namespaces are unavailable -> sandbox = false
#   - no nixbld group -> build-users-group =
#   - no /dev/kvm -> QEMU tests run with TCG (slow)
set -euo pipefail

ENV_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEV="$(dirname "$ENV_DIR")"
mkdir -p "$DEV" "$DEV/nix-root" "$ENV_DIR"

# 1. nix.conf (must exist before the installer runs its first build)
mkdir -p "$HOME/.config/nix"
cat > "$HOME/.config/nix/nix.conf" <<'EOF'
experimental-features = nix-command flakes
build-users-group =
sandbox = false
max-jobs = auto
EOF

# 2. /nix bind mount (per-shell; env.sh does the same)
mkdir -p /nix
mountpoint -q /nix 2>/dev/null || mount --bind "$DEV/nix-root" /nix

# 3. Nix itself (single-user). Skipped if the profile already works.
if [ -x "$HOME/.nix-profile/bin/nix" ] && "$HOME/.nix-profile/bin/nix" --version >/dev/null 2>&1; then
  echo "nix already installed: $("$HOME/.nix-profile/bin/nix" --version)"
else
  echo "installing Nix (single-user)..."
  curl -fsSL https://nixos.org/nix/install | sh -s -- --no-daemon
fi
export PATH="$HOME/.nix-profile/bin:$PATH"
nix --version

# 4. Repositories (clone once; never pull automatically to avoid
#    clobbering local development state)
for repo in nixos-base home-manager-base; do
  if [ -d "$DEV/$repo/.git" ]; then
    echo "$repo already cloned ($(git -C "$DEV/$repo" log -1 --format=%h))"
  else
    git clone "https://github.com/impure0xntk/$repo" "$DEV/$repo"
  fi
done

# 5. xattr shim (see no-xattr-remove.c): network-fetched files carry
#    unremovable user.hatch_tainted* xattrs; Nix aborts without this.
if [ ! -f "$ENV_DIR/no-xattr-remove.so" ]; then
  gcc -shared -fPIC -o "$ENV_DIR/no-xattr-remove.so" "$ENV_DIR/no-xattr-remove.c"
  echo "built no-xattr-remove.so"
fi

echo
echo "done. In every new shell run:"
echo "  source $ENV_DIR/env.sh"
echo "then e.g.:"
echo "  cd $ENV_DIR/host && nix build .#nixosConfigurations.testhost.config.system.build.toplevel"
