#!/usr/bin/env bash
set -euo pipefail

# Fast rebuild without ckeaning out/ dir

KERNEL_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
MAIN_DIR="$(dirname -- "$KERNEL_DIR")"
cd "$KERNEL_DIR"

CLANG_DIR="${CLANG_DIR:-$MAIN_DIR/clang-10}"
CROSS_COMPILE="${CROSS_COMPILE:-aarch64-linux-gnu-}"
JOBS="${JOBS:-$(nproc --all)}"

export PATH="$CLANG_DIR/bin:$PATH"
export ARCH=arm64
export SUBARCH=arm64
export USE_CCACHE=1
export CCACHE_DIR="${CCACHE_DIR:-$HOME/.ccache-op9r}"
export CCACHE_MAXSIZE="${CCACHE_MAXSIZE:-25G}"
export CCACHE_COMPRESS=1
export CCACHE_COMPILERCHECK=content
export KBUILD_COMPILER_STRING="$($CLANG_DIR/bin/clang --version | head -n 1 | perl -pe 's/\(http.*?\)//gs' | sed -e 's/  */ /g' -e 's/[[:space:]]*$//')"

CC="ccache clang"
HOSTCC="ccache gcc"
HOSTCXX="ccache g++"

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
BUILD_TIME="$(date '+%Y%m%d-%H%M%S')"
PACKAGE="$KERNEL_DIR/OP9R-4.19.325-BAKASU-SUSFS-${BUILD_TIME}.zip"
PACKAGE_DIR="$(mktemp -d /tmp/op9r-package.XXXXXX)"
trap 'rm -rf "$PACKAGE_DIR"' EXIT

cp -f -- "$ZIMAGE_DIR/Image" "$PACKAGE_DIR/Image"
cp -a -- anykernel/. "$PACKAGE_DIR/"
(cd "$PACKAGE_DIR" && 7za a -mx9 "$PACKAGE" .)
echo "AnyKernel package ready: $PACKAGE"
