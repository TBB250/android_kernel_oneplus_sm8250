#!/usr/bin/env bash
# Обновление SUSFS из git с сохранением 4.19-адаптации.
#
#   ./update-susfs.sh                  # latest из origin (fast-forward)
#   ./update-susfs.sh <commit|tag>     # конкретная ревизия
#
# Скрипт обновляет только «чистые» файлы SUSFS (fs/susfs.c, susfs.h,
# susfs_def.h) и заново применяет 4.19-адаптацию fsnotify. Хуки в VFS/mm/
# SELinux автоматически НЕ переприменяются: их нужно сверить вручную с
# разложенным патчем в .susfs-work/split/<ref>/ (см. susfs5.10-4.19fork.md).
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
cd "$SCRIPT_DIR"

SUSFS_DIR="$SCRIPT_DIR/susfs4ksu"
SUSFS_URL="${SUSFS_URL:-https://gitlab.com/simonpunk/susfs4ksu.git}"
PATCH_REL="kernel_patches/50_add_susfs_in_gki-android12-5.10.patch"
REF="${1:-}"

die() { echo "error: $*" >&2; exit 1; }

if [[ ! -d "$SUSFS_DIR/.git" ]]; then
	echo "[+] cloning susfs4ksu from $SUSFS_URL ..."
	git clone "$SUSFS_URL" "$SUSFS_DIR" || die "failed to clone susfs4ksu"
fi
command -v git >/dev/null || die "git is required"
command -v python3 >/dev/null || die "python3 is required"

echo "[+] fetching susfs4ksu ..."
git -C "$SUSFS_DIR" fetch --tags --prune origin

if [[ -n "$REF" ]]; then
	echo "[+] checking out $REF ..."
	git -C "$SUSFS_DIR" checkout --detach "$REF"
else
	current="$(git -C "$SUSFS_DIR" symbolic-ref -q --short HEAD || true)"
	if [[ -z "$current" ]]; then
		die "detached HEAD; pass an explicit ref/tag, e.g. ./update-susfs.sh v2.5.0"
	fi
	echo "[+] pulling origin/$current ..."
	git -C "$SUSFS_DIR" pull --ff-only origin "$current"
fi

NEW_REF="$(git -C "$SUSFS_DIR" rev-parse --short HEAD)"
PATCH="$SUSFS_DIR/$PATCH_REL"
[[ -f "$PATCH" ]] || die "patch not found: $PATCH_REL"
[[ -f "$SUSFS_DIR/kernel_patches/fs/susfs.c" ]] || die "missing kernel_patches/fs/susfs.c"

echo "[+] susfs4ksu @ $NEW_REF ($(git -C "$SUSFS_DIR" describe --tags --always 2>/dev/null || echo '?'))"

# --- copy canonical SUSFS sources ------------------------------------------
cp -f -- "$SUSFS_DIR/kernel_patches/fs/susfs.c"            fs/susfs.c
cp -f -- "$SUSFS_DIR/kernel_patches/include/linux/susfs.h" include/linux/susfs.h
cp -f -- "$SUSFS_DIR/kernel_patches/include/linux/susfs_def.h" include/linux/susfs_def.h

# --- apply 4.19 adaptations ------------------------------------------------
python3 - "$NEW_REF" <<'PY'
import re, sys, pathlib

ref = sys.argv[1]

# 1) include/linux/susfs_def.h: sched.h + cred.h are needed by v2.4.0 code
p = pathlib.Path('include/linux/susfs_def.h')
s = p.read_text()
if '#include <linux/sched.h>' not in s:
    s = s.replace('#include <linux/string.h>',
                  '#include <linux/string.h>\n#include <linux/sched.h>\n#include <linux/cred.h>', 1)
    p.write_text(s)
    print('[+] susfs_def.h: added sched.h/cred.h')
elif '#include <linux/cred.h>' not in s:
    s = s.replace('#include <linux/sched.h>',
                  '#include <linux/sched.h>\n#include <linux/cred.h>', 1)
    p.write_text(s)
    print('[+] susfs_def.h: added cred.h')

# 2) fs/susfs.c: 5.10 fsnotify -> 4.19 fsnotify
p = pathlib.Path('fs/susfs.c')
s = p.read_text()
orig = s

sig_510 = re.compile(
    r'static int susfs_handle_sdcard_inode_event\(struct fsnotify_mark \*mark, u32 mask,\s*'
    r'struct inode \*inode, struct inode \*dir,\s*'
    r'const struct qstr \*file_name, u32 cookie\)'
)
sig_419 = (
    'static int susfs_handle_sdcard_inode_event(struct fsnotify_group *group,\n'
    '\t\t\t\t\t   struct inode *to_tell,\n'
    '\t\t\t\t\t   u32 mask, const void *data, int data_type,\n'
    '\t\t\t\t\t   const unsigned char *file_name, u32 cookie,\n'
    '\t\t\t\t\t   struct fsnotify_iter_info *iter_info)'
)
if sig_510.search(s):
    s = sig_510.sub(sig_419, s, count=1)
    s = s.replace('file_name->len', 'strlen(file_name)')
    s = s.replace('file_name->name', 'file_name')
    s = s.replace(
        sig_419 + '\n{\n',
        sig_419 + '\n{\n\t/* This and next function is changed for succesful 4.19 kernel\n'
        '\tcompilation */\n',
        1)
    print('[+] susfs.c: fsnotify handler converted to 4.19 signature')

s = s.replace('.handle_inode_event = susfs_handle_sdcard_inode_event,',
              '.handle_event = susfs_handle_sdcard_inode_event,')

if s != orig:
    p.write_text(s)
elif 'struct fsnotify_group *group' not in s:
    print('[!] WARNING: could not find the fsnotify handler; check fs/susfs.c manually')

# 3) sanity checks
s = p.read_text()
if 'struct fsnotify_group *group' not in s:
    print('[!] WARNING: fs/susfs.c still does not use the 4.19 fsnotify API')
if 'file_name->len' in s or 'file_name->name' in s:
    print('[!] WARNING: fs/susfs.c still uses struct qstr file_name fields')
PY

# --- split patch for manual review ----------------------------------------
SPLIT_DIR="$SCRIPT_DIR/.susfs-work/split/$NEW_REF"
rm -rf -- "$SPLIT_DIR"
mkdir -p -- "$SPLIT_DIR"
python3 - "$PATCH" "$SPLIT_DIR" <<'PY'
import re, sys, pathlib
patch, outdir = sys.argv[1], pathlib.Path(sys.argv[2])
txt = pathlib.Path(patch).read_text(errors='replace')
n = 0
for chunk in re.split(r'(?m)^(?=diff --git )', txt):
    m = re.match(r'diff --git a/(\S+)', chunk)
    if not m:
        continue
    name = m.group(1).replace('/', '__')
    (outdir / name).write_text(chunk)
    n += 1
print(f'[+] split {n} files into {outdir}')
PY
mkdir -p -- "$SCRIPT_DIR/.susfs-work"
cp -f -- "$PATCH" "$SCRIPT_DIR/.susfs-work/applied-$NEW_REF.patch"

# --- summary ---------------------------------------------------------------
echo
echo "[+] updated SUSFS core files. Version:"
grep -m1 '^#define SUSFS_VERSION' include/linux/susfs.h || true
echo
echo "[!] Kernel hooks were NOT re-applied automatically."
echo "    Review the new per-file diffs (especially fs/, mm/, security/):"
echo "      $SPLIT_DIR"
echo "    Compare with §3 of susfs5.10-4.19fork.md and merge new hunks manually."
echo
echo "    Then rebuild:"
echo "      JOBS=3 ./build.sh bakasu susfs"
