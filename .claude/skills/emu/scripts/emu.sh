#!/usr/bin/env bash
#
# emu.sh - Android Emulator / iOS Simulator を 1 台ずつ共有し、worktree 間で順番に占有する
#
# Usage:
#   emu.sh acquire <android|ios> [--no-wait]
#                       デバイスの使用権を取得して起動し、flutter のデバイスIDを出力
#                       他の worktree が使用中なら解放されるまで待つ (--no-wait: 待たずに exit 3)
#   emu.sh id <android|ios>
#                       この worktree が使用権を持っていればデバイスIDを出力 (なければ exit 1)
#   emu.sh release [android|ios] [--shutdown] [--force]
#                       使用権を解放 (--shutdown: デバイスも停止 / --force: 他 worktree の使用権も解放)
#   emu.sh status       使用状況を表示
#
# Environment Variables:
#   EMU_ANDROID_AVD      使用する AVD 名 (default: `emulator -list-avds` の先頭)
#   EMU_IOS_DEVICE       使用する Simulator の UDID or 名前
#                        (default: 起動中の iPhone → 最新ランタイムの最新 "iPhone NN")
#   EMU_WAIT_TIMEOUT     待機の上限秒数 (default: 3600, 0 で無制限)
#   EMU_STALE_SECONDS    使用権が最後に使われてからこの秒数を過ぎ、デバイスを使うプロセスも
#                        なければ、解放し忘れとみなして解放する (default: 300, 0 で無効)
#   EMU_HEADLESS         1 ならウィンドウを表示しない
#   EMU_STATE_DIR        状態保存先 (default: <プロジェクトルート>/.emu)
#                        プロジェクトルート = メインの worktree (全 worktree で共有される場所)
#
# 使用権の情報は $EMU_STATE_DIR/<platform>.lease に保存する。
# 使用権を持つ worktree が削除されていれば、その使用権は自動で解放される。
# 使用権の「最後に使った時刻」は、持ち主の worktree で acquire / id を実行するたびに更新される。

set -euo pipefail

die() { echo "⚠️ E: $*" >&2; exit 1; }
log() { echo "$*" >&2; }

# 全 worktree で共有されるよう、メインの worktree (= git common dir の親) をプロジェクトルートとする
default_state_dir() {
  local common root exclude
  common=$(git rev-parse --path-format=absolute --git-common-dir 2>/dev/null) ||
    die "git リポジトリの中で実行するか、EMU_STATE_DIR を指定してください"
  root=$(dirname "$common")
  exclude="$common/info/exclude"
  if ! grep -qx '/.emu/' "$exclude" 2>/dev/null; then
    mkdir -p "$(dirname "$exclude")"
    echo '/.emu/' >>"$exclude"
  fi
  echo "$root/.emu"
}

STATE_DIR="${EMU_STATE_DIR:-$(default_state_dir)}"
LOCK_DIR="$STATE_DIR/.lock"
SDK="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-$HOME/Library/Android/sdk}}"
PORT_MIN=5554
PORT_MAX=5680
LOCKED=0

# ---------------------------------------------------------------- lock

lock() {
  local i=0
  mkdir -p "$STATE_DIR"
  until mkdir "$LOCK_DIR" 2>/dev/null; do
    i=$((i + 1))
    [ "$i" -gt 600 ] && die "ロック取得タイムアウト。他の emu.sh が動いていなければ削除してください: $LOCK_DIR"
    sleep 0.1
  done
  LOCKED=1
}

unlock() {
  if [ "$LOCKED" = 1 ]; then
    rmdir "$LOCK_DIR" 2>/dev/null || true
    LOCKED=0
  fi
}
trap unlock EXIT

# ---------------------------------------------------------------- lease

current_worktree() {
  git rev-parse --show-toplevel 2>/dev/null || die "git worktree の中で実行してください"
}

lease_file() { echo "$STATE_DIR/$1.lease"; }

lease_get() { # <platform> <key>
  local f
  f=$(lease_file "$1")
  [ -f "$f" ] && sed -n "s/^$2=//p" "$f" || true
}

# 使用権の持ち主を返す (持ち主の worktree が消えていれば解放して空を返す)
lease_holder() {
  local holder
  holder=$(lease_get "$1" path)
  if [ -n "$holder" ] && [ ! -d "$holder" ]; then
    log "🧹 削除済み worktree の使用権を解放しました: $holder"
    rm -f "$(lease_file "$1")"
    holder=""
  fi
  echo "$holder"
}

lease_set() { # <platform> <path> <device> [pid]
  local f since
  f=$(lease_file "$1")
  since=$(lease_get "$1" since)
  [ "$(lease_get "$1" path)" = "$2" ] && [ -n "$since" ] || since=$(date +%s)
  {
    echo "path=$2"
    echo "device=$3"
    echo "since=$since"
    echo "used=$(date +%s)"
    echo "pid=${4:-}"   # デバイスを用意中の emu.sh (用意が終われば空)
  } >"$f.tmp"
  mv "$f.tmp" "$f"
}

# 最後に使った時刻を更新する
lease_touch() { # <platform>
  lease_set "$1" "$(lease_get "$1" path)" "$(lease_get "$1" device)" "$(lease_get "$1" pid)"
}

lease_used() { # <platform>
  local used
  used=$(lease_get "$1" used)
  echo "${used:-$(lease_get "$1" since)}"
}

# worktree 内で、デバイスを使うプロセス (flutter run / drive / test、xcodebuild test など) を返す
device_processes() { # <worktree>
  local pid cmd cwd
  ps -axo pid=,command= 2>/dev/null |
    grep -E 'flutter_tools\.snapshot (run|drive|test|attach|install|screenshot|logs)( |$)|xcodebuild .*test|maestro|patrol ' |
    grep -v grep |
    while read -r pid cmd; do
      cwd=$(lsof -a -p "$pid" -d cwd -Fn 2>/dev/null | sed -n 's/^n//p')
      case "$cwd/" in "$1"/*) echo "$pid ${cmd:0:80}" ;; esac
    done
}

# 解放し忘れの使用権なら解放して成功を返す (ロック中に呼ぶこと)
lease_release_stale() { # <platform>
  local stale="${EMU_STALE_SECONDS:-300}" holder used idle pid procs
  [ "$stale" != 0 ] || return 1
  holder=$(lease_get "$1" path)
  [ -n "$holder" ] || return 1
  used=$(lease_used "$1")
  [ -n "$used" ] || return 1
  idle=$(($(date +%s) - used))
  [ "$idle" -ge "$stale" ] || return 1
  pid=$(lease_get "$1" pid)
  if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
    return 1 # デバイスを起動中
  fi
  procs=$(device_processes "$holder")
  if [ -n "$procs" ]; then
    log "ℹ️ $1 の使用権は $((idle / 60)) 分使われていませんが、デバイスを使うプロセスがあるため解放しません ($holder)"
    log "$procs"
    return 1
  fi
  rm -f "$(lease_file "$1")"
  log "🧹 $((idle / 60)) 分使われていない使用権を、解放し忘れとみなして解放しました: $holder"
  return 0
}

fmt_since() {
  [ -n "$1" ] || { echo "?"; return; }
  date -d "@$1" '+%Y-%m-%d %H:%M' 2>/dev/null || date -r "$1" '+%Y-%m-%d %H:%M' 2>/dev/null || echo "?"
}

# ---------------------------------------------------------------- android

find_bin() {
  if [ -x "$SDK/$1" ]; then
    echo "$SDK/$1"
  elif command -v "$2" >/dev/null 2>&1; then
    command -v "$2"
  else
    die "$2 が見つかりません (ANDROID_HOME=$SDK)"
  fi
}

ADB=""
EMU=""
android_init() {
  ADB=$(find_bin platform-tools/adb adb)
  EMU=$(find_bin emulator/emulator emulator)
}

base_avd() {
  if [ -n "${EMU_ANDROID_AVD:-}" ]; then
    echo "$EMU_ANDROID_AVD"
    return
  fi
  local avd
  avd=$("$EMU" -list-avds 2>/dev/null | grep -v '^INFO' | head -n1 || true)
  [ -n "$avd" ] || die "AVD がありません。Android Studio などで作成してください"
  echo "$avd"
}

android_serials() {
  "$ADB" devices 2>/dev/null | awk 'NR>1 && $1 ~ /^emulator-/ {print $1}'
}

android_running() {
  android_serials | grep -qx "$1"
}

android_avd_of() {
  "$ADB" -s "$1" emu avd name 2>/dev/null | head -n1 | tr -d '\r'
}

port_in_use() {
  lsof -nP -iTCP:"$1" -sTCP:LISTEN >/dev/null 2>&1 ||
    lsof -nP -iTCP:"$(($1 + 1))" -sTCP:LISTEN >/dev/null 2>&1
}

wait_android_boot() { # <serial> [pid]
  local i=0
  until [ "$("$ADB" -s "$1" shell getprop sys.boot_completed 2>/dev/null | tr -d '\r')" = 1 ]; do
    if [ -n "${2:-}" ] && ! kill -0 "$2" 2>/dev/null; then
      tail -n 20 "$STATE_DIR/android.log" >&2 || true
      die "エミュレータが終了しました (log: $STATE_DIR/android.log)"
    fi
    i=$((i + 1))
    [ "$i" -gt 180 ] && die "起動タイムアウト (log: $STATE_DIR/android.log)"
    sleep 2
  done
}

# 共有エミュレータのシリアルを返す (未起動なら起動する)
android_device() {
  local avd serial port p pid
  avd=$(base_avd)
  for serial in $(android_serials); do
    if [ "$(android_avd_of "$serial")" = "$avd" ]; then
      wait_android_boot "$serial"
      echo "$serial"
      return
    fi
  done

  port=""
  p=$PORT_MIN
  while [ "$p" -le "$PORT_MAX" ]; do
    if ! port_in_use "$p" && ! android_running "emulator-$p"; then
      port=$p
      break
    fi
    p=$((p + 2))
  done
  [ -n "$port" ] || die "空いているエミュレータ用ポートがありません"

  local args=(-avd "$avd" -port "$port" -no-boot-anim)
  [ "${EMU_HEADLESS:-0}" = 1 ] && args+=(-no-window)
  log "🚀 $avd を emulator-$port として起動します"
  nohup "$EMU" "${args[@]}" >"$STATE_DIR/android.log" 2>&1 </dev/null &
  pid=$!
  log "⏳ 起動完了を待っています..."
  wait_android_boot "emulator-$port" "$pid"
  echo "emulator-$port"
}

android_alive() { android_running "$1"; }

android_shutdown() {
  local i=0
  android_running "$1" || return 0
  "$ADB" -s "$1" emu kill >/dev/null 2>&1 || true
  while android_running "$1" && [ "$i" -lt 30 ]; do
    sleep 1
    i=$((i + 1))
  done
  log "🛑 $1 を停止しました"
}

# ---------------------------------------------------------------- ios

sims_json() { xcrun simctl list devices -j; }

sim_state() {
  sims_json | jq -r --arg u "$1" '.devices[][] | select(.udid == $u) | .state'
}

# 共有 Simulator の UDID を返す (未起動なら起動する)
ios_device() {
  local udid="" json
  json=$(sims_json)

  if [ -n "${EMU_IOS_DEVICE:-}" ]; then
    udid=$(echo "$json" | jq -r --arg d "$EMU_IOS_DEVICE" '
      [.devices | to_entries[] | .value[] | select(.isAvailable and (.udid == $d or .name == $d))]
      | (map(select(.state == "Booted")) + .)[0].udid // empty')
    [ -n "$udid" ] || die "Simulator が見つかりません: EMU_IOS_DEVICE=$EMU_IOS_DEVICE"
  fi

  if [ -z "$udid" ]; then
    udid=$(echo "$json" | jq -r '
      [.devices[][] | select(.isAvailable and .state == "Booted" and (.name | startswith("iPhone")))][0].udid // empty')
  fi

  if [ -z "$udid" ]; then
    udid=$(echo "$json" | jq -r '
      [.devices | to_entries[] | select(.key | test("SimRuntime\\.iOS-"))
        | .key as $rt | ($rt | capture("iOS-(?<v>[0-9-]+)$").v | split("-") | map(tonumber)) as $ver
        | .value[] | select(.isAvailable and (.name | test("^iPhone [0-9]+$")))
        | {udid, ver: $ver, num: (.name | ltrimstr("iPhone ") | tonumber)}]
      | sort_by(.ver, .num) | last | .udid // empty')
  fi
  [ -n "$udid" ] || die "iPhone の Simulator がありません。EMU_IOS_DEVICE を指定するか Xcode で作成してください"

  if [ "$(sim_state "$udid")" != "Booted" ]; then
    log "🚀 Simulator $udid を起動します"
    xcrun simctl boot "$udid"
  fi
  if [ "${EMU_HEADLESS:-0}" != 1 ]; then
    open -a Simulator --args -CurrentDeviceUDID "$udid"
  fi
  log "⏳ 起動完了を待っています..."
  xcrun simctl bootstatus "$udid" >/dev/null
  echo "$udid"
}

ios_alive() { [ "$(sim_state "$1")" = "Booted" ]; }

ios_shutdown() {
  ios_alive "$1" || return 0
  xcrun simctl shutdown "$1" || true
  log "🛑 $1 を停止しました"
}

# ---------------------------------------------------------------- commands

check_platform() {
  case "${1:-}" in android | ios) ;; *) usage ;; esac
  [ "$1" = android ] && android_init
  return 0
}

cmd_acquire() {
  local platform="$1" nowait="$2" me holder last="" start device
  me=$(current_worktree)
  start=$(date +%s)
  local timeout="${EMU_WAIT_TIMEOUT:-3600}"

  while :; do
    lock
    holder=$(lease_holder "$platform")
    if [ -z "$holder" ] || [ "$holder" = "$me" ]; then
      # 起動中に他から取られないよう、先に使用権を確保してからデバイスを用意する
      lease_set "$platform" "$me" "$(lease_get "$platform" device)" "$$"
      unlock
      break
    fi
    if lease_release_stale "$platform"; then
      unlock
      continue # 取得をリトライ
    fi
    unlock

    if [ "$nowait" = 1 ]; then
      log "🔒 $platform は使用中です: $holder"
      exit 3
    fi
    if [ "$holder" != "$last" ]; then
      log "⏳ $platform は使用中です。解放を待っています... ($holder, $(fmt_since "$(lease_get "$platform" since)")〜, 最終使用 $(fmt_since "$(lease_used "$platform")"))"
      last=$holder
    fi
    if [ "$timeout" != 0 ] && [ $(($(date +%s) - start)) -ge "$timeout" ]; then
      die "待機タイムアウト (${timeout}s)。使用中: $holder"
    fi
    sleep 5
  done

  if ! device=$("${platform}_device"); then
    lock
    [ "$(lease_get "$platform" path)" = "$me" ] && rm -f "$(lease_file "$platform")"
    unlock
    exit 1
  fi
  lock
  lease_set "$platform" "$me" "$device"
  unlock
  log "✅ $platform の使用権を取得しました: $device"
  echo "$device"
}

cmd_id() {
  local platform="$1" me device
  me=$(current_worktree)
  [ "$(lease_holder "$platform")" = "$me" ] || return 1
  device=$(lease_get "$platform" device)
  [ -n "$device" ] && "${platform}_alive" "$device" || return 1
  lock
  [ "$(lease_get "$platform" path)" = "$me" ] && lease_touch "$platform"
  unlock
  echo "$device"
}

cmd_release() {
  local platform="$1" shutdown="$2" force="$3" me holder device
  me=$(current_worktree)
  lock
  holder=$(lease_holder "$platform")
  if [ -z "$holder" ]; then
    unlock
    return 0
  fi
  if [ "$holder" != "$me" ] && [ "$force" != 1 ]; then
    unlock
    log "ℹ️ $platform の使用権は他の worktree が持っています ($holder)。解放するには --force"
    return 0
  fi
  device=$(lease_get "$platform" device)
  rm -f "$(lease_file "$platform")"
  unlock
  log "🔓 $platform の使用権を解放しました ($holder)"
  if [ "$shutdown" = 1 ] && [ -n "$device" ]; then
    [ "$platform" = android ] && android_init
    "${platform}_shutdown" "$device"
  fi
}

cmd_status() {
  local cur platform holder mark
  mkdir -p "$STATE_DIR"
  cur=$(git rev-parse --show-toplevel 2>/dev/null || true)
  for platform in android ios; do
    holder=$(lease_holder "$platform")
    if [ -z "$holder" ]; then
      echo "$platform: 空き"
    else
      mark=""
      [ "$holder" = "$cur" ] && mark=" (この worktree)"
      echo "$platform: $(lease_get "$platform" device) 使用中 - $holder$mark, $(fmt_since "$(lease_get "$platform" since)")〜, 最終使用 $(fmt_since "$(lease_used "$platform")")"
    fi
  done
}

usage() { sed -n '3,25p' "$0" | sed 's/^# \{0,1\}//' >&2; exit 1; }

# ---------------------------------------------------------------- main

cmd="${1:-}"
[ -n "$cmd" ] || usage
shift

case "$cmd" in
acquire)
  platform="${1:-}"
  check_platform "$platform"
  nowait=0
  [ "${2:-}" = "--no-wait" ] && nowait=1
  cmd_acquire "$platform" "$nowait"
  ;;
id)
  check_platform "${1:-}"
  cmd_id "$1"
  ;;
release)
  platform="" shutdown=0 force=0
  for a in "$@"; do
    case "$a" in
    android | ios) platform="$a" ;;
    --shutdown) shutdown=1 ;;
    --force) force=1 ;;
    *) usage ;;
    esac
  done
  for p in android ios; do
    if [ -z "$platform" ] || [ "$platform" = "$p" ]; then cmd_release "$p" "$shutdown" "$force"; fi
  done
  ;;
status) cmd_status ;;
*) usage ;;
esac
