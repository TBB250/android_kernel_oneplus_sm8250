# SUSFS 5.10 (android12) → Linux 4.19 fork

This document describes how SUSFS from the **5.10-android12** branch of the
`susfs4ksu` repository was ported to this kernel (OnePlus 9R / SM8250, Linux 4.19.325,
ColorOS 17 port, BakaSU), what exactly was modified in each file, where the
implementation was sourced from, and how to reproduce or update the port.

---

## 1. Versions and Sources

| Item | Value |
|---|---|
| SUSFS Source | `susfs4ksu` (://gitlab.com) |
| Checkout in tree | `susfs4ksu/`, `1.4.2-gki-android12-5.10-331-g784ac9e` |
| SUSFS | **v2.4.0** (`include/linux/susfs.h`) |
| Variant | `NON-GKI` (`SUSFS_VARIANT` in `susfs.h`) |
| Main patch | `susfs4ksu/kernel_patches/50_add_susfs_in_gki-android12-5.10.patch` |
| Ready-made files | `susfs4ksu/kernel_patches/fs/susfs.c`, `.../include/linux/susfs.h`, `.../include/linux/susfs_def.h` |
| Reference for 4.19 | `/home/tidish/androidkern/android_kernel_oneplus_sm8250` (LineageOS 4.19, SUSFS **v2.3.0**) |
| Kernel | Linux 4.19.325, non-GKI, arm64 |
| Root manager | BakaSU (`KernelSU/`), manual hook |

Porting strategy:

1. First, **4.19-tested v2.3.0 core hooks** from the reference tree were
   applied to the source tree.
2. Next, **v2.4.0 kernel files** (`fs/susfs.c`,
   `include/linux/susfs*.h`) and the **v2.4.0 delta** (readdir, priority/uid
   filters, etc.) were layered on top.
3. Everything in v2.4.0 tied to GKI/5.10 APIs was adapted for 4.19.

Important: SUSFS hooks were **not** added on the KernelSU/BakaSU side — BakaSU
already exports the required `ksu_handle_*`, `ksu_*_enabled`, `susfs_*` symbols,
and `my_setprocattr`/`my_write_*`. The kernel only calls them.

---

## 2. Files Copied from susfs4ksu Without Modifications

| File | Note |
|---|---|
| `include/linux/susfs.h` | v2.4.0, byte-for-byte as in the patch |
| `include/linux/susfs_def.h` | v2.4.0 + added `#include <linux/sched.h>` and `<linux/cred.h>` |
| `fs/susfs.c` | v2.4.0 + fsnotify adaptation (see §4.1) |

`fs/susfs.c` added to `fs/Makefile`:

```make
obj-\$(CONFIG_KSU_SUSFS) += susfs.o
```

### What `fs/susfs.c` (v2.4.0) Implements

- `susfs_add_sus_path()` / `susfs_add_sus_path_loop()` — path hiding,
  `AS_FLAGS_SUS_PATH` bit in `inode->i_mapping->flags`.
- `susfs_is_inode_sus_path()` — inode check hot path (accounts for FUSE and
  the `susfs_is_uid_allowed_for_sus_path()` UID filter).
- `susfs_set_sus_path_uid_filter()` + worker — **new in v2.4.0**, bitmap of
  UIDs 10000..19999 for which sus-paths are **not** hidden.
- `susfs_set_hide_sus_mnts_for_non_su_procs()` — hiding sus-mounts.
- `susfs_add_sus_kstat()` / `susfs_update_sus_kstat()` /
  `susfs_sus_kstat_spoof_*()` — spoofing stat/maps/statfs/fdinfo.
- `susfs_set_uname()` / `susfs_spoof_uname()`.
- `susfs_set_cmdline_or_bootconfig()` /
  `susfs_spoof_cmdline_or_bootconfig()`.
- `susfs_add_open_redirect()` and `susfs_open_redirect_spoof_*()`.
- `susfs_add_sus_map()`.
- `susfs_set_priority_uid_filter()` + `susfs_is_priority_uid_filtered()` —
  **new in v2.4.0**.
- `susfs_set_avc_log_spoofing()`, `susfs_add_sus_type()`,
  `susfs_add_sus_avd_allowed_by_type()`, `susfs_spoof_avd_allowed_rcu()` —
  **new in v2.4.0** (SELinux type/AVD spoofing).
- `susfs_show_version()`, `susfs_show_variant()`, `susfs_get_enabled_features()`.
- `/sdcard/Android` monitor via fsnotify: while `/sdcard` is not decrypted,
  `susfs_is_sdcard_android_data_not_decrypted` remains enabled.

---

## 3. Hooks by File (v2.4.0), with Entry-Point Function

All hooks are wrapped in `#ifdef CONFIG_KSU_SUSFS*`. Below are the entry points
and what they do.

### 3.1 `fs/exec.c`
- `__do_execve_file()`:
  - before `IS_ERR(filename)`, calls `ksu_handle_execveat()` /
    `ksu_handle_execveat_sucompat()` (depending on
    `susfs_is_sdcard_android_data_not_decrypted`);
  - preinit: `ksu_setup_preinit_file()` for PID 1;
  - in `out_unmark` — `ksu_handle_post_execveat_sucompat()` and
    `ksu_preinit_handle_post_execveat()`.
- Removed old direct calls to `ksu_handle_execveat()` from `do_execve()` and
  `compat_do_execve()` (v2.4.0 moved the hook inside `__do_execve_file`).
- **Requires** `susfs_is_current_proc_no_su()` from `susfs_def.h`.

### 3.2 `fs/open.c`
- `do_faccessat()`: `getname_flags()` + `filename_lookup()` instead of
  `user_path_at()`, calls `ksu_handle_faccessat()` for allowed UIDs.
- `SYSCALL_DEFINE3(faccessat)` no longer calls the hook directly — only
  `do_faccessat()`, to avoid duplication.

### 3.3 `fs/stat.c`
- `vfs_getattr_nosec()`: `susfs_is_inode_sus_kstat()` +
  `susfs_sus_kstat_spoof_generic_fillattr()` (SUS_KSTAT/FUSE).
- `vfs_statx_fd()`: `ksu_handle_vfs_fstat()` under
  `ksu_is_init_rc_hook_enabled`.
- `vfs_statx()`: `getname_flags()` + `filename_lookup()`,
  `ksu_handle_stat()`, clears `STATX_SUS_KSTAT*` from `result_mask`.
- Removed direct manual-hook calls from `newfstatat`, `newfstat`, `fstat64`,
  `fstatat64` (everything is handled inside `vfs_statx*`).

### 3.4 `fs/read_write.c`
- `SYSCALL_DEFINE3(read)`: `ksu_handle_sys_read(fd)` under
  `ksu_is_init_rc_hook_enabled` (instead of `ksu_init_rc_hook`).

### 3.5 `fs/namei.c`
- `struct nameidata`: `state` field, `ND_STATE_LOOKUP_LAST`,
  `ND_STATE_OPEN_LAST` flags; `ND_FLAGS_LOOKUP_LAST`.
- `set_nameidata()`, `lookup_dcache()`, `__lookup_hash()`,
  `lookup_fast()`, `__lookup_slow()`, `walk_component()`,
  `link_path_walk()`, `lookup_last()`, `lookup_open()`, `do_last()`,
  `do_tmpfile()`, `do_o_path()`, `do_filp_open()`, `readlink_copy()`,
  `vfs_readlink()`:
  - SUS_PATH: spoofing dentry with `susfs_fake_qstr_name` / `-ENOENT`;
  - OPEN_REDIRECT: spoofing path/filename, `readlink` spoofing.
- `filename_lookup()` made **non-static**, declared in `fs/internal.h`
  (in 4.19 it is static, whereas v2.4.0 hooks call it from `open.c`/`stat.c`).

### 3.6 `fs/readdir.c`
- `struct readdir_callback`, `fillonedir()`, `old_readdir()`,
  `getdents`, `getdents_callback`, `filldir()`, `getdents_callback64`,
  `filldir64()`, `ksys_getdents64()`, compat variants:
  - hiding names via `SUSFS_IS_INODE_SUS_PATH` (inode lookup by name).
- v2.4.0 delta: removed the special FUSE path via
  `susfs_get_data_path()`; now simply uses
  `buf.sb = f.file->f_inode->i_sb` (see §4.2).

### 3.7 `fs/namespace.c` (SUS_MOUNT)
- `mnt_free_id()` — do not free fake `mnt_id`.
- `mnt_alloc_group_id()` — for the ksu domain, `ida_alloc_min(...,
  DEFAULT_KSU_MNT_GROUP_ID)`.
- `susfs_alloc_unshare_ksu_vfsmnt()` /
  `susfs_alloc_non_unshare_ksu_vfsmnt()` — copies of `alloc_vfsmnt()` with fake
  `mnt_id` / `mnt_group_id`.
- `__lookup_mnt()`, `vfs_kern_mount()`, `clone_mnt()`, `copy_mnt_ns()` —
  fake mount substitution.
- **4.19 adaptation**: 4.19 lacks `vfs_create_mount()`, so the fake-mnt-id
  logic is embedded directly into `vfs_kern_mount()` (see §4.3).

### 3.8 `fs/super.c`
- `get_anon_bdev()`: for the ksu domain, allocates a dev from the fake range
  (`DEFAULT_KSU_MNT_MINOR_DEV`) to avoid leaking anonymous filesystems.

### 3.9 `fs/notify/fdinfo.c`
- `show_fdinfo()`, `show_mark_fhandle()`, `inotify_fdinfo()`:
  spoofing ino/dev/mnt_id for SUS_KSTAT/OPEN_REDIRECT.

### 3.10 `fs/proc/*`
- `fs/proc/base.c`:
  - `proc_pid_get_link()`, `do_proc_readlink()` — OPEN_REDIRECT spoof;
  - `proc_map_files_readdir()` — SUS_MAP.
- `fs/proc/fd.c`: `seq_show()` — SUS_KSTAT/OPEN_REDIRECT spoof
  (`mnt_id`, ino, dev).
- `fs/proc/task_mmu.c`: `show_map_vma()`, `show_smap()`,
  `show_smaps_rollup()`, `pagemap_read()` — SUS_MAP / SUS_KSTAT /
  OPEN_REDIRECT. `pagemap_read()` uses
  `down_read_killable(&mm->mmap_sem)` + `find_vma()` (see §4.4).
- `fs/proc_namespace.c`: `show_vfsstat()`, `mounts_open()`,
  `mountinfo_open()`, `mountstats_open()` — hiding sus-mounts.
- `fs/proc/cmdline.c`: `cmdline_proc_show()` — spoofing `/proc/cmdline`.
  **`fs/proc/bootconfig.c` does not exist in 4.19**, so the GKI hook is skipped,
  and the non-GKI `/proc/cmdline` variant is used.
- `mm/memory.c`: `__access_remote_vm()` — `find_vma()` +
  `SUSFS_IS_INODE_SUS_MAP()` (see §4.4).

### 3.11 `fs/statfs.c`
- `statfs_by_dentry()`, `vfs_statfs()` — `susfs_sus_kstat_spoof_vfs_statfs()`
  (spoofing `f_type`, ino, etc.).
### 3.12 `kernel/sys.c`
- `__sys_setresuid()`: `ksu_handle_setresuid()` under `CONFIG_KSU`
  (previously under `CONFIG_KSU_MANUAL_HOOK`; BakaSU now calls this even
  without manual hook).
- `setpriority()` / `getpriority()`: `susfs_is_priority_uid_filtered()`
  under `CONFIG_KSU_SUSFS_PRIORITY_UID_FILTER` (v2.4.0).
- `newuname()`: `susfs_spoof_uname()` under
  `CONFIG_KSU_SUSFS_SPOOF_UNAME`.

### 3.13 `kernel/reboot.c`
- `SYSCALL_DEFINE4(reboot)`: `ksu_handle_sys_reboot()`; if ret != 0 —
  `goto orig_flow`.

### 3.14 `kernel/kallsyms.c`
- `s_show()`: hiding ksu/susfs symbols
  (`CONFIG_KSU_SUSFS_HIDE_KSU_SUSFS_SYMBOLS`).

### 3.15 `block/ioprio.c`
- `ioprio_set()` / `ioprio_get()`: `susfs_is_priority_uid_filtered()`
  (v2.4.0, `CONFIG_KSU_SUSFS_PRIORITY_UID_FILTER`).

### 3.16 `drivers/input/input.c`
- `input_handle_event()`: `ksu_handle_input_handle_event()` under
  `ksu_is_input_hook_enabled`.
- Removed the old call from `input_event()` (moved into
  `input_handle_event`, as in v2.4.0).

### 3.17 SELinux
- `security/selinux/avc.c`: `avc_dump_query()` — spoofing
  `tsid`/`tcontext` when `susfs_is_avc_log_spoofing_enabled`.
- `security/selinux/hooks.c`: `setprocattr` →
  `handle_selinux_setprocattr()` → `my_setprocattr()` (BakaSU implementation).
- `security/selinux/selinuxfs.c`:
  - `sel_open_handle_status()` — fake status page;
  - `sel_write_context()` / `sel_write_access()` →
    `my_write_context()` / `my_write_access()` (BakaSU implementation);
  - `write_op[]` table switched to `handle_sel_write_*`.
- **Important:** this is intentionally **v2.3.0 behavior** — the SELinux
  implementation from BakaSU (`my_*`) is used. In v2.4.0, it was moved inside
  SUSFS (`susfs_security_context_*`, `susfs_selinux_inode_setxattr`,
  `susfs_sel_write_*`) and also requires `security/selinux/ss/services.c` +
  `security/selinux/status.c`. Those files were **not ported** to avoid
  duplicating hooks already built into BakaSU and breaking a working build.
  See §5.

### 3.18 Compatibility with BakaSU Without SUSFS

v2.4.0 hooks replace the old manual-hook calls. To ensure that building
`./build.sh bakasu` (without `susfs`) is not left without root hooks,
fallback branches are preserved at the entry points:

```c
#if defined(CONFIG_KSU_MANUAL_HOOK) && !defined(CONFIG_KSU_SUSFS)
	... old call to ksu_handle_* ...
#endif
```

This was added to:
- `fs/exec.c` — `ksu_handle_execveat()` (with `!IS_ERR_OR_NULL` check);
- `fs/open.c` — `ksu_handle_faccessat()` (old signature with
  `const char __user **`);
- `fs/stat.c` — `ksu_handle_stat()`, `ksu_handle_newfstat_ret()`,
  `ksu_handle_fstat64_ret()`;
- `fs/read_write.c` — `ksu_init_rc_hook` / `ksu_handle_sys_read()`;
- `drivers/input/input.c` — `ksu_input_hook` in `input_event()`;
- `kernel/reboot.c` — `ksu_handle_sys_reboot()`.

Both configurations (`CONFIG_KSU_SUSFS=y` and `CONFIG_KSU_SUSFS=n` +
`CONFIG_KSU_MANUAL_HOOK=y`) were verified by compiling the corresponding objects.

---

## 4. Key 4.19 Adaptations

### 4.1 fsnotify: `fs/susfs.c`

In 5.10, the callback is `handle_inode_event` with `fsnotify_mark`/`qstr`
structures. In 4.19, it is the old `handle_event`. Replaced:

```c
/* 5.10 */
static int susfs_handle_sdcard_inode_event(struct fsnotify_mark *mark, u32 mask,
                        struct inode *inode, struct inode *dir,
                        const struct qstr *file_name, u32 cookie)
{
    if (!file_name || file_name->len != 7 ||
        memcmp(file_name->name, "Android", 7))
...
static const struct fsnotify_ops fsnotify_ops = {
    .handle_inode_event = susfs_handle_sdcard_inode_event,
};

/* 4.19 */
static int susfs_handle_sdcard_inode_event(struct fsnotify_group *group,
                        struct inode *to_tell,
                        u32 mask, const void *data, int data_type,
                        const unsigned char *file_name, u32 cookie,
                        struct fsnotify_iter_info *iter_info)
{
    if (!file_name || strlen(file_name) != 7 ||
        memcmp(file_name, "Android", 7))
...
static const struct fsnotify_ops fsnotify_ops = {
    .handle_event = susfs_handle_sdcard_inode_event,
};
```

Comment in the code: "This and next function is changed for succesful 4.19
kernel compilation".

### 4.2 readdir: v2.4.0 Delta

In v2.3.0, `susfs_get_data_path()` and `path_put()` were called for FUSE-mounted
`/sdcard`. In v2.4.0, this was removed:

```c
/* before (v2.3.0) */
if (f.file->f_inode->i_sb->s_magic == FUSE_SUPER_MAGIC) {
    path_err = susfs_get_data_path(&path);
    ...
}
buf.sb = f.file->f_inode->i_sb;
orig_flow:
...
if (!path_err) path_put(&path);

/* after (v2.4.0) */
buf.sb = f.file->f_inode->i_sb;
```

This was applied to all 5 locations (`old_readdir`, `getdents`, compat variants,
`ksys_getdents64`).

### 4.3 mount ID: `vfs_kern_mount()`

In 5.10, the fake-mnt-id is assigned in `vfs_create_mount()` and
`clone_mnt()`/`copy_mnt_ns()`. In 4.19, `vfs_create_mount()` does not exist —
mount creation happens inside `vfs_kern_mount()`, so the
`susfs_is_current_ksu_domain()` check and setting `DEFAULT_KSU_MNT_ID` /
`VFSMOUNT_MNT_FLAGS_KSU_UNSHARED_MNT` are embedded directly into `vfs_kern_mount()`
right after `alloc_vfsmnt()`.

Additionally: `CL_COPY_MNT_NS` (BIT(25)) is defined locally in
`fs/namespace.c` because it does not exist in 4.19.

### 4.4 mm/proc: mmap_sem and find_vma

In 4.19:
- `walk_page_range()` does not support a `vma` filter, so in
  `pagemap_read()`, `find_vma(mm, start_vaddr)` and a `SUSFS_IS_INODE_SUS_MAP`
  check are performed before `walk_page_range()`.
  The lock is already acquired via `down_read_killable(&mm->mmap_sem)`.
- In `__access_remote_vm()` — the same `find_vma()` + `break`.

### 4.5 `filename_lookup()`

In 4.19, `filename_lookup()` is `static` in `fs/namei.c`. To call it from
`fs/open.c` and `fs/stat.c`:
- removed `static`;
- added declaration to `fs/internal.h`:
  ```c
  extern int filename_lookup(int dfd, struct filename *name, unsigned flags,
                             struct path *path, struct path *root);
  ```

### 4.6 includes

- `include/linux/susfs_def.h`: added `linux/sched.h`, `linux/cred.h`
  (the v2.4.0 file relies on them, though it does not include them itself).
- `fs/open.c`, `fs/stat.c`, `fs/exec.c`, `fs/namei.c`, `fs/readdir.c`,
  `fs/namespace.c`, `fs/proc/task_mmu.c`, `mm/memory.c` — `susfs_def.h`
  under their respective `CONFIG_KSU_SUSFS*`.

---

## 5. Intentional Deviations from Upstream v2.4.0

1. **SELinux hooks remain on the BakaSU side.**
   `my_setprocattr`, `my_write_context`, `my_write_access`,
   `fake_status`, `initialize_fake_status`, and `ksu_selinux_hide_running`
   (v2.3.0 scheme) are used. Not ported:
   - `security/selinux/ss/services.c` (`susfs_string_to_context_struct`,
     `susfs_security_context_to_sid*`,
     `susfs_security_compute_av_user`);
   - `security/selinux/status.c` (`susfs_is_current_ksu_domain()` in
     `selinux_status_update_*`);
   - v2.4.0 wrappers `susfs_selinux_inode_setxattr` /
     `susfs_selinux_setprocattr` / `susfs_sel_write_*`.

   Reason: BakaSU already contains working implementations, whereas the 5.10
   version of these functions relies on `struct selinux_policy`/`rcu_dereference(state->policy)`
   and `avd_init(policy, ...)`, which do not exist in 4.19 (4.19 uses `state->ss`,
   `read_lock(&state->ss->policy_rwlock)`, and `avd_init(state, ...)`).
   Porting them would require separate adaptation — this does not affect SUSFS
   functionality.

2. **`fs/proc/bootconfig.c` does not exist in 4.19** → GKI hook skipped,
   non-GKI `/proc/cmdline` works.

3. **BakaSU supercall dispatch does not recognize new v2.4.0 commands**
   (`CMD_SUSFS_SET_SUS_PATH_UID_FILTER 0x55554`,
   `CMD_SUSFS_SET_PRIORITY_UID_FILTER 0x60030`,
   `CMD_SUSFS_SHOW_*`). `KSU_SUSFS_PRIORITY_UID_FILTER` and the SUS_PATH
   uid-filter configs are enabled, but UIDs cannot be added from userspace via
   BakaSU — the bitmap remains empty (the filter hides nothing and breaks
   nothing). If full v2.4.0 functionality is needed, dispatch must be added in
   `KernelSU/kernel/` (this is a BakaSU change, not a kernel change).

---

## 6. Configuration

Enabled in `build.sh` when `susfs` is specified:

```
CONFIG_KSU_SUSFS=y
CONFIG_KSU_SUSFS_SUS_PATH=y
CONFIG_KSU_SUSFS_SUS_MOUNT=y
CONFIG_KSU_SUSFS_SUS_KSTAT=y
CONFIG_KSU_SUSFS_SPOOF_UNAME=y
CONFIG_KSU_SUSFS_ENABLE_LOG=y
CONFIG_KSU_SUSFS_HIDE_KSU_SUSFS_SYMBOLS=y
CONFIG_KSU_SUSFS_SPOOF_CMDLINE_OR_BOOTCONFIG=y
CONFIG_KSU_SUSFS_OPEN_REDIRECT=y
CONFIG_KSU_SUSFS_SUS_MAP=y
CONFIG_KSU_SUSFS_PRIORITY_UID_FILTER=y
```

`KernelSU/kernel/Kconfig` has been updated to match the official SUSFS option
set (BakaSU's 10-option set was replaced/expanded). When updating BakaSU from
git, this file may get overwritten — verify that these options remain in place.

During `olddefconfig`, Kconfig may print
`warning: choice value used outside its choice group` — this is a consequence of
BakaSU declaring `KSU_SUSFS` twice (as a "SUSFS Inline Hook" option in the hook
method choice menu and as a regular bool in the SUSFS menu). The warning is
harmless: `build.sh` explicitly sets the required options via `scripts/config`.

Build:

```sh
JOBS=3 ./build.sh bakasu susfs
```

ccache: `$HOME/.ccache-op9r`, 25 GB limit (see `build.sh`).

---

## 7. Updating SUSFS via git

`susfs4ksu/` is a regular git checkout inside the tree. Updating:

```sh
./update-susfs.sh                 # pull latest from origin (fast-forward)
./update-susfs.sh <commit|tag>    # switch to a specific revision
```

The script:

1. Runs `git fetch --tags --prune origin` in `susfs4ksu/`;
2. Checks out / pulls the selected revision;
3. Copies `fs/susfs.c`, `include/linux/susfs.h`, and
   `include/linux/susfs_def.h` into the kernel tree;
4. Applies the 4.19 fsnotify adaptation to `fs/susfs.c` (and adds
   `sched.h`/`cred.h` to `susfs_def.h` if missing);
5. Splits the patch into per-file diffs in
   `.susfs-work/split/<ref>/` so you can see which hooks changed;
6. Prints the list of files that need to be manually re-checked.

**Important:** the script only updates the "clean" SUSFS files. It does not
automatically apply hooks in VFS/mm/SELinux — you must cross-check them against
the new patch (`.susfs-work/split/<ref>/`) and the table in §3. This prevents
already 4.19-adapted code from being automatically overwritten.

After updating:

```sh
git diff --stat                 # what changed
grep -rn 'CONFIG_KSU_SUSFS' fs kernel mm security block drivers/input | head
JOBS=3 ./build.sh bakasu susfs
```

---

## 8. On-Device Verification

After flashing:

```sh
su -c 'cat /proc/kallsyms | grep -i susfs | head'
su -c 'ksu_susfs show version'      # if ksu_susfs from susfs4ksu is installed
su -c 'ksu_susfs show enabled_features'
dmesg | grep -i susfs
```

Expected output: `susfs: v2.4.0`, the list of enabled features, and no
oops/panic. Path/mount hiding can be verified using a detector app and normal
usage of banking apps.

---

## 9. Do Not Regress: CAP_CHECKPOINT_RESTORE

The initial kernel freeze was caused by the missing capability 40
(`CAP_CHECKPOINT_RESTORE`): `prctl(PR_CAPBSET_READ, 40)` returned `EINVAL`,
causing apps to crash with `SIGABRT`. The fix is already in the tree:

- `include/uapi/linux/capability.h`
- `include/linux/capability.h`
- `security/selinux/include/classmap.h`

Source: `ZAKE-Z/android_kernel_oneplus_sm8250-gamepad-browser-fix`,
commit `54f279210d93798b55d659ca2402762e997776a3`.

Working build containing this fix:
`OP9R-4.19.325-BAKASU-20261121-111455.zip`
(sha256 `ad0bffc30ae439c45032bc06103ada54967a5e12556bc73258e0bdcc276a6066`).
