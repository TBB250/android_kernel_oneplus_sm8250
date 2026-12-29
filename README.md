# OnePlus 9R (kona / SM8250) — Linux 4.19.325 kernel, ColorOS 17 port

Custom kernel tree for the OnePlus 9R (codename `lemonades`, Qualcomm `kona` /
SM8250) running the ColorOS 17 port, based on the Linux 4.19.325 sources from
[`toraidl/android_kernel_oneplus_sm8250`](https://github.com/toraidl/android_kernel_oneplus_sm8250)
(`bpf-5.15-backport` branch).

The tree can be built as a plain kernel, with [BakaSU](https://github.com/Baka-SU/BakaSU)
(KernelSU fork), and/or with [SUSFS](https://gitlab.com/simonpunk/susfs4ksu).

## Features

* **Linux 4.19.325** with the ColorOS 17 / Android 17 userspace patches from
  the base tree.
* **BakaSU (KernelSU)** integration, manual-hook based.
* **SUSFS v2.4.0** (`NON-GKI`) backport from the `5.10-android12` branch,
  including priority/UID filters, `SUS_PATH_UID_FILTER`, open redirect,
  sus map, kstat/mount spoofing, cmdline spoofing and symbol hiding.
* **`close_range(2)` backport** (Linux 5.9 → 4.19). Required on Android 17:
  bionic's `posix_spawn()` calls `close_range(3, ~0U, CLOSE_RANGE_CLOEXEC)`
  when `POSIX_SPAWN_CLOEXEC_DEFAULT` is set, and `netd` uses that path to
  start `dnsmasq`. Without the syscall the child exits with code 127 before
  `exec`, which breaks the Wi-Fi hotspot.
* **`CAP_CHECKPOINT_RESTORE` backport** so Android's freezer/checkpoint code
  keeps working on 4.19.
* **KVM/ARM virtualization** (`CONFIG_KVM=y`, `CONFIG_VIRTUALIZATION=y`) for
  running virtual machines on the device.
* **dm-bow** (`CONFIG_DM_BOW=y`) device-mapper target, needed by DSU
  sideloader.
* **NoMount** (`CONFIG_NOMOUNT=y`) path redirection/virtual file injection
  without mounting filesystems.
* **Baseband-guard** (`CONFIG_BBG=y`, LSM `baseband_guard`) protection against
  accidental or malicious writes to baseband/boot/recovery partitions.
* **AnyKernel3** package output, ready to flash from a recovery/kernel manager.
* **Optional `bonus` / `bonus-uv` flavours** with a balanced scheduler/zram
  profile, an experimental GPU overclock level and optional GPU undervolt,
  all controlled at runtime through SmartPack Kernel Manager (`sysfs`).
  See [`BONUSCONFIG.md`](BONUSCONFIG.md).
* Reproducible build scripts and GitHub Actions workflows.

## Requirements

* Linux x86_64 host (or a GitHub Actions runner) with ~15 GB of free disk
  space and at least 4 GB of RAM.
* `git`, `curl`, `bc`, `bison`, `flex`, `cpio`, `perl`, `python3`,
  `libssl-dev`, `libelf-dev`, `rsync`, `zip`, `7zip` (`7za`/`7z`),
  `ccache` (optional but recommended), a host `gcc`, and the arm64
  cross-binutils (`aarch64-linux-gnu-`).
* Clang is downloaded automatically on the first build
  (`clang-10` into the directory next to the kernel tree, or `CLANG_DIR`).

On Debian/Ubuntu:

```bash
sudo apt-get install -y build-essential bc bison flex cpio perl python3 \
    libssl-dev libelf-dev rsync zip p7zip-full ccache curl git \
    gcc-aarch64-linux-gnu binutils-aarch64-linux-gnu
```

## Building

The build script is interactive when called without arguments:

```bash
./build.sh
```

Non-interactive examples:

```bash
# Plain 4.19 kernel, no root manager
./build.sh noksu

# BakaSU (KernelSU), no SUSFS
./build.sh bakasu

# BakaSU + SUSFS
./build.sh bakasu susfs

# A specific BakaSU commit/tag/branch
BAKASU_REF=main ./build.sh bakasu susfs

# Experimental tweaks (GPU OC level, schedutil/zram profile)
./build.sh bakasu susfs bonus

# Same, plus GPU undervolting
./build.sh bakasu susfs bonus-uv

# Faster rebuilds
JOBS=$(nproc) ./build.sh bakasu susfs
```

The result is written to the repository root:

```
OP9R-4.19.325-<FLAVOR>-<YYYYMMDD-HHMMSS>.zip
```

`<FLAVOR>` is `NOKSU`, `BAKASU` or `BAKASU-SUSFS`, with optional `-BONUS`
and `-BONUS-UV` suffixes for the experimental profile described in
[`BONUSCONFIG.md`](BONUSCONFIG.md). The archive is an AnyKernel3 package
containing the kernel `Image`; the device's own DTB/DTBO are preserved on
purpose.

Useful environment variables:

| Variable | Default | Meaning |
|---|---|---|
| `KERNEL_DEFCONFIG` | `vendor/kona-perf_defconfig` | Defconfig to build |
| `CLANG_DIR` | `../clang-10` | Clang toolchain location |
| `CROSS_COMPILE` | `aarch64-linux-gnu-` | Cross binutils prefix |
| `JOBS` | `nproc` | Parallel make jobs |
| `CCACHE_DIR` | `$HOME/.ccache-op9r` | ccache directory |
| `CCACHE_MAXSIZE` | `25G` | ccache size limit |
| `BAKASU_REF` | `main` | BakaSU revision |
| `BAKASU_REPO` | `https://github.com/Baka-SU/BakaSU` | BakaSU git URL |
| `BAKASU_PATCHES` | `1` | Apply `patches/bakasu/*.patch` |
| `BONUS` | unset | Same as the `bonus` argument |
| `BONUS_UV` | unset | Same as `bonus-uv` (implies `BONUS`) |

## BakaSU integration (`prepare.sh`)

`KernelSU/` is **not** part of this repository (it is ignored by git). The
`prepare.sh` script fetches an upstream BakaSU checkout and wires it into the
tree, or removes that wiring again:

```bash
./prepare.sh                 # interactive
./prepare.sh bakasu          # clone/checkout BakaSU + patch drivers
./prepare.sh bakasu --ref main --no-patches
./prepare.sh noksu           # remove drivers/ integration, keep KernelSU/
./prepare.sh cleanup         # remove integration and delete KernelSU/
```

The local patch set in `patches/bakasu/` is applied on top of the BakaSU
checkout (default: `main`):

* `0001…` — guard a `NULL` filename in the `execveat` init path and quiet a
  noisy `setresuid` log.

Pass `--no-patches` if you want a pristine upstream BakaSU tree. If the patch
no longer applies because upstream changed, update the file in
`patches/bakasu/` or build with `--no-patches`.

`build.sh` calls `prepare.sh` automatically, so a plain
`./build.sh bakasu susfs` is enough for a normal build.

## Flashing

The generated zip is an AnyKernel3 package. Flash it with your usual tool:
a custom recovery (sideload/install), KernelSU/`AnyKernel` flasher app, or
`adb sideload`.

> **Warning:** always keep a backup of the `boot` partition and make sure you
> flash to the correct slot (`boot_a`/`boot_b`). Replacing the boot image is
> always at your own risk.

## GitHub Actions

Several workflows build every flavor and upload the AnyKernel zip as a build
artifact:

| Workflow | Flavor | Trigger |
|---|---|---|
| `.github/workflows/build-noksu.yml` | `noksu` | manual / `v*` tag |
| `.github/workflows/build-bakasu.yml` | `bakasu` | manual / `v*` tag |
| `.github/workflows/build-bakasu-susfs.yml` | `bakasu susfs` | manual / `v*` tag |
| `.github/workflows/build-noksu-bonus.yml` | `noksu bonus` | manual / `v*` tag |
| `.github/workflows/build-bakasu-bonus.yml` | `bakasu bonus` | manual / `v*` tag |
| `.github/workflows/build-bakasu-susfs-bonus.yml` | `bakasu susfs bonus` | manual / `v*` tag |
| `.github/workflows/build-bakasu-susfs-bonus-uv.yml` | `bakasu susfs bonus-uv` | manual / `v*` tag |

All of them call the reusable `.github/workflows/build-kernel.yml`. The
toolchain and ccache are cached between runs. Download the `OP9R-…-<flavor>`
artifact from the workflow run.

## Updating SUSFS

The SUSFS core files (`fs/susfs.c`, `include/linux/susfs*.h`) and the 4.19
adaptations are maintained by `update-susfs.sh`:

```bash
./update-susfs.sh v2.5.0   # or any tag/commit; no argument = latest origin
```

The script clones `susfs4ksu` into `susfs4ksu/` on first use (git-ignored),
copies the canonical sources, re-applies the parts of the upstream patch that
are applied automatically, and leaves the rest of the hooks for manual review.
See [`susfs5.10-4.19fork.md`](susfs5.10-4.19fork.md) for the full porting
notes.

## Repository layout

```
arch/arm64/configs/vendor/kona-perf_defconfig   kernel configuration
arch/arm64/configs/vendor/kona-perf-bonus*.config  bonus flavour fragments
build.sh                                        build + AnyKernel packaging
prepare.sh                                      BakaSU/KernelSU integration
update-susfs.sh                                 SUSFS update helper
patches/bakasu/                                 local BakaSU patch set
patches/bonus/                                  GPU overclock/undervolt patch
anykernel/                                      AnyKernel3 template
fs/susfs.c, include/linux/susfs*.h              SUSFS v2.4.0 core
fs/nomount/                                     NoMount kernel module (built-in)
security/baseband-guard/                        Baseband-guard LSM (built-in)
include/uapi/linux/close_range.h, fs/file.c     close_range(2) backport
collect_*.sh                                    on-device diagnostic helpers
BONUSCONFIG.md                                  bonus flavour documentation
susfs5.10-4.19fork.md                           SUSFS port documentation (EN)
susfs5.10-4.19forkrussian.md                    SUSFS port documentation (RU copy)
```

## Credits

* Base kernel: [`toraidl/android_kernel_oneplus_sm8250`](https://github.com/toraidl/android_kernel_oneplus_sm8250).
* Root manager: [BakaSU](https://github.com/Baka-SU/BakaSU) (KernelSU fork).
* SUSFS: [simonpunk/susfs4ksu](https://gitlab.com/simonpunk/susfs4ksu).
* NoMount: [maxsteeel/nomount](https://github.com/maxsteeel/nomount).
* Baseband-guard: [vc-teahouse/Baseband-guard](https://github.com/vc-teahouse/Baseband-guard).
* AnyKernel3: [osm0sis/AnyKernel3](https://github.com/osm0sis/AnyKernel3).
* Clang-10 builds: [ZyCromerZ/Clang](https://github.com/ZyCromerZ/Clang).
* `close_range(2)` and `CAP_CHECKPOINT_RESTORE` backports follow the upstream
  Linux and AOSP implementations.
* Antman: [Neutron-Toolchains/antman](https://github.com/Neutron-Toolchains/antman/tree/main)

## AI disclosure

Parts of this repository were developed with the help of a generative AI
coding assistant: the SUSFS 4.19 backport review, the `close_range(2)` and
`CAP_CHECKPOINT_RESTORE` backports, build/CI scripts, and documentation were
prepared with AI assistance. All changes were built and tested on a real
device, but you should still review the code before using it.

## License

The kernel source is licensed under the GNU General Public License v2.0
(see `COPYING`), except where individual files state otherwise.
