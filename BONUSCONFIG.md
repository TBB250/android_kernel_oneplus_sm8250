# Bonus flavour: extra performance and power tunables

The `bonus` flavours are an optional build of the same 4.19 kernel with a set
of extra configuration switches, an experimental GPU overclock level and an
optional GPU undervolt. Everything is still controlled through standard
`sysfs`, so it keeps working with **SmartPack Kernel Manager**, EX Kernel
Manager, Franco Kernel Manager, `sysfs` scripts or a plain root shell.

The stock build (`./build.sh noksu` / `./build.sh bakasu susfs`) is not
affected by anything described here. The bonus changes are applied from
`patches/bonus/` only for bonus builds and are reverted automatically when
`build.sh` exits.

## Build

```bash
# Balanced profile with the GPU overclock level, no undervolt
./build.sh bakasu susfs bonus
./build.sh bakasu bonus
./build.sh noksu bonus

# Same, plus GPU undervolt
./build.sh bakasu susfs bonus-uv
./build.sh bakasu bonus-uv

# Environment switches for the interactive mode
BONUS=1 BONUS_UV=1 ./build.sh
```

The package is named `OP9R-4.19.325-<FLAVOR>-BONUS[-UV]-<date>.zip` and can be
flashed with the same AnyKernel procedure as the normal builds.

GitHub Actions has matching workflows:

| Workflow | Flavor |
|---|---|
| `.github/workflows/build-noksu-bonus.yml` | `noksu bonus` |
| `.github/workflows/build-bakasu-bonus.yml` | `bakasu bonus` |
| `.github/workflows/build-bakasu-susfs-bonus.yml` | `bakasu susfs bonus` |
| `.github/workflows/build-bakasu-susfs-bonus-uv.yml` | `bakasu susfs bonus-uv` |

## What changes

### Kernel configuration (`kona-perf-bonus.config`)

| Option | Value | Why |
|---|---|---|
| `CONFIG_CPU_FREQ_DEFAULT_GOV_SCHEDUTIL` | `y` | Balanced default governor instead of `performance`; every other governor stays available and can be changed at runtime |
| `CONFIG_WQ_POWER_EFFICIENT_DEFAULT` | `y` | Unbound workqueues use power-efficient mode by default |
| `CONFIG_ZRAM_MEMORY_TRACKING` | `y` | Per-block accounting through debugfs |
| `CONFIG_NET_SCH_CAKE` | `y` | CAKE qdisc for tethering and bufferbloat control |
| `CONFIG_KGSL_GPU_OC` | `y` | Adds the extra GPU power level (see below) |
| `CONFIG_KGSL_GPU_OC_FREQ` | `670000000` | Frequency of that level (the highest GPU OPP on kona v2) |

`CONFIG_UCLAMP_TASK` is deliberately **not** enabled: this vendor tree uses
`schedtune` (`CONFIG_SCHED_TUNE`), which depends on `!UCLAMP_TASK` and provides
the boost interface used by OPLUS WALT. Enabling uclamp would disable
schedtune and break the scheduler build. Use the schedtune/`stune` controls
that the ROM already exposes if you need per-task boosts.

`bonus-uv` additionally enables:

| Option | Value | Why |
|---|---|---|
| `CONFIG_KGSL_GPU_UV` | `y` | Lower the GPU RPMh voltage table |
| `CONFIG_KGSL_GPU_UV_STEPS` | `1` | One RPMh voltage corner down |

### GPU overclock level

`patches/bonus/0001-kgsl-add-experimental-gpu-overclock-and-undervolt.patch`
adds an extra top entry to the kernel's GPU power-level table when — and only
when — the device firmware/devicetree already describes the requested
frequency in its GPU OPP table.

* The level reuses the bus and ACD settings of the previous top level.
* If the OPP is missing, the patch logs
  `GPU OC: 670000000 Hz is not in the OPP table, keeping the stock levels`
  and boot continues with the stock table.
* The existing `sysfs` interface is unchanged, so the overclocked frequency
  appears in `gpu_available_frequencies` and can be selected or reverted at
  runtime. **The frequency is not forced**: the GPU governor still scales
  between all levels and the device can be limited back to the stock maximum
  without rebooting.
* Devices that already ship 670 MHz as their stock top level (some speed
  bins) simply keep their table — no duplicate entry is added.
* The boot image shipped with the ColorOS 17 port already contains
  `gpu-opp-table_v2` with `opp-670000000` (`NOM_L1`), so a 587 MHz speed-bin
  device can really use the added level. Devices with speed bin 1 already
  have 670 MHz as their stock maximum.

### GPU undervolt (`bonus-uv`)

The GPU rail is voted by the GMU with an RPMh voltage level per GPU
frequency. The kernel builds that table from the OPP `opp-microvolt` values.
The patch moves every entry (except the sleep entry) down by
`CONFIG_KGSL_GPU_UV_STEPS` positions in the standard RPMh regulator level
table and never below `RPMH_REGULATOR_LEVEL_MIN_SVS`.

Notes:

* One step turns, for example, `NOM` (256) into `SVS_L2` (224) at 587 MHz,
  and `NOM_L1` (320) into `NOM` (256) at 670 MHz. The OPP is looked up in the
  level table, so the result is always a valid RPMh corner instead of an
  arbitrary intermediate number.
* `CONFIG_KGSL_GPU_UV_STEPS` is limited to 1–6. More than one step is
  increasingly likely to be unstable.
* There is no separate undervolt of the CPU clusters: on kona the CPU voltage
  is produced by the hardware DVFS/CPR block, and the `opp-microvolt` values
  in the kernel are only used for the energy model. Writing them does not
  change the regulator, so a CPU "undervolt" sysfs knob would be a lie. Use
  the GPU undervolt and, if needed, per-cluster frequency limits instead.
* Undervolting is applied when the GMU initializes (boot). If the device
  becomes unstable, flash the non-UV package or the stock boot image.

## Runtime controls

### CPU frequency and governor

```bash
# policy0 = little cluster, policy4/7 = big/prime on kona
ls /sys/devices/system/cpu/cpufreq/
cat /sys/devices/system/cpu/cpufreq/policy0/scaling_available_frequencies
cat /sys/devices/system/cpu/cpufreq/policy0/scaling_available_governors

# limit the little cluster to 1.8 GHz / set schedutil
echo 1804800 > /sys/devices/system/cpu/cpufreq/policy0/scaling_max_freq
echo schedutil > /sys/devices/system/cpu/cpufreq/policy0/scaling_governor
```

The same files exist for every policy (`policy0`, `policy4`, `policy7`).
`scaling_min_freq`, `scaling_max_freq` and `scaling_governor` are what
SmartPack writes when you move the frequency sliders.

### Disabling CPU cores

```bash
for cpu in 4 5 6 7; do echo 0 > /sys/devices/system/cpu/cpu$cpu/online; done
```

CPU0 cannot be offlined by design. Core control and thermal drivers may bring
cores back online when load or temperature changes; this is expected.

### GPU frequency, power level and thermal cap

All under `/sys/class/kgsl/kgsl-3d0/`:

| File | Meaning |
|---|---|
| `gpu_available_frequencies` | Frequencies exposed by the current speed bin (with OC: includes 670000000) |
| `gpuclk` | Current GPU clock in Hz |
| `max_gpuclk` | Maximum allowed clock; write a value from the list |
| `min_clock_mhz`, `max_clock_mhz`, `clock_mhz` | The same limits/current clock in MHz |
| `freq_table_mhz` | Human-readable frequency table |
| `min_pwrlevel`, `max_pwrlevel` | Index-based limits (0 = fastest) |
| `default_pwrlevel` | Level used when idle |
| `thermal_pwrlevel` | Thermal cap (0 = no cap) |
| `num_pwrlevels` | Number of non-sleep levels |
| `idle_timer` | Idle timer in ms |
| `force_clk_on`, `force_bus_on`, `force_rail_on`, `force_no_nap` | Bring-up/debug switches |
| `temp`, `gpu_busy_percentage` | Telemetry |

Examples:

```bash
# enable the 670 MHz level on a 587 MHz speed bin
echo 670000000 > /sys/class/kgsl/kgsl-3d0/max_gpuclk

# back to stock maximum without rebooting
echo 587000000 > /sys/class/kgsl/kgsl-3d0/max_gpuclk

# cap the GPU at 400 MHz (power saving)
echo 400 > /sys/class/kgsl/kgsl-3d0/max_clock_mhz
```

SmartPack reads `gpu_available_frequencies` and writes `max_gpuclk`, so the
bonus level shows up in its GPU tab automatically.

### I/O scheduler and zram

```bash
cat /sys/block/sda/queue/scheduler
echo bfq > /sys/block/sda/queue/scheduler
echo 20 > /sys/block/sda/queue/iosched/low_latency

cat /sys/block/zram0/comp_algorithm
echo lz4 > /sys/block/zram0/comp_algorithm
```

`CONFIG_ZRAM_WRITEBACK` is intentionally left off: this vendor zram tree
contains an incomplete half-backport of writeback (duplicate `struct zram`
fields, missing `blk_idx` in `zram_table_entry`), so enabling it does not
compile. Use the ROM's own zram setup and only tune the compressor through
`/sys/block/zram0/comp_algorithm`.

### Network

CAKE is available for `tc`:

```bash
tc qdisc replace dev wlan0 root cake bandwidth 100mbit
tc qdisc show dev wlan0
```

This is useful for tethering: shaping on the uplink keeps latency low when the
phone is used as a hotspot.

## Safety and rollback

* Overclocking raises power draw and heat. The thermal cap
  (`thermal_pwrlevel`) and the GPU governor still protect the device, but a
  long benchmark can reduce battery life and throttle the SoC.
* Undervolting can cause GPU hangs, visual corruption or reboots. If that
  happens, build/flash the `bonus` (without `-uv`) or the stock package.
* Every package contains only `Image`; it does not overwrite `dtb`/`dtbo`, so
  reverting the kernel is enough to get the stock GPU tables back.
* The bonus patches are compile-time only for the UV steps; after boot the
  overclock level is controlled at runtime and can be disabled by writing the
  stock maximum to `max_gpuclk`.

## If the build is interrupted

`build.sh` reverts `patches/bonus/*` on exit. If the process is killed
(`SIGKILL`, power loss) the tree can be left patched; restore it with:

```bash
git checkout -- drivers/gpu/msm/Kconfig \
	drivers/gpu/msm/adreno.c drivers/gpu/msm/kgsl_gmu.c
```

Check `git status` before building again.

## Checking the result on the device

```bash
su -c 'dmesg | grep -E "GPU OC|kgsl"'
su -c 'cat /sys/class/kgsl/kgsl-3d0/gpu_available_frequencies'
su -c 'cat /sys/class/kgsl/kgsl-3d0/num_pwrlevels'
su -c 'cat /sys/devices/system/cpu/cpufreq/policy7/scaling_governor'
```

Expected messages with the bonus build:

* `GPU OC: added 670000000 Hz as the top power level` (speed bins without it)
* `GPU OC: 670000000 Hz is not in the OPP table, keeping the stock levels`
  (firmware does not describe the level — harmless)
* `susfs is initialized! version: v2.4.0` for SUSFS builds
