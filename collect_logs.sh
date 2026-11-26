#!/usr/bin/env bash
# collect_logs.sh - сбор диагностики с OnePlus 9R (lemonades)
#
# Использование:
#   ./collect_logs.sh working            # снять логи с рабочего ядра
#   ./collect_logs.sh broken             # снять логи с проблемного ядра
#   ./collect_logs.sh broken --bugreport # дополнительно сделать adb bugreport
#
# Результат: каталог op9r-<метка>-<дата>/ и архив рядом с ним.
# Телефон должен быть подключён по adb, экран разблокирован.
# Если появится запрос su на телефоне - разрешить.

set -u
label="${1:-unknown}"
do_bugreport=0
[ "${2:-}" = "--bugreport" ] && do_bugreport=1

ts="$(date +%Y%m%d-%H%M%S)"
out="op9r-${label}-${ts}"
mkdir -p "$out"

log() { echo "[*] $*"; }

if ! command -v adb >/dev/null 2>&1; then
	echo "adb не найден в PATH" >&2
	exit 1
fi

adb wait-for-device || exit 1

# --- проверяем root ---
ROOT=0
if adb shell su -c 'id' 2>/dev/null | grep -q 'uid=0'; then
	ROOT=1
fi
log "root на устройстве: $ROOT"

# --- вспомогательные функции ---
sh_cmd() { # sh_cmd <файл> <команда sh>
	local f="$out/$1"; shift
	{ echo "\$ $*"; adb exec-out sh -c "$*"; } >"$f" 2>&1
}
root_cmd() { # root_cmd <файл> <команда sh от root>
	local f="$out/$1"; shift
	{ echo "\$ su -c: $*"; adb exec-out su -c "$*"; } >"$f" 2>&1
}
adb_logcat() { # adb_logcat <файл> <буфер>
	local f="$out/$1"; shift
	{ echo "\$ logcat $*"; adb logcat "$@" -d -v threadtime; } >"$f" 2>&1
}

# --- базовые данные ---
log "базовые данные, свойства, версия ядра"
sh_cmd 00-date.txt     'date; id; getenforce'
sh_cmd 01-getprop.txt  'getprop'
sh_cmd 02-kernel.txt   'uname -a; cat /proc/version; cat /proc/cmdline; echo; cat /proc/sys/kernel/random/boot_id'
sh_cmd 03-modules.txt  'lsmod; echo ---PROC_MODULES---; cat /proc/modules; echo ---MODULE_DIRS---; ls -la /vendor/lib/modules /system/lib/modules /vendor_dlkm/lib/modules /lib/modules 2>/dev/null'
sh_cmd 04-config.txt   'zcat /proc/config.gz 2>/dev/null || cat /proc/config.gz 2>/dev/null'

# --- сеть / eBPF ---
log "сеть, eBPF, netd"
sh_cmd 05-bpf-fs.txt   'ls -laR /sys/fs/bpf 2>/dev/null'
sh_cmd 06-net.txt      'ip -4 addr; echo ---ROUTE---; ip route show table all; echo ---RULE---; ip rule; echo ---PSCHED---; cat /proc/net/psched 2>/dev/null'
sh_cmd 07-ping-ip.txt  'ping -c 4 -W 2 8.8.8.8'
sh_cmd 08-ping-dns.txt 'ping -c 4 -W 2 www.google.com'
sh_cmd 09-dumpsys-net.txt 'dumpsys connectivity; echo ===NETD===; dumpsys netd'
sh_cmd 10-dumpsys-dns.txt 'dumpsys dnsresolver'
sh_cmd 11-dumpsys-wifi-telephony.txt 'dumpsys wifi | head -250; echo ===TELEPHONY===; dumpsys telephony.registry | head -150'

# --- производительность ---
log "производительность, память, нагрев"
sh_cmd 12-perf.txt     'dumpsys cpuinfo; echo ===MEMINFO===; dumpsys meminfo; echo ===LOAD===; cat /proc/loadavg; echo ===PRESSURE===; cat /proc/pressure/cpu /proc/pressure/memory /proc/pressure/io 2>/dev/null; echo ===TOP===; top -b -n 1 -m 30'
sh_cmd 13-thermal-battery.txt 'dumpsys thermalservice; echo ===BATTERY===; dumpsys battery'
sh_cmd 14-activity.txt 'dumpsys activity processes | head -400'

# --- logcat ---
log "logcat (main/system/crash/events/all)"
adb_logcat 20-logcat-main.txt   -b main
adb_logcat 21-logcat-system.txt -b system
adb_logcat 22-logcat-crash.txt  -b crash
adb_logcat 23-logcat-events.txt -b events
adb_logcat 24-logcat-all.txt    -b all

# --- то, что нужно root ---
if [ "$ROOT" = 1 ]; then
	log "dmesg, pstore, tombstones, anr (root)"
	root_cmd 30-dmesg.txt 'dmesg'
	root_cmd 31-pstore.txt 'ls -la /sys/fs/pstore 2>/dev/null; for f in /sys/fs/pstore/*; do [ -f "$f" ] || continue; echo "=== $f ==="; cat "$f"; done'
	root_cmd 32-anr-tombstones.txt 'echo ===ANR===; ls -la /data/anr 2>/dev/null; echo ===TOMBSTONES===; ls -la /data/tombstones 2>/dev/null'
	root_cmd 33-ksu.txt 'ls -la /data/adb /data/adb/ksu /data/adb/modules 2>/dev/null; echo ===KSU_LOG===; cat /data/adb/ksu/log 2>/dev/null | tail -200'
else
	log "root нет: dmesg может быть недоступен, пробую без su"
	{ echo '$ dmesg'; adb exec-out dmesg; } >"$out/30-dmesg.txt" 2>&1
fi

# --- фильтр по ключевым ошибкам ядра ---
for f in "$out"/30-dmesg.txt; do
	[ -s "$f" ] || continue
	grep -iE 'avc|denied|bpf|selinux|module|vermagic|signature|unknown symbol|disagrees|version magic|call trace|BUG:|Oops|panic|RCU|stall|hung|watchdog|thermal|firmware|failed|error' "$f" \
		>"$out/34-dmesg-key.txt" 2>&1 || true
done

# --- bugreport (по желанию) ---
if [ "$do_bugreport" = 1 ]; then
	log "adb bugreport (может занять несколько минут)"
	adb bugreport "$out/40-bugreport.zip" >/dev/null 2>&1 || log "bugreport не удался"
fi

# --- упаковка ---
log "упаковываю $out"
tar -czf "${out}.tar.gz" "$out" 2>/dev/null || true
log "готово: ${out}/ и ${out}.tar.gz"
