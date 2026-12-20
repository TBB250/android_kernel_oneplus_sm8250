#!/usr/bin/env bash
# prepare.sh - set up (or remove) the BakaSU/KernelSU integration for this tree.
#
# The kernel sources are kept clean: KernelSU/ is never committed. This script
# can integrate an upstream BakaSU checkout on demand and optionally apply the
# local patch set from patches/bakasu/ (SUSFS 4.19 fixes and the Kconfig sync).
#
# Usage:
#   ./prepare.sh                             # interactive
#   ./prepare.sh bakasu [--ref REF] [--patches|--no-patches]
#   ./prepare.sh noksu
#   ./prepare.sh cleanup [--force]
#
# Environment:
#   BAKASU_REPO   git URL                (default: https://github.com/Baka-SU/BakaSU)
#   BAKASU_REF    commit/tag/branch      (default: main)
#   BAKASU_PATCHES  1/0                  (default: 1)

set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
cd "$SCRIPT_DIR"

BAKASU_REPO="${BAKASU_REPO:-https://github.com/Baka-SU/BakaSU}"
# Track BakaSU main by default; pass --ref/BAKASU_REF for a pinned commit.
BAKASU_DEFAULT_REF="main"
BAKASU_REF="${BAKASU_REF:-$BAKASU_DEFAULT_REF}"
BAKASU_PATCHES="${BAKASU_PATCHES:-1}"
PATCH_DIR="$SCRIPT_DIR/patches/bakasu"

BLUE='\033[0;34m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
NOCOL='\033[0m'

die() { echo -e "${RED}prepare.sh: $*${NOCOL}" >&2; exit 1; }
info() { echo -e "${GREEN}[+] $*${NOCOL}"; }
warn() { echo -e "${YELLOW}[!] $*${NOCOL}"; }

usage() {
	cat <<EOF
Usage: $0 [bakasu|noksu|cleanup] [options]

Commands:
  bakasu                  Integrate BakaSU (KernelSU) into the kernel tree.
  noksu                   Remove the BakaSU integration lines (keeps KernelSU/).
  cleanup                 Remove the integration and delete KernelSU/ (--force).

Options:
  --ref REF               BakaSU commit/tag/branch (default: $BAKASU_DEFAULT_REF).
  --patches               Apply patches/bakasu/*.patch (default).
  --no-patches            Do not apply the local BakaSU patches.
  --force                 Do not ask for confirmation (cleanup).
  -h, --help              Show this help.

Examples:
  ./prepare.sh bakasu
  ./prepare.sh bakasu --ref main --no-patches
  ./prepare.sh noksu
EOF
}

# ---------------------------------------------------------------------------
# helpers
# ---------------------------------------------------------------------------

remove_integration() {
	if [[ -L drivers/kernelsu ]]; then
		rm -f -- drivers/kernelsu
		info "removed drivers/kernelsu symlink"
	fi

	# setup.sh used to create this broken leftover; drop it if present.
	if [[ -L KernelSU/kernel/kernel ]]; then
		rm -f -- KernelSU/kernel/kernel
	fi

	if grep -q "kernelsu" drivers/Makefile 2>/dev/null; then
		sed -i '/kernelsu/d' drivers/Makefile
		info "reverted drivers/Makefile"
	fi

	if grep -q 'drivers/kernelsu/Kconfig' drivers/Kconfig 2>/dev/null; then
		sed -i '\#source "drivers/kernelsu/Kconfig"#d' drivers/Kconfig
		info "reverted drivers/Kconfig"
	fi
}

apply_patches() {
	[[ -d "$PATCH_DIR" ]] || { warn "no patch directory ($PATCH_DIR), skipping"; return 0; }

	shopt -s nullglob
	local patches=("$PATCH_DIR"/*.patch)
	shopt -u nullglob
	(( ${#patches[@]} )) || { warn "no patches found in $PATCH_DIR"; return 0; }

	local p
	for p in "${patches[@]}"; do
		if git -C KernelSU apply --reverse --check "$p" >/dev/null 2>&1; then
			info "already applied: $(basename "$p")"
		elif git -C KernelSU apply --check "$p" >/dev/null 2>&1; then
			git -C KernelSU apply --whitespace=nowarn "$p"
			info "applied: $(basename "$p")"
		else
			warn "cannot apply $(basename "$p")"
			warn "the upstream BakaSU tree probably changed; use --no-patches or update patches/bakasu/"
			return 1
		fi
	done
}

integrate() {
	command -v git >/dev/null || die "git is required"

	if [[ ! -d KernelSU/.git ]]; then
		info "cloning $BAKASU_REPO"
		rm -rf -- KernelSU
		git clone --no-checkout "$BAKASU_REPO" KernelSU
	fi

	info "fetching BakaSU refs"
	git -C KernelSU fetch --tags --prune origin

	local commit
	# Prefer the freshly fetched remote branch when a branch name was given,
	# otherwise fall back to tags/commits/local refs.
	if git -C KernelSU show-ref --verify --quiet "refs/remotes/origin/${BAKASU_REF}"; then
		commit="$(git -C KernelSU rev-parse --verify "refs/remotes/origin/${BAKASU_REF}^{commit}")"
	else
		commit="$(git -C KernelSU rev-parse --verify "${BAKASU_REF}^{commit}" 2>/dev/null)" ||
			die "BakaSU ref not found: $BAKASU_REF"
	fi
	info "checking out $BAKASU_REF ($commit)"
	git -C KernelSU checkout --detach --force "$commit"

	# Keep local modifications out of the way of a later re-run.
	if [[ -L KernelSU/kernel/kernel ]]; then
		rm -f -- KernelSU/kernel/kernel
	fi

	ln -sfn "$(realpath --relative-to=drivers KernelSU/kernel)" drivers/kernelsu
	info "created drivers/kernelsu symlink"

	if ! grep -q "kernelsu" drivers/Makefile; then
		printf '\nobj-$(CONFIG_KSU) += kernelsu/\n' >> drivers/Makefile
		info "patched drivers/Makefile"
	fi
	if ! grep -q 'source "drivers/kernelsu/Kconfig"' drivers/Kconfig; then
		sed -i '/^endmenu/i source "drivers/kernelsu/Kconfig"' drivers/Kconfig
		info "patched drivers/Kconfig"
	fi

	if [[ "$BAKASU_PATCHES" == "1" ]]; then
		apply_patches || die "patch set could not be applied (see above)"
	else
		info "local BakaSU patches disabled (--no-patches)"
	fi
}

# ---------------------------------------------------------------------------
# argument parsing
# ---------------------------------------------------------------------------

MODE=""
FORCE=0

if [[ $# -eq 0 ]]; then
	echo -e "${BLUE}=== BakaSU integration setup ===${NOCOL}"
	read -rp "Integrate BakaSU (KernelSU)? [y/N]: " ans
	if [[ "${ans,,}" =~ ^(y|yes|д|да)$ ]]; then
		MODE="bakasu"
		read -rp "BakaSU ref [$BAKASU_DEFAULT_REF]: " ans_ref
		[[ -n "$ans_ref" ]] && BAKASU_REF="$ans_ref"
		read -rp "Apply local patches/bakasu patches? [Y/n]: " ans_patches
		if [[ "${ans_patches,,}" =~ ^(n|no|н|нет)$ ]]; then
			BAKASU_PATCHES=0
		else
			BAKASU_PATCHES=1
		fi
	elif [[ "${ans,,}" =~ ^(n|no|н|нет)$ ]] || [[ -z "$ans" ]]; then
		MODE="noksu"
	fi
else
	case "$1" in
		-h|--help) usage; exit 0 ;;
	esac
	MODE="$1"
	shift
	while [[ $# -gt 0 ]]; do
		case "$1" in
			--ref)          BAKASU_REF="${2:?--ref needs a value}"; shift 2 ;;
			--patches)      BAKASU_PATCHES=1; shift ;;
			--no-patches)   BAKASU_PATCHES=0; shift ;;
			--force)        FORCE=1; shift ;;
			-h|--help)      usage; exit 0 ;;
			*)              die "unknown option: $1 (try --help)" ;;
		esac
	done
fi

case "$MODE" in
	bakasu)
		integrate
		;;
	noksu)
		remove_integration
		info "BakaSU integration removed; the kernel builds without KSU"
		;;
	cleanup)
		if (( ! FORCE )); then
			read -rp "Delete KernelSU/ and remove integration? [y/N]: " ans
			[[ "${ans,,}" =~ ^(y|yes|д|да)$ ]] || die "aborted"
		fi
		remove_integration
		rm -rf -- KernelSU
		info "KernelSU/ deleted"
		;;
	"")
		die "no action selected"
		;;
	*)
		usage >&2
		die "unknown command: $MODE"
		;;
esac
