#!/usr/bin/env bash
# Самодостаточные синтетические сценарии 3.19. Не используют настоящее Android-железо.
# bash tests/monitor/v319.sh [путь к monitor.sh] [путь к исходной 3.18 для сравнения]
# Требуются Bash, Python 3 (проверка сигналов), обычные Linux CLI; BWK_AWK — опционально.
set -u
export LC_ALL=C
HERE=$(cd "$(dirname "$0")" && pwd -P)
SCRIPT=$(realpath "${1:-$HERE/../../scripts/linux/monitor.sh}")
OLD=${2:-}; [ -z "$OLD" ] || OLD=$(realpath "$OLD")
T=$(mktemp -d); T=$(realpath "$T"); trap 'rm -rf "$T"' EXIT
export TMPDIR="$T" NO_COLOR=1
mkdir -p "$T/bin" "$T/pixel/proc" "$T/poco/proc"
PASS=0 FAIL=0
pass() { printf 'PASS %s\n' "$1"; PASS=$((PASS+1)); }
fail() { printf 'FAIL %s\n' "$1"; FAIL=$((FAIL+1)); }
assert() { local label=$1; shift; if "$@"; then pass "$label"; else fail "$label"; fi; }
contains() { grep -Fq -- "$2" "$1"; }
absent() { ! grep -Fq -- "$2" "$1"; }
write() { mkdir -p "$(dirname "$1")"; printf '%s\n' "$2" > "$1"; }
for dev in pixel poco; do
  root="$T/$dev"
  write "$root/proc/stat" 'cpu 10 0 20 100 0 0 0 0 0 0'
  write "$root/proc/loadavg" '0.10 0.20 0.30 1/100 100'
  write "$root/proc/cmdline" 'androidboot.verifiedbootstate=orange androidboot.vbmeta.device_state=unlocked'
  write "$root/hal.txt" $'Thermal Status: 0\nHAL Ready: true\nCached temperatures:\n Temperature{mValue=37.4, mType=3, mName=VIRTUAL-SKIN, mStatus=0}\n Temperature{mValue=150.0, mType=3, mName=INVALID_HOT, mStatus=0}\n Temperature{mValue=-10.0, mType=0, mName=INVALID_COLD, mStatus=0}'
  write "$root/system.txt" $'spoof_trickystore_enabled=1\nspoof_pif_enabled=1'
  write "$root/secure.txt" $'spoof_trickystore_keybox=<AndroidAttestation>\nSYNTHETIC_SECRET_DO_NOT_LOG==\n</AndroidAttestation>\nspoof_trickystore_keybox_source=official\nspoof_trickystore_last_revocation_status=EXPIRING_SOON\nspoof_trickystore_last_revocation_reason=2026-11-29\nspoof_trickystore_target=org.example.app\npi_pp_spoof=0\npi_tensor_spoof=0'
  write "$root/pif.txt" '{"MODEL":"Fixture","PRODUCT":"fixture","_canary_release_date":"2026-10-19"}'
  : > "$root/logcat.txt"
  : > "$root/proc/cpuinfo"
  if [ "$dev" = pixel ]; then
    write "$root/props.txt" $'[ro.product.model]: [Pixel 8 Pro fixture]\n[ro.product.device]: [husky]\n[ro.soc.model]: [Tensor G3]\n[ro.build.version.release]: [17]\n[ro.build.version.sdk]: [37]'
    count=9
  else
    write "$root/props.txt" $'[ro.product.model]: [POCO F3 fixture]\n[ro.product.device]: [alioth]\n[ro.soc.model]: [SM8250]\n[ro.build.version.release]: [17]\n[ro.build.version.sdk]: [37]\n[ro.evolution.version]: [12.3]\n[ro.evolution.display.version]: [12.3-20261127]\n[init.svc.mi_thermald]: [running]'
    write "$root/hal.txt" $'HAL Ready: false'
    count=8
  fi
  for ((i=0;i<count;i++)); do
    if [ "$dev" = pixel ]; then
      impl=0x41; if ((i<4)); then part=0xd46; elif ((i<8)); then part=0xd4d; else part=0xd4e; fi
    else
      if ((i<4)); then impl=0x51; part=0x805; else impl=0x41; part=0xd0d; fi
    fi
    printf 'processor\t: %s\nCPU implementer\t: %s\nCPU part\t: %s\n\n' "$i" "$impl" "$part" >> "$root/proc/cpuinfo"
  done
  for id in 0 4 $((count-1)); do
    policy="$root/sys/devices/system/cpu/cpufreq/policy$id"
    case $id in 0) cpus='0 1 2 3';; 4) cpus='4 5 6'; [ "$dev" = pixel ] && cpus='4 5 6 7';; *) cpus=$id;; esac
    write "$policy/related_cpus" "$cpus"; write "$policy/scaling_cur_freq" 1200000
    write "$policy/scaling_max_freq" 2000000; write "$policy/cpuinfo_max_freq" 2000000
    write "$policy/scaling_governor" schedutil
  done
  write "$root/sys/class/thermal/cooling_device0/type" thermal-cpufreq-0
  write "$root/sys/class/thermal/cooling_device0/cur_state" 0
  write "$root/sys/class/thermal/cooling_device0/max_state" 5
  for spec in '0:LITTLE:44000' '1:MID:50000' '2:BIG:54000' '3:LITTLE:45000' '4:INVALID_COLD:-10000' '5:INVALID_HOT:150000'; do
    IFS=: read -r idx type val <<< "$spec"
    [ "$dev" = pixel ] || continue
    write "$root/sys/class/thermal/thermal_zone$idx/type" "$type"
    write "$root/sys/class/thermal/thermal_zone$idx/temp" "$val"
  done
  if [ "$dev" = poco ]; then
    for ((i=0;i<4;i++)); do
      write "$root/sys/class/thermal/thermal_zone$i/type" "cpu-0-$i-usr"
      write "$root/sys/class/thermal/thermal_zone$i/temp" $((40000+i*1000))
    done
    for ((i=0;i<8;i++)); do
      write "$root/sys/class/thermal/thermal_zone$((i+4))/type" "cpu-1-$i-usr"
      write "$root/sys/class/thermal/thermal_zone$((i+4))/temp" $((45000+i*1000))
    done
  fi
done
cat > "$T/bin/getprop" <<'EOF'
#!/bin/sh
cat "$MONITOR_SYSROOT/props.txt"
EOF
cat > "$T/bin/dumpsys" <<'EOF'
#!/bin/sh
case "$1" in
 thermalservice)
  if [ "${THERMAL_HANG:-0}" = 1 ]; then
    printf '%s\n' "$$" > "$MONITOR_SYSROOT/thermal.pid"
    sleep 60 & printf '%s\n' "$!" > "$MONITOR_SYSROOT/thermal.child"; wait
  else cat "$MONITOR_SYSROOT/hal.txt"; fi;;
 package) printf '    versionName=1.2\n    codePath=/fixture/no-apk\n';;
 *) :;;
esac
EOF
cat > "$T/bin/logcat" <<'EOF'
#!/bin/sh
cat "$MONITOR_SYSROOT/logcat.txt"
exit "${LOGCAT_RC:-0}"
EOF
cat > "$T/bin/settings" <<'EOF'
#!/bin/sh
case "$1/$2/$3" in
 list/system/) cat "$MONITOR_SYSROOT/system.txt";;
 list/secure/) cat "$MONITOR_SYSROOT/secure.txt"; exit "${SECURE_RC:-0}";;
 get/secure/spoof_pif_config) cat "$MONITOR_SYSROOT/pif.txt";;
 get/secure/spoof_trickystore_keybox) printf '%s\n' 'SYNTHETIC_SECRET_DO_NOT_LOG'; exit 99;;
 *) printf 'null\n';;
esac
EOF
cat > "$T/bin/date" <<'EOF'
#!/bin/sh
if [ "$*" = '-u +%Y-%m-%d' ]; then printf '%s\n' '2026-11-27'; else exec /bin/date "$@"; fi
EOF
chmod +x "$T/bin/"*
export PATH="$T/bin:$PATH"
export MONITOR_SYSROOT="$T/pixel"
run() { local name=$1 expected=$2 root=$3; shift 3; MONITOR_SYSROOT="$root" bash "$SCRIPT" -f "$@" > "$T/$name.out" 2> "$T/$name.err"; local rc=$?; assert "$name rc=$expected" test "$rc" -eq "$expected"; assert "$name stderr пуст" test ! -s "$T/$name.err"; }
assert 'bash -n исходника' bash -n "$SCRIPT"
# Синтетическая baseline регрессия в неизменённых строках CPU (без ограничения частот).
if [ -n "$OLD" ]; then
  assert 'bash -n 3.18' bash -n "$OLD"
  printf 'pixel_cpu|%s|%s||-f -d cpu\npoco_cpu|%s|%s||-f -d cpu\n' "$T/bin" "$T/pixel" "$T/bin" "$T/poco" > "$T/scenarios"
  mkdir -p "$T/baseline" "$T/regress"
  if OUT="$T/baseline" bash "$HERE/regress.sh" "$OLD" "$OLD" "$T/scenarios"; then pass 'baseline 3.18 vs 3.18'; else fail 'baseline 3.18 vs 3.18'; fi
  if OUT="$T/regress" bash "$HERE/regress.sh" "$OLD" "$SCRIPT" "$T/scenarios"; then pass 'regress CPU 3.18 vs 3.19'; else fail 'regress CPU 3.18 vs 3.19'; fi
fi
# Классификация шума, повторов, фатальных маркеров и недоступных буферов.
# Количество по тегам повторяет ТЗ, тексты сообщений синтетические.
for ((i=0;i<1285;i++)); do
  if ((i<836)); then tag=GAF; elif ((i<1228)); then tag=GHAWB; elif ((i<1261)); then tag=GABC; else tag=Vendor; fi
  printf '11-27 12:00:00.001  123  456 E %s : synthetic noise %s\n' "$tag" "$i"
done > "$T/pixel/logcat.txt"
if [ -n "$OLD" ]; then
  MONITOR_SYSROOT="$T/pixel" bash "$OLD" -f -d logcat > "$T/old_noise.out" 2> "$T/old_noise.err"
  assert '3.18 воспроизведён ложный WARN' test "$?" -eq 1
  assert '3.18 logcat stderr пуст' test ! -s "$T/old_noise.err"
fi
run log_noise 0 "$T/pixel" -d logcat
assert '1261 строк известного шума исключена' contains "$T/log_noise.out" 'Известный шум : 1261'
assert '24 остальных ошибки' contains "$T/log_noise.out" 'Уник. ошибок  : 24'
for ((i=0;i<3100;i++)); do printf '11-27 12:00:00.001  123  456 E Vendor : repeat\n'; done > "$T/pixel/logcat.txt"
run log_repeat 0 "$T/pixel" -d logcat
assert 'повторы считаются один раз' contains "$T/log_repeat.out" 'Уник. ошибок  : 1'
for ((i=0;i<3000;i++)); do printf '11-27 12:00:00.001  123  456 E Vendor : distinct %s\n' "$i"; done > "$T/pixel/logcat.txt"
run log_threshold 1 "$T/pixel" -d logcat
cat > "$T/poco/logcat.txt" <<'EOF'
--------- beginning of crash
11-27 12:00:00.001  123  456 E AndroidRuntime: FATAL EXCEPTION: main
11-27 12:00:00.002  123  456 E AndroidRuntime: java.lang.IllegalStateException: synthetic
11-27 12:00:00.003  123  456 E AndroidRuntime:     at org.example.Test.main(Test.java:1)
11-27 12:00:00.004  321  654 E GAF: sample log says FATAL EXCEPTION: main
11-27 12:00:00.005  222  333 F libc: Fatal signal 11 (SIGSEGV) in tid 333
11-27 12:00:00.006  555  666 E ActivityManager: ANR in org.example.app
11-27 12:00:00.007  555  666 E ActivityManager: Reason: synthetic fixture
EOF
run log_crash 2 "$T/poco" -d logcat
assert '2 fatal, 1 ANR' contains "$T/log_crash.out" 'Сбои / ANR    : 2 / 1'
assert 'кадр стека сохранён' contains "$T/log_crash.out" 'org.example.Test.main'
cp "$T/poco/logcat.txt" "$T/poco/logcat_mixed.txt"
for ((i=0;i<18;i++)); do printf '11-27 12:00:00.001  %s  456 E AndroidRuntime: FATAL EXCEPTION: main\n' "$((100+i))"; done > "$T/poco/logcat.txt"
run log_18_crashes 2 "$T/poco" -d logcat
assert '18 фатальных маркеров' contains "$T/log_18_crashes.out" 'Сбои / ANR    : 18 / 0'
assert 'выведены только первые 5 событий' test "$(grep -c '›.*FATAL EXCEPTION' "$T/log_18_crashes.out")" -eq 5
mv "$T/poco/logcat_mixed.txt" "$T/poco/logcat.txt"
LOGCAT_RC=1 run log_partial 2 "$T/poco" -d logcat
assert "сбой из частичного вывода" contains "$T/log_partial.out" "частичный вывод"
: > "$T/poco/logcat.txt"
LOGCAT_RC=1 run log_fail 1 "$T/poco" -d logcat
assert 'неуспешный сбор не ОК' contains "$T/log_fail.out" 'Logcat недоступен'
printf '%s\n' 'unknown format' > "$T/pixel/logcat.txt"
run log_format 1 "$T/pixel" -d logcat
: > "$T/pixel/logcat.txt"
run log_empty 0 "$T/pixel" -d logcat
run log_disabled 0 "$T/pixel" -n -d logcat
# CPU/Thermal: диапазоны CPU, привязка cooling_device, границы температур.
write "$T/pixel/sys/devices/system/cpu/cpufreq/policy0/related_cpus" '0-3'
write "$T/pixel/sys/devices/system/cpu/cpufreq/policy4/related_cpus" '4-7'
write "$T/pixel/sys/devices/system/cpu/cpufreq/policy0/scaling_max_freq" 1500000
write "$T/pixel/sys/devices/system/cpu/cpufreq/policy4/scaling_max_freq" 1800000
write "$T/pixel/sys/class/thermal/cooling_device0/cur_state" 2
run pixel_cpu 0 "$T/pixel" -d cpu,thermal
assert 'Tensor 4 A510' contains "$T/pixel_cpu.out" '4× A510'
assert 'Tensor 4 A715' contains "$T/pixel_cpu.out" '4× A715'
assert 'Tensor 1 X3' contains "$T/pixel_cpu.out" '1× X3'
assert 'cooling matched' contains "$T/pixel_cpu.out" 'охлаждение активно: thermal-cpufreq-0'
assert 'unknown cause' contains "$T/pixel_cpu.out" 'причина не подтверждена'
assert 'duplicate zone max' contains "$T/pixel_cpu.out" '45.0°C'
assert 'VIRTUAL-SKIN' contains "$T/pixel_cpu.out" '37.4°C'
assert 'invalid HAL hot omitted' absent "$T/pixel_cpu.out" 'INVALID_HOT'
run poco_cpu 0 "$T/poco" -d cpu,thermal
assert 'POCO prime thermal' contains "$T/poco_cpu.out" '52.0°C'
assert 'POCO fallback mi_thermald' contains "$T/poco_cpu.out" 'mi_thermald'
MONITOR_COLS=52 run narrow 0 "$T/pixel" -d cpu,thermal
assert 'narrow marker kept' contains "$T/narrow.out" '▼'
# Эволюция: метаданные, границы 3/4 дня, disabled, недоступные настройки.
run spoof_3 1 "$T/poco" -e -d spoofing
assert 'keybox status' contains "$T/spoof_3.out" 'Срок keybox'
assert 'canary 3 days' contains "$T/spoof_3.out" 'осталось 3 дн.'
assert 'секрет не отображён' absent "$T/spoof_3.out" 'SYNTHETIC_SECRET_DO_NOT_LOG'
write "$T/poco/secure.txt" $'spoof_trickystore_keybox=<AndroidAttestation>synthetic</AndroidAttestation>\nspoof_trickystore_last_revocation_status=VALID'
write "$T/poco/pif.txt" '{"MODEL":"Fixture","_canary_release_date":"2026-10-20"}'
run spoof_4 0 "$T/poco" -e -d spoofing
assert 'canary 4 days' contains "$T/spoof_4.out" 'осталось 4 дн.'
write "$T/poco/pif.txt" '{"MODEL":"Fixture","_canary_release_date":"2026-10-16"}'
run spoof_0 1 "$T/poco" -e -d spoofing
assert 'canary today' contains "$T/spoof_0.out" 'дата окончания сегодня'
write "$T/poco/system.txt" $'spoof_trickystore_enabled=0\nspoof_pif_enabled=0'
run spoof_disabled 0 "$T/poco" -e -d spoofing
SECURE_RC=1 run spoof_unknown 1 "$T/poco" -e -d spoofing
# Вектор: два CLI-вызова, компактный JSON, произвольный порядок полей.
write "$T/pixel/data/adb/modules/vector/module.prop" $'id=vector\nname=Zygisk - Vector\nversion=2.2\ndescription=LSPosed framework'
mkdir -p "$T/pixel/data/adb/lspd"
cat > "$T/pixel/data/adb/lspd/cli" <<'EOF'
#!/bin/sh
printf '%s\n' "$*" >> "$MONITOR_SYSROOT/cli_calls"
case "$2" in
 status) printf '{"success":true,"API Version":102}\n';;
 modules) printf '{"success":true,"result":[{"STATUS":"enabled","PACKAGE":"org.example.one"},{"PACKAGE":"org.example.two","STATUS":"disabled"}]}\n';;
esac
EOF
run lsp 0 "$T/pixel" -e -d lsposed
assert 'API 102' contains "$T/lsp.out" 'API 102'
assert 'module one' contains "$T/lsp.out" 'org.example.one'
assert 'module two' contains "$T/lsp.out" 'org.example.two'
assert 'ровно два CLI вызова' test "$(wc -l < "$T/pixel/cli_calls")" -eq 2
# Изолированные функции: календарь, парсеры, файловый дескриптор, кэш, timeout.
sed '/^# ── Разбор аргументов/,$d' "$SCRIPT" > "$T/defs.sh"
export DEF_FILE="$T/defs.sh" TEST_ROOT="$T"
bash <<'EOF' > "$T/unit.out" 2> "$T/unit.err"
source "$DEF_FILE"
set -e
export TZ=UTC
for date in 2025-02-29 2026-04-31 2026-00-01 2026-12-00; do if date_day "$date"; then exit 10; fi; done
date_day 2024-02-28; a=$REPLY; date_day 2024-03-01; test "$((REPLY-a))" -eq 2
date_day 2100-02-28; a=$REPLY; date_day 2100-03-01; test "$((REPLY-a))" -eq 1
TIME_PRINTF=0; time_fmt v '%Y-%m-%d' 0; test "$v" = 1970-01-01
load_zones; test "${TZONE[LITTLE]}" = 45000; test -z "${TZONE[INVALID_COLD]:-}${TZONE[INVALID_HOT]:-}"
cpu_list '0-3,4 5 5 8 invalid 7-6'; test "${REPLY_A[*]}" = '0 1 2 3 4 5 8'
json='{"success":true,"result":[{"STATUS":"enabled","PACKAGE":"org.example.one"}]}'
parsed=$(printf '%s\n' "$json" | lsp_parse); test "$parsed" = $'org.example.one\tenabled\nOK'
parsed=$(printf '%s\n' '{"success":false,"result":[]}' | lsp_parse); test -z "$parsed"
for invalid in '{"success":true,"result":[}' '{"result":{"success":true}}' '{"success":true,"result":[{"PACKAGE":"org.example.one"}]}' '{"success":true,"result":[]}{"extra":0}'; do
  parsed=$(printf '%s\n' "$invalid" | lsp_parse); test -z "$parsed"
done
jobs_init; trap 'jobs_done' EXIT
exec 3> "$TEST_ROOT/fd3"
jget ok bash -c 'test ! -e /proc/$$/fd/3 && printf ok'; test "$REPLY" = ok
jget ok printf wrong; test "$REPLY" = ok
if jget rc bash -c 'printf partial; exit 7'; then exit 11; else test "$?" -eq 7; fi
JOB_TIMEOUT=1
job hang bash -c 'printf "%s\n" "$$" > "$TEST_ROOT/worker.pid"; sleep 60 & printf "%s\n" "$!" > "$TEST_ROOT/worker.child"; wait'
if jget hang; then exit 12; else test "$?" -eq 124; fi
test -z "$REPLY"; test "${JOB_INCOMPLETE[hang]}" = 124
for f in "$TEST_ROOT/worker.pid" "$TEST_ROOT/worker.child"; do
  if test -f "$f"; then
    p=$(cat "$f"); if test -r "/proc/$p/stat"; then read -r st < "/proc/$p/stat" || :; st="${st##*) }"; test "${st%% *}" = Z; fi
  fi
done
old_dir=$JOB_DIR; jobs_done; test ! -e "$old_dir"
jobs_init; jget again printf second; test "$REPLY" = second; jobs_done
EOF
assert 'unit suite: календарь, fallback, зоны, CPU, CLI, fd3, cache, timeout, повтор' test "$?" -eq 0
assert 'unit stderr пуст' test ! -s "$T/unit.err"
# Не допускаем зависания самого теста; проверяем реальные сигналы процесса в Linux.
python3 - "$SCRIPT" "$T" <<'PY' > "$T/signals.out" 2> "$T/signals.err"
import os,sys,subprocess,time,signal,pathlib
script,tmp=sys.argv[1:]; root=pathlib.Path(tmp)/'pixel'
for sig in (signal.SIGTERM,signal.SIGINT):
    for name in ('thermal.pid','thermal.child'):
        (root/name).unlink(missing_ok=True)
    env=dict(os.environ,MONITOR_SYSROOT=str(root),THERMAL_HANG='1',TMPDIR=tmp)
    p=subprocess.Popen(['bash',script,'-f','-d','logcat'],env=env,stdout=subprocess.PIPE,stderr=subprocess.PIPE)
    try:
        end=time.monotonic()+5
        while not (root/'thermal.child').exists() and time.monotonic()<end:
            time.sleep(.025)
        assert (root/'thermal.child').exists(), 'worker not started'
        p.send_signal(sig); out,err=p.communicate(timeout=5)
        assert p.returncode==128+sig,(p.returncode,err)
        assert not err,err
        assert not (pathlib.Path(tmp)/f'.goldenfrog_monitor.{p.pid}.jobs').exists()
        for name in ('thermal.pid','thermal.child'):
            proc=pathlib.Path('/proc')/(root/name).read_text().strip()/'stat'
            if proc.exists():
                try: state=proc.read_text().rsplit(') ',1)[1].split()[0]
                except FileNotFoundError: continue
                assert state=='Z',(sig,name,state)
        print(sig.name,'cleanup OK')
    finally:
        if p.poll() is None: p.kill(); p.communicate()
PY
assert 'SIGTERM/SIGINT: остановка, очистка каталога' test "$?" -eq 0
assert 'signals stderr пуст' test ! -s "$T/signals.err"
# Сохранение диагностики при падении теста: выводим ошибки и важные отчёты.
if [ "$FAIL" -gt 0 ]; then
  for f in "$T"/*.err; do if [ -s "$f" ]; then printf '\n--- %s ---\n' "${f##*/}"; cat "$f"; fi; done
  for f in "$T"/*.out; do printf '\n--- %s ---\n' "${f##*/}"; cat "$f"; done
fi
printf '\nИтого: %s PASS, %s FAIL\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
