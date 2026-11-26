#!/usr/bin/env bash
# collect_hotspot_diag.sh - диагностика бага "хотспот включается и сразу выключается"
#
# Собирает только то, что нужно для разбора текущей гипотезы:
#   netd -> fork/exec dnsmasq -> setDnsForwarders -> teardown SoftAp.
#
# Использование:
#   ./collect_hotspot_diag.sh                 # снять всё + включить тестовый хотспот
#   ./collect_hotspot_diag.sh --reboot        # перезагрузить и снять ПЕРВУЮ попытку (лучший вариант)
#   ./collect_hotspot_diag.sh --no-trigger    # только пассивный снимок, без включения AP
#   ./collect_hotspot_diag.sh --out DIR       # свой каталог результатов
#   ./collect_hotspot_diag.sh --serial 229f9615
#
# Требуется adb и root на устройстве (на текущем ядре adb shell уже root).
# Результат: каталог diag-hotspot-<дата>/ и summary.txt внутри.

set -u

ADB=(adb)
TRIGGER=1
REBOOT=0
OUT=""
DURATION=8
SSID="DiagAP"
PASS="diagnostic123"

while [ $# -gt 0 ]; do
	case "$1" in
		--no-trigger) TRIGGER=0 ;;
		--reboot) REBOOT=1 ;;
		--out) shift; OUT="${1:-}" ;;
		--serial) shift; ADB=(adb -s "${1:-}") ;;
		--duration) shift; DURATION="${1:-8}" ;;
		--ssid) shift; SSID="${1:-DiagAP}" ;;
		--pass) shift; PASS="${1:-diagnostic123}" ;;
		-h|--help) sed -n '1,25p' "$0"; exit 0 ;;
		*) echo "неизвестный аргумент: $1" >&2; exit 2 ;;
	esac
	shift
done

OUT="${OUT:-diag-hotspot-$(date +%Y%m%d-%H%M%S)}"
mkdir -p "$OUT" || exit 1

log() { echo "[*] $*"; }
warn() { echo "[!] $*" | tee -a "$OUT/warnings.txt" >&2; }

command -v adb >/dev/null 2>&1 || { echo "adb не найден в PATH" >&2; exit 1; }
"${ADB[@]}" wait-for-device || exit 1

if [ "$REBOOT" = 1 ]; then
	log "перезагружаю устройство (нужна чистая первая попытка включения AP)"
	"${ADB[@]}" reboot >/dev/null 2>&1 || exit 1
	"${ADB[@]}" wait-for-device || exit 1
	for _ in $(seq 1 90); do
		up="$("${ADB[@]}" shell cut -d. -f1 /proc/uptime 2>/dev/null | tr -d '\r')"
		bc="$("${ADB[@]}" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')"
		[ "$bc" = "1" ] && [ -n "$up" ] && [ "$up" -lt 240 ] 2>/dev/null && break
		sleep 2
	done
	log "жду инициализацию wifi/netd"
	for _ in $(seq 1 40); do
		"${ADB[@]}" shell service check wifi 2>/dev/null | grep -q found && break
		sleep 2
	done
	sleep 15
fi

rsh() { "${ADB[@]}" shell "$@" | tr -d '\r'; }
rout() { "${ADB[@]}" exec-out "$@"; }
# файл + команда: сохраняет и саму команду, и её вывод
collect() {
	local f="$OUT/$1"; shift
	{ echo "\$ $*"; rout sh -c "$*"; } >"$f" 2>&1
}

# ---------------------------------------------------------------- root
ROOT=0
uid="$(rsh id -u)"
if [ "$uid" != "0" ]; then
	log "adb shell не root (uid=$uid), пробую adb root"
	"${ADB[@]}" root >/dev/null 2>&1 || true
	sleep 2
	"${ADB[@]}" wait-for-device >/dev/null 2>&1 || true
	uid="$(rsh id -u)"
fi
[ "$uid" = "0" ] && ROOT=1
log "root на устройстве: $ROOT"

# ---------------------------------------------------------------- базовое
log "базовое состояние устройства"
collect 00-env.txt 'date; uptime; id; getenforce; uname -a; cat /proc/version; cat /proc/sys/kernel/random/boot_id'
collect 01-props.txt 'getprop ro.build.fingerprint; getprop ro.product.device; getprop ro.build.version.release; getprop ro.build.version.sdk; getprop sys.boot_completed; getprop ro.boot.slot_suffix'
collect 02-net.txt 'ip -4 addr; echo ---LINK---; ip -4 link; echo ---ROUTE---; ip route show table all | head -40; echo ---NETIFS---; ls /sys/class/net'
collect 03-wifi-before.txt 'dumpsys wifi | grep -E "curState=|mCurrentSoftApInfoMap|SoftApManager:" | head -20'

# ключевые опции ядра (из /proc/config.gz, если есть)
log "конфиг ядра (только сеть/seccomp/bpf)"
collect 04-kconfig.txt 'zcat /proc/config.gz 2>/dev/null | grep -E "^(CONFIG_SECCOMP|CONFIG_SECCOMP_FILTER|CONFIG_BPF|CONFIG_BPF_SYSCALL|CONFIG_CGROUP_BPF|CONFIG_NETFILTER_XT_MATCH_BPF|CONFIG_NET_CLS_BPF|CONFIG_NET_ACT_BPF|CONFIG_BINFMT_ELF|CONFIG_ANDROID_BINDER|CONFIG_SECURITY_SELINUX|CONFIG_KSU|CONFIG_CHECKPOINT_RESTORE)"'

# ---------------------------------------------------------------- netd
log "netd: seccomp, fd, дочерние процессы"
netd_pid="$(rsh pidof netd)"
echo "$netd_pid" > "$OUT/netd-pid.txt"
if [ -n "$netd_pid" ]; then
	collect 10-netd-status.txt "grep -E '^(Name|State|Pid|PPid|Threads|Uid|Gid|Cap|NoNewPrivs|Seccomp)' /proc/$netd_pid/status"
	collect 11-netd-fds.txt "ls -l /proc/$netd_pid/fd; echo ---COUNT---; ls /proc/$netd_pid/fd | wc -l; echo ---SOCKETS---; ls -l /proc/$netd_pid/fd | grep -c socket"
	collect 12-netd-children.txt "ps -A -o PID,PPID,STAT,NAME | awk '\$2==$netd_pid'"
fi

# ---------------------------------------------------------------- dnsmasq
log "dnsmasq: бинарник, метка SELinux, ручной запуск"
collect 20-dnsmasq-file.txt 'ls -lZ /system/bin/dnsmasq; /system/bin/dnsmasq --version 2>&1 | head -5; echo ---PIDFILE---; ls -la /data/misc/dhcp 2>/dev/null; cat /data/misc/dhcp/dnsmasq.pid 2>/dev/null'
# Ручной запуск с аргументами, близкими к netd. timeout 2 => код 124 значит "жив".
{
	echo '$ dnsmasq manual (shell context)'
	rout sh -c 'cd /data/local/tmp && timeout 2 /system/bin/dnsmasq --keep-in-foreground --no-resolv --no-poll --port=0 --dhcp-range=192.168.43.2,192.168.43.254,1h --dhcp-option-force=43,ANDROID_METERED --pid-file=/data/local/tmp/hs-diag.pid --interface=wlan0 2>&1; echo "rc=$?"'
	echo '$ dnsmasq manual (u:r:dnsmasq:s0)'
	rout sh -c 'cd /data/local/tmp && timeout 2 runcon u:r:dnsmasq:s0 /system/bin/dnsmasq --keep-in-foreground --no-resolv --no-poll --port=0 --dhcp-range=192.168.43.2,192.168.43.254,1h --dhcp-option-force=43,ANDROID_METERED --pid-file=/data/local/tmp/hs-diag2.pid --interface=wlan0 2>&1; echo "rc=$?"'
} >"$OUT/21-dnsmasq-manual.txt" 2>&1

# ---------------------------------------------------------------- снимок логов до
rout logcat -b crash -d -v threadtime >"$OUT/30-logcat-crash-before.txt" 2>&1 || true
rout dmesg >"$OUT/31-dmesg-before.txt" 2>&1 || true

# ---------------------------------------------------------------- ftrace
if [ "$TRIGGER" = 1 ] && [ "$ROOT" = 1 ]; then
	log "настраиваю ftrace (fork netd / exec / exit / signal)"
	T=/sys/kernel/tracing
	rsh "echo 0 > $T/tracing_on; echo 0 > $T/events/enable; echo > $T/trace; echo 8192 > $T/buffer_size_kb 2>/dev/null"
	# сбросить все старые фильтры — иначе enable=1 включает их с прежними условиями
	rsh "echo > $T/events/sched/sched_process_fork/filter; echo > $T/events/sched/sched_process_exec/filter; echo > $T/events/sched/sched_process_exit/filter; echo > $T/events/signal/signal_generate/filter"
	# фильтр по pid процесса netd ловит форки из ЛЮБОГО его потока (главный поток зовётся Binder:netd)
	rsh "echo 'parent_pid == $netd_pid' > $T/events/sched/sched_process_fork/filter; echo 1 > $T/events/sched/sched_process_fork/enable"
	rsh "echo 1 > $T/events/sched/sched_process_exec/enable"
	rsh "echo 1 > $T/events/sched/sched_process_exit/enable"
	rsh "echo '(comm == \"dnsmasq\") || (comm == \"Binder:netd\") || (comm == \"netd\")' > $T/events/signal/signal_generate/filter; echo 1 > $T/events/signal/signal_generate/enable"
	# kprobes: что именно делает ребёнок netd до exec (или почему не доходит до него)
	rsh "echo 0 > $T/events/kprobes/enable 2>/dev/null; echo > $T/kprobe_events"
	for s in execve execveat setuid setgid setresuid setresgid setgroups capset exit exit_group; do
		rsh "echo 'p:hs_$s __arm64_sys_$s' >> $T/kprobe_events; echo 'r:hs_${s}_ret __arm64_sys_$s ret=\$retval' >> $T/kprobe_events"
	done
	rsh "for e in \$(ls $T/events/kprobes 2>/dev/null | grep '^hs_'); do echo 1 > $T/events/kprobes/\$e/enable; done"

	# чистый logcat ровно на окно эксперимента
	rout logcat -c -b all >/dev/null 2>&1 || true
	rsh "echo 1 > $T/tracing_on"

	log "включаю тестовый хотспот $SSID"
	start_line="$(rsh "cmd wifi start-softap $SSID wpa2 $PASS 2>&1")"
	echo "$start_line" > "$OUT/40-softap-start.txt"
	echo "start-softap: $start_line"
	sleep "$DURATION"

	log "снимаю трассировку и состояние после"
	rsh "echo 0 > $T/tracing_on"
	rout cat "$T/trace" >"$OUT/41-ftrace-raw.txt" 2>&1 || true
	rsh "echo 0 > $T/events/enable; echo > $T/events/sched/sched_process_fork/filter; echo > $T/events/sched/sched_process_exec/filter; echo > $T/events/sched/sched_process_exit/filter; echo > $T/events/signal/signal_generate/filter; echo 0 > $T/events/kprobes/enable 2>/dev/null; echo > $T/kprobe_events"

	collect 42-softap-after.txt 'dumpsys wifi | grep -E "curState=|mCurrentSoftApInfoMap|SoftApManager:" | head -30; echo ---NET---; ls /sys/class/net; echo ---PS---; ps -A -o PID,PPID,STAT,NAME | grep -iE "dnsmasq|netd|hostapd"'
	rout logcat -b all -d -v threadtime >"$OUT/43-logcat-all.txt" 2>&1 || true
	rout logcat -b events -d -v threadtime >"$OUT/44-logcat-events.txt" 2>&1 || true
	rout dmesg >"$OUT/45-dmesg-after.txt" 2>&1 || true
	rsh "cmd wifi stop-softap" >/dev/null 2>&1 || true
else
	warn "trigger пропущен (TRIGGER=$TRIGGER, ROOT=$ROOT) - нет ftrace/логов включения AP"
fi

# ---------------------------------------------------------------- разбор ftrace
log "разбираю ftrace"
trace="$OUT/41-ftrace-raw.txt"
child_pids=""
if [ -s "$trace" ]; then
	child_pids="$(grep -a 'sched_process_fork: ' "$trace" | sed -n 's/.*child_pid=\([0-9]*\).*/\1/p' | sort -u | tr '\n' ' ')"
	echo "$child_pids" > "$OUT/50-netd-child-pids.txt"
	if [ -n "$child_pids" ]; then
		re="$(echo "$child_pids" | sed 's/ /|/g;s/|$//')"
		grep -aE "(^|[^0-9])($re)([^0-9]|$)" "$trace" >"$OUT/51-ftrace-netd-children.txt" 2>/dev/null || true
	fi
	grep -a -iE 'dnsmasq|tethering\(' "$trace" >"$OUT/52-ftrace-dnsmasq.txt" 2>/dev/null || true
	grep -a 'sched_process_fork: ' "$trace" >"$OUT/53-ftrace-netd-forks.txt" 2>/dev/null || true
fi

# ---------------------------------------------------------------- summary
log "собираю summary.txt"
sum="$OUT/summary.txt"
{
	echo "=== HOTSPOT DIAG $(date) ==="
	echo
	echo "--- устройство ---"
	rsh 'uname -a; id; getenforce'
	echo
	echo "--- susfs (из dmesg) ---"
	grep -aiE 'susfs is initialized|susfs.*version' "$OUT/31-dmesg-before.txt" 2>/dev/null | tail -3
	echo
	echo "--- dnsmasq ---"
	cat "$OUT/20-dnsmasq-file.txt"
	echo
	echo "--- ручной запуск dnsmasq (rc=124 = прожил 2с) ---"
	cat "$OUT/21-dnsmasq-manual.txt"
	echo
	echo "--- netd seccomp/caps ---"
	cat "$OUT/10-netd-status.txt"
	echo
	echo "--- netd children (после) ---"
	sed -n '/---PS---/,$p' "$OUT/42-softap-after.txt" 2>/dev/null | head -15
	echo
	echo "--- ftrace: fork от netd ---"
	cat "$OUT/53-ftrace-netd-forks.txt" 2>/dev/null
	echo
	echo "--- ftrace: pids детей netd ---"
	cat "$OUT/50-netd-child-pids.txt" 2>/dev/null
	echo
	echo "--- ftrace: exec/exit/signal этих детей ---"
	cat "$OUT/51-ftrace-netd-children.txt" 2>/dev/null | head -60
	echo
	echo "--- ftrace: системные вызовы ребёнка (kprobes) ---"
	grep -aE 'hs_(execve|execveat|setuid|setgid|setresuid|setresgid|setgroups|capset|exit|exit_group)' "$OUT/51-ftrace-netd-children.txt" 2>/dev/null | head -30
	echo
	echo "--- ftrace: любые строки про dnsmasq ---"
	cat "$OUT/52-ftrace-dnsmasq.txt" 2>/dev/null | head -40
	echo
	echo "--- logcat: ключевые строки ---"
	grep -aE 'TetherController|setDnsForwarders|Failed to send update command to dnsmasq|Error setting DNS|SoftApManager|hostapd|avc:.*denied' "$OUT/43-logcat-all.txt" 2>/dev/null | grep -avE 'SoftApCallbackProxy|SoftApInfo' | head -60
	echo
	echo "--- dmesg: dnsmasq/seccomp/avc ---"
	grep -aiE 'dnsmasq|seccomp|avc:.*(denied).*(dnsmasq|netd)' "$OUT/45-dmesg-after.txt" 2>/dev/null | head -20
	echo
	echo "--- состояние SoftAp после ---"
	cat "$OUT/42-softap-after.txt" 2>/dev/null
	echo
	echo "--- ВЕРДИКТ (авто) ---"
	forks=$(wc -l < "$OUT/53-ftrace-netd-forks.txt" 2>/dev/null || echo 0)
	exec_dns=$(grep -ac 'sched_process_exec: filename=.*dnsmasq' "$OUT/41-ftrace-raw.txt" 2>/dev/null || true)
	exit_child=$(grep -ac 'sched_process_exit' "$OUT/51-ftrace-netd-children.txt" 2>/dev/null || true)
	sigsys=$(grep -ac 'sig=31' "$OUT/51-ftrace-netd-children.txt" 2>/dev/null || true)
	brokenpipes=$(grep -ac 'Failed to send update command to dnsmasq' "$OUT/43-logcat-all.txt" 2>/dev/null || true)
	forks=${forks:-0}; exec_dns=${exec_dns:-0}; exit_child=${exit_child:-0}; sigsys=${sigsys:-0}; brokenpipes=${brokenpipes:-0}
	echo "netd fork'ов: $forks; exec dnsmasq: $exec_dns; exit детей netd: $exit_child; SIGSYS: $sigsys; broken pipe: $brokenpipes"
	if [ "$exec_dns" -gt 0 ]; then
		echo "=> dnsmasq запускается (exec есть), падает уже после exec. Смотреть 51/52 и crash-буфер."
	elif [ "$forks" -gt 0 ]; then
		echo "=> netd форкает ребёнка, но exec dnsmasq НЕ происходит. Искать причину падения до exec:"
		echo "   SELinux exec, seccomp/SIGSYS, OOM/сигнал, ошибка posix_spawn, хуки execve (BakaSU)."
	else
		echo "=> netd не форкает dnsmasq в этом окне. Скорее всего, попытка уже была раньше"
		echo "   (после загрузки/старта netd), сокет остался мёртвым. Перезагрузите телефон и"
		echo "   запустите скрипт сразу после загрузки:  ./collect_hotspot_diag.sh --reboot"
	fi
} >"$sum" 2>&1

# ---------------------------------------------------------------- упаковка
tar -czf "${OUT}.tar.gz" "$OUT" 2>/dev/null || true
log "готово: ${OUT}/"
log "главный файл: ${OUT}/summary.txt"
echo
sed -n '/--- ВЕРДИКТ (авто) ---/,$p' "$sum"
