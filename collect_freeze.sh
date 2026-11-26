#!/system/bin/sh
# Collect evidence DURING the app-launch freeze. Does not require root.
# Usage (from PC):  adb push collect_freeze.sh /data/local/tmp/
#                   adb shell sh /data/local/tmp/collect_freeze.sh
# Run it while the phone is frozen (right after opening Chrome / any app).

OUT=/data/local/tmp/freeze-$(date +%Y%m%d-%H%M%S)
mkdir -p "$OUT"

echo "saving to $OUT"

echo "=== unix sockets (zygote/usap) ==="
cat /proc/net/unix 2>/dev/null | grep -iE 'zygote|usap|subspecies' > "$OUT/01-unix-zygote.txt"
cat /proc/net/unix > "$OUT/01-unix-all.txt"

echo "=== /dev/socket listing ==="
ls -la /dev/socket/ > "$OUT/02-dev-socket.txt" 2>&1

echo "=== processes ==="
ps -A -o PID,PPID,STAT,NAME > "$OUT/03-ps.txt" 2>&1

echo "=== per-process state (zygote / zygote_next / system_server) ==="
for p in $(ps -A -o PID,NAME 2>/dev/null | grep -iE 'zygote|system_server' | awk '{print $1}'); do
    echo "----- pid $p ($(cat /proc/$p/comm 2>/dev/null)) -----"
    echo "comm: $(cat /proc/$p/comm 2>/dev/null)"
    grep -E '^(Name|State|Pid|PPid|Threads):' /proc/$p/status 2>/dev/null
    echo "wchan: $(cat /proc/$p/wchan 2>/dev/null)"
    echo "syscall: $(cat /proc/$p/syscall 2>/dev/null)"
    echo "threads:"
    for t in /proc/$p/task/*; do
        echo "  tid=$(basename $t) comm=$(cat $t/comm 2>/dev/null) state=$(awk '{print $3}' $t/stat 2>/dev/null) wchan=$(cat $t/wchan 2>/dev/null)"
    done
done > "$OUT/04-proc-state.txt" 2>&1

echo "=== load / pressure ==="
cat /proc/loadavg > "$OUT/05-load.txt" 2>&1
cat /proc/pressure/cpu /proc/pressure/memory /proc/pressure/io >> "$OUT/05-load.txt" 2>&1

echo "=== recent zygote spam count ==="
logcat -d -b main 2>/dev/null | grep -ac 'Got error connecting to zygote' > "$OUT/06-zygote-retries.txt" 2>&1
logcat -d -b main 2>/dev/null | grep -a 'Got error connecting to zygote' | head -3 >> "$OUT/06-zygote-retries.txt" 2>&1
logcat -d -b main 2>/dev/null | grep -a 'Got error connecting to zygote' | tail -3 >> "$OUT/06-zygote-retries.txt" 2>&1

echo "done -> $OUT"
ls -la "$OUT"
