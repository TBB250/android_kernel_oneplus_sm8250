# SUSFS 5.10 (android12) → Linux 4.19 fork

Документ описывает, как в это ядро (OnePlus 9R / SM8250, Linux 4.19.325,
ColorOS 17 port, BakaSU) перенесён SUSFS из ветки **5.10-android12** репозитория
`susfs4ksu`, что именно изменено в каждом файле, откуда взята реализация и как
повторить/обновить перенос.

---

## 1. Версии и источники

| Что | Значение |
|---|---|
| Источник SUSFS | `susfs4ksu` (gitlab.com/simonpunk/susfs4ksu) |
| Checkout в дереве | `susfs4ksu/`, `1.4.2-gki-android12-5.10-331-g784ac9e` |
| SUSFS | **v2.4.0** (`include/linux/susfs.h`) |
| Вариант | `NON-GKI` (`SUSFS_VARIANT` в `susfs.h`) |
| Основной патч | `susfs4ksu/kernel_patches/50_add_susfs_in_gki-android12-5.10.patch` |
| Готовые файлы | `susfs4ksu/kernel_patches/fs/susfs.c`, `.../include/linux/susfs.h`, `.../include/linux/susfs_def.h` |
| Референс для 4.19 | `/home/tidish/androidkern/android_kernel_oneplus_sm8250` (LineageOS 4.19, SUSFS **v2.3.0**) |
| Ядро | Linux 4.19.325, non-GKI, arm64 |
| Root-менеджер | BakaSU (`KernelSU/`), manual hook |

Стратегия переноса:

1. Сначала на дерево легли **проверенные на 4.19 core-хуки v2.3.0** из
   референсного дерева.
2. Затем поверх положены **файлы ядра v2.4.0** (`fs/susfs.c`,
   `include/linux/susfs*.h`) и **дельта v2.4.0** (readdir, priority/uid
   filters и т.д.).
3. Всё, что в v2.4.0 завязано на GKI/5.10 API, адаптировано под 4.19.

Важно: SUSFS-хуки **не добавлялись** в сторону KernelSU/BakaSU — BakaSU уже
экспортирует нужные `ksu_handle_*`, `ksu_*_enabled`, `susfs_*` символы и
`my_setprocattr`/`my_write_*`. Ядро только вызывает их.

---

## 2. Файлы, скопированные из susfs4ksu без изменений

| Файл | Примечание |
|---|---|
| `include/linux/susfs.h` | v2.4.0, байт-в-байт как в патче |
| `include/linux/susfs_def.h` | v2.4.0 + добавлены `#include <linux/sched.h>` и `<linux/cred.h>` |
| `fs/susfs.c` | v2.4.0 + адаптация fsnotify (см. §4.1) |

`fs/susfs.c` добавлен в `fs/Makefile`:

```make
obj-$(CONFIG_KSU_SUSFS) += susfs.o
```

### Что реализует `fs/susfs.c` (v2.4.0)

- `susfs_add_sus_path()` / `susfs_add_sus_path_loop()` — скрытие путей,
  бит `AS_FLAGS_SUS_PATH` в `inode->i_mapping->flags`.
- `susfs_is_inode_sus_path()` — горячий путь проверки inode (учитывает FUSE и
  uid-фильтр `susfs_is_uid_allowed_for_sus_path()`).
- `susfs_set_sus_path_uid_filter()` + worker — **новое в v2.4.0**, bitmap
  UID 10000..19999, для которых sus-path **не** скрывается.
- `susfs_set_hide_sus_mnts_for_non_su_procs()` — скрытие sus-mount'ов.
- `susfs_add_sus_kstat()` / `susfs_update_sus_kstat()` /
  `susfs_sus_kstat_spoof_*()` — подмена stat/maps/statfs/fdinfo.
- `susfs_set_uname()` / `susfs_spoof_uname()`.
- `susfs_set_cmdline_or_bootconfig()` /
  `susfs_spoof_cmdline_or_bootconfig()`.
- `susfs_add_open_redirect()` и `susfs_open_redirect_spoof_*()`.
- `susfs_add_sus_map()`.
- `susfs_set_priority_uid_filter()` + `susfs_is_priority_uid_filtered()` —
  **новое в v2.4.0**.
- `susfs_set_avc_log_spoofing()`, `susfs_add_sus_type()`,
  `susfs_add_sus_avd_allowed_by_type()`, `susfs_spoof_avd_allowed_rcu()` —
  **новое в v2.4.0** (SELinux type/AVD spoofing).
- `susfs_show_version()`, `susfs_show_variant()`, `susfs_get_enabled_features()`.
- Монитор `/sdcard/Android` через fsnotify: пока `/sdcard` не расшифрован,
  `susfs_is_sdcard_android_data_not_decrypted` включён.

---

## 3. Хуки по файлам (v2.4.0), с функцией-точкой входа

Все хуки обёрнуты в `#ifdef CONFIG_KSU_SUSFS*`. Ниже — точка входа и что она
делает.

### 3.1 `fs/exec.c`
- `__do_execve_file()`:
  - до `IS_ERR(filename)` вызывает `ksu_handle_execveat()` /
    `ksu_handle_execveat_sucompat()` (в зависимости от
    `susfs_is_sdcard_android_data_not_decrypted`);
  - preinit: `ksu_setup_preinit_file()` для PID 1;
  - в `out_unmark` — `ksu_handle_post_execveat_sucompat()` и
    `ksu_preinit_handle_post_execveat()`.
- Удалены старые прямые вызовы `ksu_handle_execveat()` из `do_execve()` и
  `compat_do_execve()` (v2.4.0 перенёс хук внутрь `__do_execve_file`).
- **Требует** `susfs_is_current_proc_no_su()` из `susfs_def.h`.

### 3.2 `fs/open.c`
- `do_faccessat()`: `getname_flags()` + `filename_lookup()` вместо
  `user_path_at()`, вызов `ksu_handle_faccessat()` для разрешённых UID.
- `SYSCALL_DEFINE3(faccessat)` больше не вызывает хук напрямую — только
  `do_faccessat()`, чтобы не дублировать.

### 3.3 `fs/stat.c`
- `vfs_getattr_nosec()`: `susfs_is_inode_sus_kstat()` +
  `susfs_sus_kstat_spoof_generic_fillattr()` (SUS_KSTAT/FUSE).
- `vfs_statx_fd()`: `ksu_handle_vfs_fstat()` под
  `ksu_is_init_rc_hook_enabled`.
- `vfs_statx()`: `getname_flags()` + `filename_lookup()`,
  `ksu_handle_stat()`, снятие `STATX_SUS_KSTAT*` из `result_mask`.
- Удалены прямые manual-hook вызовы из `newfstatat`, `newfstat`, `fstat64`,
  `fstatat64` (всё внутри `vfs_statx*`).

### 3.4 `fs/read_write.c`
- `SYSCALL_DEFINE3(read)`: `ksu_handle_sys_read(fd)` под
  `ksu_is_init_rc_hook_enabled` (вместо `ksu_init_rc_hook`).

### 3.5 `fs/namei.c`
- `struct nameidata`: поле `state`, флаги `ND_STATE_LOOKUP_LAST`,
  `ND_STATE_OPEN_LAST`; `ND_FLAGS_LOOKUP_LAST`.
- `set_nameidata()`, `lookup_dcache()`, `__lookup_hash()`,
  `lookup_fast()`, `__lookup_slow()`, `walk_component()`,
  `link_path_walk()`, `lookup_last()`, `lookup_open()`, `do_last()`,
  `do_tmpfile()`, `do_o_path()`, `do_filp_open()`, `readlink_copy()`,
  `vfs_readlink()`:
  - SUS_PATH: подмена dentry на `susfs_fake_qstr_name` / `-ENOENT`;
  - OPEN_REDIRECT: подмена path/filename, spoof `readlink`.
- `filename_lookup()` сделан **не static**, объявлен в `fs/internal.h`
  (в 4.19 он static, а v2.4.0-хуки вызывают его из `open.c`/`stat.c`).

### 3.6 `fs/readdir.c`
- `struct readdir_callback`, `fillonedir()`, `old_readdir()`,
  `getdents`, `getdents_callback`, `filldir()`, `getdents_callback64`,
  `filldir64()`, `ksys_getdents64()`, compat-варианты:
  - скрытие имён по `SUSFS_IS_INODE_SUS_PATH` (поиск inode по имени).
- Дельта v2.4.0: убран специальный FUSE-путь через
  `susfs_get_data_path()`; теперь просто
  `buf.sb = f.file->f_inode->i_sb` (см. §4.2).

### 3.7 `fs/namespace.c` (SUS_MOUNT)
- `mnt_free_id()` — не освобождать fake `mnt_id`.
- `mnt_alloc_group_id()` — для ksu-домена `ida_alloc_min(...,
  DEFAULT_KSU_MNT_GROUP_ID)`.
- `susfs_alloc_unshare_ksu_vfsmnt()` /
  `susfs_alloc_non_unshare_ksu_vfsmnt()` — копии `alloc_vfsmnt()` с fake
  `mnt_id` / `mnt_group_id`.
- `__lookup_mnt()`, `vfs_kern_mount()`, `clone_mnt()`, `copy_mnt_ns()` —
  подстановка fake mount.
- **4.19-адаптация**: в 4.19 нет `vfs_create_mount()`, поэтому логика
  fake-mnt-id встроена прямо в `vfs_kern_mount()` (см. §4.3).

### 3.8 `fs/super.c`
- `get_anon_bdev()`: для ksu-домена выдаёт dev из fake-диапазона
  (`DEFAULT_KSU_MNT_MINOR_DEV`), чтобы не палить анонимные ФС.

### 3.9 `fs/notify/fdinfo.c`
- `show_fdinfo()`, `show_mark_fhandle()`, `inotify_fdinfo()`:
  подмена ino/dev/mnt_id для SUS_KSTAT/OPEN_REDIRECT.

### 3.10 `fs/proc/*`
- `fs/proc/base.c`:
  - `proc_pid_get_link()`, `do_proc_readlink()` — OPEN_REDIRECT spoof;
  - `proc_map_files_readdir()` — SUS_MAP.
- `fs/proc/fd.c`: `seq_show()` — SUS_KSTAT/OPEN_REDIRECT spoof
  (`mnt_id`, ino, dev).
- `fs/proc/task_mmu.c`: `show_map_vma()`, `show_smap()`,
  `show_smaps_rollup()`, `pagemap_read()` — SUS_MAP / SUS_KSTAT /
  OPEN_REDIRECT. В `pagemap_read()` используется
  `down_read_killable(&mm->mmap_sem)` + `find_vma()` (см. §4.4).
- `fs/proc_namespace.c`: `show_vfsstat()`, `mounts_open()`,
  `mountinfo_open()`, `mountstats_open()` — скрытие sus-mount'ов.
- `fs/proc/cmdline.c`: `cmdline_proc_show()` — подмена `/proc/cmdline`.
  **`fs/proc/bootconfig.c` в 4.19 отсутствует**, поэтому GKI-хук пропущен,
  используется non-GKI вариант `/proc/cmdline`.
- `mm/memory.c`: `__access_remote_vm()` — `find_vma()` +
  `SUSFS_IS_INODE_SUS_MAP()` (см. §4.4).

### 3.11 `fs/statfs.c`
- `statfs_by_dentry()`, `vfs_statfs()` — `susfs_sus_kstat_spoof_vfs_statfs()`
  (подмена `f_type`, ino и т.п.).

### 3.12 `kernel/sys.c`
- `__sys_setresuid()`: `ksu_handle_setresuid()` под `CONFIG_KSU`
  (раньше было под `CONFIG_KSU_MANUAL_HOOK`; BakaSU теперь вызывает это и
  без manual hook).
- `setpriority()` / `getpriority()`: `susfs_is_priority_uid_filtered()`
  под `CONFIG_KSU_SUSFS_PRIORITY_UID_FILTER` (v2.4.0).
- `newuname()`: `susfs_spoof_uname()` под
  `CONFIG_KSU_SUSFS_SPOOF_UNAME`.

### 3.13 `kernel/reboot.c`
- `SYSCALL_DEFINE4(reboot)`: `ksu_handle_sys_reboot()`; при ret != 0 —
  `goto orig_flow`.

### 3.14 `kernel/kallsyms.c`
- `s_show()`: скрытие ksu/susfs символов
  (`CONFIG_KSU_SUSFS_HIDE_KSU_SUSFS_SYMBOLS`).

### 3.15 `block/ioprio.c`
- `ioprio_set()` / `ioprio_get()`: `susfs_is_priority_uid_filtered()`
  (v2.4.0, `CONFIG_KSU_SUSFS_PRIORITY_UID_FILTER`).

### 3.16 `drivers/input/input.c`
- `input_handle_event()`: `ksu_handle_input_handle_event()` под
  `ksu_is_input_hook_enabled`.
- Убран старый вызов из `input_event()` (перенесён в
  `input_handle_event`, как в v2.4.0).

### 3.17 SELinux
- `security/selinux/avc.c`: `avc_dump_query()` — подмена
  `tsid`/`tcontext` при `susfs_is_avc_log_spoofing_enabled`.
- `security/selinux/hooks.c`: `setprocattr` →
  `handle_selinux_setprocattr()` → `my_setprocattr()` (реализация BakaSU).
- `security/selinux/selinuxfs.c`:
  - `sel_open_handle_status()` — фейковая status page;
  - `sel_write_context()` / `sel_write_access()` →
    `my_write_context()` / `my_write_access()` (реализация BakaSU);
  - таблица `write_op[]` переключена на `handle_sel_write_*`.
- **Важно:** это осознанно **v2.3.0-поведение** — используется
  SELinux-реализация из BakaSU (`my_*`). В v2.4.0 она перенесена внутрь
  SUSFS (`susfs_security_context_*`, `susfs_selinux_inode_setxattr`,
  `susfs_sel_write_*`) и требует ещё и `security/selinux/ss/services.c` +
  `security/selinux/status.c`. Эти файлы **не портированы**, чтобы не
  дублировать уже встроенные в BakaSU хуки и не ломать рабочую сборку.
  См. §5.

### 3.18 Совместимость с BakaSU без SUSFS

v2.4.0-хуки заменяют старые manual-hook вызовы. Чтобы сборка
`./build.sh bakasu` (без `susfs`) не осталась без root-хуков, в точках
входа сохранены fallback-ветки:

```c
#if defined(CONFIG_KSU_MANUAL_HOOK) && !defined(CONFIG_KSU_SUSFS)
	... старый вызов ksu_handle_* ...
#endif
```

Это добавлено в:
- `fs/exec.c` — `ksu_handle_execveat()` (с проверкой `!IS_ERR_OR_NULL`);
- `fs/open.c` — `ksu_handle_faccessat()` (старая сигнатура с
  `const char __user **`);
- `fs/stat.c` — `ksu_handle_stat()`, `ksu_handle_newfstat_ret()`,
  `ksu_handle_fstat64_ret()`;
- `fs/read_write.c` — `ksu_init_rc_hook` / `ksu_handle_sys_read()`;
- `drivers/input/input.c` — `ksu_input_hook` в `input_event()`;
- `kernel/reboot.c` — `ksu_handle_sys_reboot()`.

Обе конфигурации (`CONFIG_KSU_SUSFS=y` и `CONFIG_KSU_SUSFS=n` +
`CONFIG_KSU_MANUAL_HOOK=y`) проверены компиляцией соответствующих объектов.

---

## 4. Ключевые 4.19-адаптации

### 4.1 fsnotify: `fs/susfs.c`

В 5.10 колбэк — `handle_inode_event` со структурами `fsnotify_mark`/`qstr`.
В 4.19 — старый `handle_event`. Заменено:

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

Комментарий в коде: «This and next function is changed for succesful 4.19
kernel compilation».

### 4.2 readdir: v2.4.0-дельта

В v2.3.0 для FUSE-смонтированного `/sdcard` вызывался
`susfs_get_data_path()` и `path_put()`. В v2.4.0 это убрано:

```c
/* было (v2.3.0) */
if (f.file->f_inode->i_sb->s_magic == FUSE_SUPER_MAGIC) {
    path_err = susfs_get_data_path(&path);
    ...
}
buf.sb = f.file->f_inode->i_sb;
orig_flow:
...
if (!path_err) path_put(&path);

/* стало (v2.4.0) */
buf.sb = f.file->f_inode->i_sb;
```

Это применено ко всем 5 точкам (`old_readdir`, `getdents`, compat-варианты,
`ksys_getdents64`).

### 4.3 mount ID: `vfs_kern_mount()`

В 5.10 fake-mnt-id присваивается в `vfs_create_mount()` и
`clone_mnt()`/`copy_mnt_ns()`. В 4.19 `vfs_create_mount()` нет — создание
mount'а происходит внутри `vfs_kern_mount()`, поэтому проверка
`susfs_is_current_ksu_domain()` и установка `DEFAULT_KSU_MNT_ID` /
`VFSMOUNT_MNT_FLAGS_KSU_UNSHARED_MNT` встроены прямо в `vfs_kern_mount()`
после `alloc_vfsmnt()`.

Дополнительно: `CL_COPY_MNT_NS` (BIT(25)) определён локально в
`fs/namespace.c`, потому что в 4.19 его нет.

### 4.4 mm/proc: mmap_sem и find_vma

В 4.19:
- `walk_page_range()` не умеет `vma`-фильтр, поэтому в
  `pagemap_read()` перед `walk_page_range()` делается
  `find_vma(mm, start_vaddr)` и проверка `SUSFS_IS_INODE_SUS_MAP`.
  Блокировка уже взята через
  `down_read_killable(&mm->mmap_sem)`.
- В `__access_remote_vm()` — тот же `find_vma()` + `break`.

### 4.5 `filename_lookup()`

В 4.19 `filename_lookup()` — `static` в `fs/namei.c`. Для вызова из
`fs/open.c` и `fs/stat.c`:
- убран `static`;
- объявление добавлено в `fs/internal.h`:
  ```c
  extern int filename_lookup(int dfd, struct filename *name, unsigned flags,
                             struct path *path, struct path *root);
  ```

### 4.6 includes

- `include/linux/susfs_def.h`: добавлены `linux/sched.h`, `linux/cred.h`
  (v2.4.0-файл на них рассчитывает, но сам их не включает).
- `fs/open.c`, `fs/stat.c`, `fs/exec.c`, `fs/namei.c`, `fs/readdir.c`,
  `fs/namespace.c`, `fs/proc/task_mmu.c`, `mm/memory.c` — `susfs_def.h`
  под соответствующими `CONFIG_KSU_SUSFS*`.

---

## 5. Осознанные отличия от upstream v2.4.0

1. **SELinux-хуки остаются на стороне BakaSU.**
   Используются `my_setprocattr`, `my_write_context`, `my_write_access`,
   `fake_status`, `initialize_fake_status`, `ksu_selinux_hide_running`
   (v2.3.0-схема). Не портированы:
   - `security/selinux/ss/services.c` (`susfs_string_to_context_struct`,
     `susfs_security_context_to_sid*`,
     `susfs_security_compute_av_user`);
   - `security/selinux/status.c` (`susfs_is_current_ksu_domain()` в
     `selinux_status_update_*`);
   - v2.4.0-обёртки `susfs_selinux_inode_setxattr` /
     `susfs_selinux_setprocattr` / `susfs_sel_write_*`.

   Причина: BakaSU уже содержит рабочие реализации, а 5.10-версия этих
   функций завязана на `struct selinux_policy`/`rcu_dereference(state->policy)`
   и `avd_init(policy, ...)`, которых в 4.19 нет (там `state->ss` и
   `read_lock(&state->ss->policy_rwlock)`, `avd_init(state, ...)`).
   При переносе потребовалась бы отдельная адаптация — на работу SUSFS это
   не влияет.

2. **`fs/proc/bootconfig.c` отсутствует в 4.19** → GKI-хук пропущен,
   non-GKI `/proc/cmdline` работает.

3. **BakaSU supercall dispatch не знает новых команд v2.4.0**
   (`CMD_SUSFS_SET_SUS_PATH_UID_FILTER 0x55554`,
   `CMD_SUSFS_SET_PRIORITY_UID_FILTER 0x60030`,
   `CMD_SUSFS_SHOW_*`). Конфиги `KSU_SUSFS_PRIORITY_UID_FILTER` и
   uid-фильтр SUS_PATH включены, но добавить UID из userspace через
   BakaSU нельзя — bitmap остаётся пустым (фильтр ничего не скрывает и
   ничего не ломает). Если нужен полный v2.4.0-функционал, нужно добавить
   dispatch в `KernelSU/kernel/` (это изменение BakaSU, а не ядра).

---

## 6. Конфигурация

Включается в `build.sh` при `susfs`:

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

`KernelSU/kernel/Kconfig` обновлён под официальный набор SUSFS-опций
(BakaSU-овский набор 10 опций заменён/дополнен). При обновлении BakaSU
из git этот файл может быть перезаписан — проверяйте, что опции на месте.

При `olddefconfig` Kconfig может печатать
`warning: choice value used outside its choice group` — это следствие того,
что BakaSU объявляет `KSU_SUSFS` дважды (как вариант выбора «SUSFS Inline
Hook» в меню метода хуков и как обычный bool в меню SUSFS). Предупреждение
безвредно: `build.sh` явно выставляет нужные опции через `scripts/config`.

Сборка:

```sh
JOBS=3 ./build.sh bakasu susfs
```

ccache: `$HOME/.ccache-op9r`, лимит 25 GB (см. `build.sh`).

---

## 7. Обновление SUSFS через git

`susfs4ksu/` — обычный git-checkout внутри дерева. Обновление:

```sh
./update-susfs.sh                 # подтянуть latest из origin (fast-forward)
./update-susfs.sh <commit|tag>    # переключиться на конкретную ревизию
```

Скрипт:

1. `git fetch --tags --prune origin` в `susfs4ksu/`;
2. checkout/pull выбранной ревизии;
3. копирует `fs/susfs.c`, `include/linux/susfs.h`,
   `include/linux/susfs_def.h` в дерево ядра;
4. применяет 4.19-адаптацию fsnotify к `fs/susfs.c` (и добавляет
   `sched.h`/`cred.h` в `susfs_def.h`, если их нет);
5. раскладывает патч на per-file diff'ы в
   `.susfs-work/split/<ref>/`, чтобы было видно, какие хуки изменились;
6. печатает список файлов, которые нужно перепроверить вручную.

**Важно:** скрипт обновляет только «чистые» файлы SUSFS. Хуки в VFS/mm/
SELinux он не применяет автоматически — их нужно сверить с новым патчем
(`.susfs-work/split/<ref>/`) и с таблицей из §3. Это защищает от
автоматического затирания уже адаптированного под 4.19 кода.

После обновления:

```sh
git diff --stat                 # что изменилось
grep -rn 'CONFIG_KSU_SUSFS' fs kernel mm security block drivers/input | head
JOBS=3 ./build.sh bakasu susfs
```

---

## 8. Проверка на устройстве

После прошивки:

```sh
su -c 'cat /proc/kallsyms | grep -i susfs | head'
su -c 'ksu_susfs show version'      # если установлен ksu_susfs из susfs4ksu
su -c 'ksu_susfs show enabled_features'
dmesg | grep -i susfs
```

Ожидаемо: `susfs: v2.4.0`, список включённых фич, отсутствие oops/panic.
Скрытие путей/маунтов проверяется приложением-детектором и обычной работой
банковских приложений.

---

## 9. Не регрессировать: CAP_CHECKPOINT_RESTORE

Изначальный фриз ядра был вызван отсутствием capability 40
(`CAP_CHECKPOINT_RESTORE`): `prctl(PR_CAPBSET_READ, 40)` возвращал `EINVAL`,
приложение падало в `SIGABRT`. Исправление уже в дереве:

- `include/uapi/linux/capability.h`
- `include/linux/capability.h`
- `security/selinux/include/classmap.h`

Источник: `ZAKE-Z/android_kernel_oneplus_sm8250-gamepad-browser-fix`,
commit `54f279210d93798b55d659ca2402762e997776a3`.

Рабочая сборка с этим фиксом:
`OP9R-4.19.325-BAKASU-20261121-111455.zip`
(sha256 `ad0bffc30ae439c45032bc06103ada54967a5e12556bc73258e0bdcc276a6066`).
