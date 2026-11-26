#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
KERNEL_DIR="$SCRIPT_DIR"
MAIN_DIR="$(dirname -- "$KERNEL_DIR")"
cd "$KERNEL_DIR"

KERNEL_DEFCONFIG="${KERNEL_DEFCONFIG:-vendor/kona-perf_defconfig}"
CLANG_DIR="${CLANG_DIR:-$MAIN_DIR/clang-10}"
CROSS_COMPILE="${CROSS_COMPILE:-aarch64-linux-gnu-}"
JOBS="${JOBS:-$(nproc --all)}"
BAKASU_PATCHES="${BAKASU_PATCHES:-1}"

BLUE='\033[0;34m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NOCOL='\033[0m'

BAKASU_ENABLED=""
BAKASU_REF=""
SUSFS_ENABLED=""
BAKASU_BACKUP_DIR=""
BAKASU_LINK_STATE="absent"
BAKASU_LINK_TARGET=""
PACKAGE_DIR=""

usage() {
	cat <<EOF
Usage: $0 [noksu | bakasu [commit|tag] [susfs]]

Build the OnePlus 9R (lemonades) kernel and create an AnyKernel package.
If run without arguments, the script will interactively ask for options.

  noksu                       Build the kernel without BakaSU.
  bakasu [commit|tag]         Integrate BakaSU via prepare.sh (default: pinned ref).
  susfs                       Enable SUSFS options (can be passed after bakasu).
  -h, --help                  Show this help.

Environment overrides:
  KERNEL_DEFCONFIG, CLANG_DIR, CROSS_COMPILE, JOBS, BAKASU_REF,
  BAKASU_REPO, BAKASU_PATCHES (1/0), CCACHE_DIR, CCACHE_MAXSIZE
EOF
}

die() {
	echo "build_op9r.sh: $*" >&2
	exit 1
}

cleanup_bakasu() {
	local rc=$?
	set +e

	if [[ -n "$BAKASU_BACKUP_DIR" ]]; then
		cp -f -- "$BAKASU_BACKUP_DIR/Makefile" drivers/Makefile
		cp -f -- "$BAKASU_BACKUP_DIR/Kconfig" drivers/Kconfig

		case "$BAKASU_LINK_STATE" in
		absent)
			if [[ -L drivers/kernelsu ]]; then
				rm -- drivers/kernelsu
			fi
			;;
		link)
			if [[ -L drivers/kernelsu ]]; then
				rm -- drivers/kernelsu
			fi
			ln -s -- "$BAKASU_LINK_TARGET" drivers/kernelsu
			;;
		esac

		rm -f -- "$BAKASU_BACKUP_DIR/Makefile" "$BAKASU_BACKUP_DIR/Kconfig"
		rmdir -- "$BAKASU_BACKUP_DIR" 2>/dev/null || true
		BAKASU_BACKUP_DIR=""
	fi

	if [[ -n "$PACKAGE_DIR" ]]; then
		find "$PACKAGE_DIR" -depth -delete 2>/dev/null || true
		PACKAGE_DIR=""
	fi

	exit "$rc"
}
trap cleanup_bakasu EXIT

# Разбор аргументов командной строки (если переданы)
if [[ $# -gt 0 ]]; then
	case "$1" in
		-h|--help)
			usage
			exit 0
			;;
		noksu)
			BAKASU_ENABLED=0
			SUSFS_ENABLED=0
			;;
		bakasu|ksu|resukisu)
			BAKASU_ENABLED=1
			shift
			while [[ $# -gt 0 ]]; do
				case "$1" in
					susfs)
						SUSFS_ENABLED=1
						;;
					nosusfs)
						SUSFS_ENABLED=0
						;;
					*)
						BAKASU_REF="$1"
						;;
				esac
				shift
			done
			[[ -z "$SUSFS_ENABLED" ]] && SUSFS_ENABLED=0
			;;
		*)
			usage >&2
			exit 2
			;;
	esac
fi

# Интерактивный опрос, если параметры не заданы при запуске
if [[ -z "$BAKASU_ENABLED" ]]; then
	echo -e "${BLUE}=== Настройка сборки ядра для OnePlus 9R ===${NOCOL}"
	read -rp "Включить BakaSU (KernelSU)? [y/N]: " ans_ksu
	if [[ "${ans_ksu,,}" =~ ^(y|yes|д|да)$ ]]; then
		BAKASU_ENABLED=1
		read -rp "Укажите ветку, тег или коммит BakaSU [по умолчанию: pinned]: " ans_ref
		if [[ -n "$ans_ref" ]]; then
			BAKASU_REF="$ans_ref"
		fi

		read -rp "Включить поддержку SUSFS? (требуются вшитые патчи SUSFS в ядре!) [y/N]: " ans_susfs
		if [[ "${ans_susfs,,}" =~ ^(y|yes|д|да)$ ]]; then
			SUSFS_ENABLED=1
		else
			SUSFS_ENABLED=0
		fi
	else
		BAKASU_ENABLED=0
		SUSFS_ENABLED=0
	fi
fi

# Формирование имени сборки (FLAVOR)
if (( BAKASU_ENABLED )); then
	if (( SUSFS_ENABLED )); then
		BUILD_FLAVOR="BAKASU-SUSFS"
	else
		BUILD_FLAVOR="BAKASU"
	fi
else
	BUILD_FLAVOR="NOKSU"
fi

# Скачивание Clang-10 при необходимости
if [[ ! -x "$CLANG_DIR/bin/clang" ]]; then
	mkdir -p -- "$CLANG_DIR"
	pushd "$CLANG_DIR" >/dev/null
	if [[ ! -s Clang-10-link.txt ]]; then
		curl -fsSL --retry 3 \
			-o Clang-10-link.txt \
			https://raw.githubusercontent.com/ZyCromerZ/Clang/main/Clang-10-link.txt
	fi
	clang_link="$(tr -d '\r\n' < Clang-10-link.txt)"
	[[ "$clang_link" == https://* ]] || die "invalid Clang archive URL"
	clang_archive="${clang_link##*/}"
	curl -fL --retry 3 -o "$clang_archive" "$clang_link"
	tar -xf "$clang_archive"
	popd >/dev/null
fi

export PATH="$CLANG_DIR/bin:$PATH"
export ARCH=arm64
export SUBARCH=arm64
export USE_CCACHE=1
export KBUILD_COMPILER_STRING="$($CLANG_DIR/bin/clang --version | head -n 1 | perl -pe 's/\(http.*?\)//gs' | sed -e 's/  */ /g' -e 's/[[:space:]]*$//')"

# ---- ccache -------------------------------------------------------------
# Shared compiler cache: survives "make clean" and fresh out/ dirs, makes
# rebuilds several times faster. Override CCACHE_DIR / CCACHE_MAXSIZE if needed.
export CCACHE_DIR="${CCACHE_DIR:-$HOME/.ccache-op9r}"
export CCACHE_MAXSIZE="${CCACHE_MAXSIZE:-25G}"
export CCACHE_COMPRESS=1
export CCACHE_COMPILERCHECK=content
mkdir -p -- "$CCACHE_DIR"
if command -v ccache >/dev/null; then
	CC="ccache clang"
	HOSTCC="ccache gcc"
	HOSTCXX="ccache g++"
	echo -e "${GREEN}[+] ccache: $CCACHE_DIR (max $CCACHE_MAXSIZE)${NOCOL}"
else
	CC="clang"
	HOSTCC="gcc"
	HOSTCXX="g++"
	echo -e "${YELLOW}[!] ccache not found, building without cache${NOCOL}"
fi

command -v curl >/dev/null || die "curl is required"
command -v git >/dev/null || die "git is required"
if command -v 7za >/dev/null; then
	SEVENZIP="7za"
elif command -v 7z >/dev/null; then
	SEVENZIP="7z"
else
	die "7za or 7z is required for AnyKernel packaging"
fi
[[ -x ./scripts/config ]] || die "scripts/config is missing or not executable"
[[ -d ./anykernel ]] || die "anykernel directory is missing"
[[ -x ./prepare.sh ]] || die "prepare.sh is missing or not executable"

prepare_bakasu() {
	if ! git diff --quiet -- drivers/Makefile drivers/Kconfig; then
		# setup.sh is idempotent (it greps before adding), so pre-existing
		# local integration entries are fine; just keep them.
		echo -e "${YELLOW}[!] drivers/Makefile or drivers/Kconfig has local changes; keeping them (setup.sh will not duplicate entries).${NOCOL}"
	fi

	BAKASU_BACKUP_DIR="$(mktemp -d /tmp/op9r-bakasu.XXXXXX)"
	cp -f -- drivers/Makefile "$BAKASU_BACKUP_DIR/Makefile"
	cp -f -- drivers/Kconfig "$BAKASU_BACKUP_DIR/Kconfig"

	if [[ -L drivers/kernelsu ]]; then
		BAKASU_LINK_STATE="link"
		BAKASU_LINK_TARGET="$(readlink -- drivers/kernelsu)"
	elif [[ -e drivers/kernelsu ]]; then
		die "drivers/kernelsu exists and is not a symlink"
	fi

	if [[ -e KernelSU || -L KernelSU ]]; then
		if [[ ! -d KernelSU ]] || ! git -C KernelSU rev-parse --verify HEAD >/dev/null 2>&1; then
			die "KernelSU exists but is not a complete Git checkout; remove it manually and retry"
		fi
	fi

	local prepare_args=(bakasu)
	if [[ -n "$BAKASU_REF" ]]; then
		prepare_args+=(--ref "$BAKASU_REF")
	fi
	if [[ "$BAKASU_PATCHES" == "1" ]]; then
		prepare_args+=(--patches)
	else
		prepare_args+=(--no-patches)
	fi

	echo -e "${GREEN}**** Интеграция BakaSU (ref: ${BAKASU_REF:-pinned}) ****${NOCOL}"
	./prepare.sh "${prepare_args[@]}"

	git -C KernelSU rev-parse --verify 'HEAD^{commit}' >/dev/null ||
		die "unable to determine the checked out BakaSU commit"
}

if (( BAKASU_ENABLED )); then
	prepare_bakasu
else
	./prepare.sh noksu
fi

echo -e "$BLUE***********************************************"
echo "    BUILDING ONEPLUS 9R KERNEL ($BUILD_FLAVOR)"
echo "    DEFCONFIG: $KERNEL_DEFCONFIG"
echo -e "***********************************************$NOCOL"

make "$KERNEL_DEFCONFIG" O=out CC="$CC" HOSTCC="$HOSTCC" HOSTCXX="$HOSTCXX"

if (( BAKASU_ENABLED )); then
	./scripts/config --file out/.config --enable KSU --enable KSU_MANUAL_HOOK \
		--disable KSU_TRACEPOINT_HOOK
	if (( SUSFS_ENABLED )); then
		echo -e "${YELLOW}[+] Включение параметров SUSFS в .config...${NOCOL}"
		./scripts/config --file out/.config \
			--enable KSU_SUSFS \
			--enable KSU_SUSFS_SUS_PATH \
			--enable KSU_SUSFS_SUS_MOUNT \
			--enable KSU_SUSFS_SUS_KSTAT \
			--enable KSU_SUSFS_SPOOF_UNAME \
			--enable KSU_SUSFS_ENABLE_LOG \
			--enable KSU_SUSFS_HIDE_KSU_SUSFS_SYMBOLS \
			--enable KSU_SUSFS_SPOOF_CMDLINE_OR_BOOTCONFIG \
			--enable KSU_SUSFS_OPEN_REDIRECT \
			--enable KSU_SUSFS_SUS_MAP \
			--enable KSU_SUSFS_PRIORITY_UID_FILTER
	else
		./scripts/config --file out/.config --disable KSU_SUSFS
	fi
else
	# BakaSU's Kconfig has `config KSU default y`, so without this the
	# "noksu" flavor would still enable KSU (and fail on the default
	# TRACEPOINT hook choice, which is unsupported on 4.19).
	./scripts/config --file out/.config --disable KSU
fi

make olddefconfig O=out CC="$CC" HOSTCC="$HOSTCC" HOSTCXX="$HOSTCXX"

make -j"$JOBS" O=out \
	CC="$CC" \
	HOSTCC="$HOSTCC" \
	HOSTCXX="$HOSTCXX" \
	ARCH=arm64 \
	CROSS_COMPILE="$CROSS_COMPILE" \
	NM=llvm-nm \
	OBJDUMP=llvm-objdump \
	STRIP=llvm-strip

ZIMAGE_DIR="$KERNEL_DIR/out/arch/arm64/boot"
[[ -f "$ZIMAGE_DIR/Image" ]] || die "missing build artifact: $ZIMAGE_DIR/Image"

BUILD_TIME="$(date '+%Y%m%d-%H%M%S')"
PACKAGE="$KERNEL_DIR/OP9R-4.19.325-${BUILD_FLAVOR}-${BUILD_TIME}.zip"
PACKAGE_DIR="$(mktemp -d /tmp/op9r-package.XXXXXX)"

# Копируем ТОЛЬКО Image (без dtb и dtbo.img, чтобы сохранить родные таблицы устройства порта)
cp -f -- "$ZIMAGE_DIR/Image" "$PACKAGE_DIR/Image"
cp -a -- anykernel/. "$PACKAGE_DIR/"
rm -rf -- "$PACKAGE_DIR/.git" "$PACKAGE_DIR/.github"

(cd "$PACKAGE_DIR" && "$SEVENZIP" a -mx9 "$PACKAGE" .)
echo -e "${GREEN}AnyKernel package ready: $PACKAGE${NOCOL}"
