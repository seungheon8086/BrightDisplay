#!/bin/bash
# macOS 업데이트 점검 자동 실행 (NFR-5)
#
# docs/os-update-check.md의 S1–S6을 순서대로 돌리고 기록을 한 폴더에 모은다.
# 빌드, 도구 실행, 엔진에 명령 넣기, 기록 모으기를 한다. 눈으로 볼 곳에서는 멈추고 묻고, 답을 기록한다.
# 통과·경고·실패는 판정하지 않는다(기록을 보고 Claude가 판정한다).
#
# 사용법:
#   Tools/os-check/run.sh [--patch] [--dry-run]
#   Tools/os-check/run.sh --help
#
# 화면을 바꾸고 엔진을 켜므로 사용자가 직접 실행한다(Claude Code는 bash -n과 --dry-run만 돌린다).
# 절차 문서: docs/os-update-check.md
#
# 이 스크립트는 이미 있는 도구(xcodebuild, swift, direct-engine-lab, direct-lab, overlay-lab, probe)를 부르기만 한다.
# 비공개 API를 직접 부르지 않고(P3), defaults write·감마·ColorSync·시스템 설정을 바꾸지 않는다(P4).
#
# bash 3.2(macOS 기본)에서 돈다. set -e는 쓰지 않는다: 한 단계가 실패해도 기록하고 다음으로 간다.
# 단, 빌드 실패는 바로 멈춘다.

set -u

# ── 상수 ──────────────────────────────────────────────────────────────
NATIVE_MAX=500                                        # N100 (절차 S2와 같음)
BUNDLE_ID="io.github.seungheon8086.AlwaysBrightDisplay"   # Tools/probe의 defaultBundleID와 같음
APP_PROJECT="AlwaysBrightDisplay/AlwaysBrightDisplay.xcodeproj"
APP_SCHEME="AlwaysBrightDisplay"
APP_BUNDLE_NAME="AlwaysBrightDisplay.app"
EXE_NAME_DEFAULT="AlwaysBrightDisplay"                # 빌드 설정의 EXECUTABLE_NAME으로 덮어씀

START_WAIT_TRIES=75         # 엔진이 시작했는지 보는 횟수 (0.2초 × 75 = 15초)
WAIT_STATUS=2               # status 뒤 기다림(초)
WAIT_NITS=3                 # nits 뒤
WAIT_OFF_ENGINE=3           # S2의 off 뒤
WAIT_OFF_OVERLAY=2          # S6의 off 뒤
WAIT_REJECT=2               # S2의 nits 1200(거부 확인) 뒤

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TTY=/dev/tty
HOME_DATA="$HOME/bright-data"
RAMP_ROOT="$HOME_DATA/probe-ramp"

# ── 인자 ──────────────────────────────────────────────────────────────
usage() {
  cat <<'EOF'
사용법:
  Tools/os-check/run.sh [--patch] [--dry-run]
  Tools/os-check/run.sh --help

  (인자 없음)  전체 S1–S6, S5는 필수 1–5 + 선택 6–9 (기준 기록, 메이저·마이너 업데이트)
  --patch      패치 범위: S1, S2, S3, S5 필수 1–5.
               끝에 "필수에 실패·경고·이상한 점이 있었나?"를 묻고 y면 S4, S5 선택, S6도 돈다
  --dry-run    할 일(단계, 실행할 명령, 엔진에 넣을 명령, 물을 질문)만 보여 준다.
               빌드·도구 실행·폴더 만들기·파일 쓰기를 하지 않는다
  --help       이 도움말

기록은 ~/bright-data/os-check/<macOS 빌드>-<yyyyMMdd>/run-<HHmmss>/ 에 모인다.
화면을 바꾸고 엔진을 켜므로 사용자가 직접 실행한다. 절차: docs/os-update-check.md
EOF
}

bad_usage() {
  printf '%s\n\n' "$1" >&2
  usage >&2
  exit 64
}

PATCH=0
DRY=0
seen_patch=0
seen_dry=0
for arg in "$@"; do
  case "$arg" in
    --help)
      usage
      exit 0
      ;;
    --patch)
      [ "$seen_patch" = 1 ] && bad_usage "같은 인자를 두 번 줬다: --patch"
      seen_patch=1
      PATCH=1
      ;;
    --dry-run)
      [ "$seen_dry" = 1 ] && bad_usage "같은 인자를 두 번 줬다: --dry-run"
      seen_dry=1
      DRY=1
      ;;
    *)
      bad_usage "모르는 인자: $arg"
      ;;
  esac
done

if [ "$DRY" = 1 ]; then
  TTY=/dev/stdout
fi

# ── 기본 도우미 ───────────────────────────────────────────────────────
now() { date +%Y-%m-%dT%H:%M:%S%z; }

# 저장소 뿌리 기준 상대 경로 (dry-run 표시용)
reldir() { if [ "$1" = "$ROOT" ]; then echo "."; else echo "${1#"$ROOT"/}"; fi; }

say() { printf '%s\n' "$*" > "$TTY"; }

# CSV 한 칸: "를 ""로 바꾸고 전체를 "로 감싼다
csv_quote() { printf '"%s"' "$(printf '%s' "$1" | sed 's/"/""/g')"; }

csv_line() {
  local out="" first=1 field
  for field in "$@"; do
    if [ "$first" = 1 ]; then first=0; else out="$out,"; fi
    out="$out$(csv_quote "$field")"
  done
  printf '%s\n' "$out"
}

# 사용자 입력은 /dev/tty에서 읽는다. 엔진 명령을 넣는 동안 표준 입출력이 파이프라서다.
# 결과는 REPLY_TEXT에 둔다.
tty_read() {
  printf '%s' "$1" > "$TTY"
  if ! IFS= read -r REPLY_TEXT < /dev/tty; then
    abort_run "터미널 입력이 끊겼다"
  fi
}

# ── 기록 폴더 ─────────────────────────────────────────────────────────
BUILD=$(sw_vers -buildVersion)
DAY=$(date +%Y%m%d)
OUT="$HOME_DATA/os-check/$BUILD-$DAY"
RUN="$OUT/run-$(date +%H%M%S)"
APP=""
[ "$DRY" = 1 ] && APP="<BUILT_PRODUCTS_DIR>/$APP_BUNDLE_NAME"
EXE="$EXE_NAME_DEFAULT"

CUR_STEP=""; CUR_NAME=""; CUR_OUT=""; CUR_START=""
RAMP_BEFORE=""

step_begin() { # step name output
  [ "$DRY" = 1 ] && return 0
  CUR_STEP=$1; CUR_NAME=$2; CUR_OUT=$3; CUR_START=$(now)
}

step_end() { # exit_code
  [ "$DRY" = 1 ] && return 0
  csv_line "$CUR_STEP" "$CUR_NAME" "$CUR_START" "$(now)" "$1" "$CUR_OUT" >> "$RUN/steps.csv"
  CUR_STEP=""
}

step_skip() { # step name
  [ "$DRY" = 1 ] && return 0
  local t
  t=$(now)
  csv_line "$1" "$2" "$t" "$t" skipped "" >> "$RUN/steps.csv"
}

collect_diagnostics_files() {
  [ "$DRY" = 1 ] && return 0
  find "$OUT" -maxdepth 1 -name 'diagnostics-*.txt' -newer "$RUN/meta.txt" 2>/dev/null | sort > "$RUN/diagnostics-files.txt"
}

finish() {
  collect_diagnostics_files
  say ""
  say "기록 폴더: $RUN"
  say "이 폴더를 Claude에게 알려 주세요."
}

# Ctrl+C: 지금 단계를 interrupted로 적고 끝낸다.
# 엔진 도구들은 같은 프로세스 그룹이라 SIGINT를 직접 받아 reset 후 끝난다(도구 쪽 동작).
on_int() {
  trap '' INT
  say ""
  say "중단됨 (Ctrl+C)"
  if [ -n "$CUR_STEP" ]; then
    step_end interrupted
  fi
  finish
  exit 130
}

abort_run() { # 이유
  say ""
  say "중단: $1"
  if [ -n "$CUR_STEP" ]; then
    step_end interrupted
  fi
  finish
  exit 1
}

# 시작 전 확인: Enter로 시작(0), s로 건너뜀(1)
confirm_start() { # step name
  if [ "$DRY" = 1 ]; then
    say "  (시작 전: Enter로 시작, s로 건너뜀)"
    return 0
  fi
  while true; do
    tty_read "[$1] $2 — Enter로 시작, s로 건너뜀: "
    case "$REPLY_TEXT" in
      "") return 0 ;;
      s|S) step_skip "$1" "$2"; say "  건너뜀"; return 1 ;;
      *) say "  Enter 또는 s만 받는다" ;;
    esac
  done
}

# 질문: y/n/s를 받고 메모 한 줄을 받아 checks.csv에 적는다. 답은 LAST_ANSWER(y|n|skip)에도 둔다.
LAST_ANSWER=""
ask() { # step item question
  local step=$1 item=$2 question=$3 answer
  if [ "$DRY" = 1 ]; then
    say "  [질문 $step $item] $question [y/n/s]"
    return 0
  fi
  while true; do
    printf '\n' > "$TTY"
    tty_read "[$step $item] $question [y/n/s]: "
    case "$REPLY_TEXT" in
      y|Y) answer=y; break ;;
      n|N) answer=n; break ;;
      s|S) answer=skip; break ;;
      *) say "  y, n, s 중 하나로 답하세요" ;;
    esac
  done
  tty_read "  메모(없으면 Enter): "
  csv_line "$(now)" "$step" "$item" "$answer" "$REPLY_TEXT" >> "$RUN/checks.csv"
  LAST_ANSWER=$answer
}

# ── 앱 켜기·끄기 ──────────────────────────────────────────────────────
app_running() { pgrep -x "$EXE" > /dev/null 2>&1; }

app_open() {
  if [ "$DRY" = 1 ]; then
    say "  \$ open \"$APP\""
    return 0
  fi
  open "$APP"
}

# 스크립트가 앱을 직접 끄지 않는다(앱은 종료할 때 밝기를 되돌린다, P5). 사용자가 메뉴에서 종료한다.
# 꺼졌으면 0, 사용자가 Enter로 건너뛰면 1. 1이면 부르는 쪽이 그 단계를 건너뛴다(앱과 도구가 동시에 밝기를 쓰지 않게).
ensure_app_off() { # step
  if [ "$DRY" = 1 ]; then
    say "  앱 끄기 확인: 켜져 있으면 \"메뉴에서 종료하세요\"를 보이고 pgrep -x <실행 파일>이 없어질 때까지 1초마다 본다(Enter로 건너뛰면 그 단계를 건너뜀, S3 제외)"
    return 0
  fi
  app_running || return 0
  say "앱이 켜져 있습니다. 메뉴에서 '종료'하세요. (Enter로 건너뜀)"
  while app_running; do
    if IFS= read -r -t 1 _ < /dev/tty; then
      csv_line "$(now)" "$1" "app-off" "skip" "앱이 켜진 채 건너뜀" >> "$RUN/checks.csv"
      say "  앱이 켜진 채 건너뜀"
      return 1
    fi
  done
  say "  앱이 꺼졌다"
  return 0
}

# ── 도구 실행 ─────────────────────────────────────────────────────────
LAST_RC=0
run_tool() { # step name output dir cmd...
  local step=$1 name=$2 output=$3 dir=$4
  shift 4
  if [ "$DRY" = 1 ]; then
    say "  \$ (cd $(reldir "$dir") && $*)"
    return 0
  fi
  step_begin "$step" "$name" "$output"
  (cd "$dir" && "$@")
  LAST_RC=$?
  step_end "$LAST_RC"
  say "  종료 코드 $LAST_RC"
}

# 엔진 시작을 기다린다: events.csv에 start 줄이 생길 때까지 0.2초마다(최대 START_WAIT_TRIES번)
wait_start() { # events.csv
  local i=0
  while [ "$i" -lt "$START_WAIT_TRIES" ]; do
    grep -qs ',start,' "$1" && return 0
    sleep 0.2
    i=$((i + 1))
  done
  return 1
}

# 엔진 명령 한 줄을 표준 출력(=도구의 표준 입력)에 넣고 기다린다
# 빈 명령은 빈 줄만 넣는다(도구가 자동 종료 시계를 처음부터 다시 잰다). 화면에는 "지금 …"을 보이지 않는다.
send_cmd() { # command wait
  if [ "$DRY" = 1 ]; then
    if [ -z "$1" ]; then
      say "  엔진에 넣음: (빈 줄: 자동 종료 시계 연장) (뒤 $2초)"
    else
      say "  엔진에 넣음: $1 (뒤 $2초)"
    fi
    return 0
  fi
  [ -n "$1" ] && say "지금 $1"
  printf '%s\n' "$1"
  sleep "$2"
}

# 명세를 한 줄씩 처리한다. 줄 모양: cmd|명령|기다림초  또는  ask|단계|항목|질문
walk_spec() { # events.csv spec
  local events=$1 spec=$2 kind a b c
  if [ "$DRY" = 1 ]; then
    say "  (시작 대기) ${events}에 start 줄이 생길 때까지 0.2초마다 본다(최대 15초, 넘으면 quit만 넣고 끝냄. 도구가 이미 끝났을 수도 있음)"
  elif ! wait_start "$events"; then
    say "도구가 15초 안에 시작하지 않았거나 이미 끝났다(종료 코드는 steps.csv). quit만 넣고 끝낸다"
    printf 'quit\n'
    return 0
  fi
  while IFS='|' read -r kind a b c; do
    case "$kind" in
      cmd) send_cmd "$a" "$b" ;;
      ask) ask "$a" "$b" "$c" ;;
    esac
  done <<EOF
$spec
EOF
}

# 도구를 띄우고 명세대로 명령을 넣는다. 종료 코드는 도구 쪽(PIPESTATUS[1])을 적는다.
drive_tool() { # step name dir events.csv spec cmd...
  local step=$1 name=$2 dir=$3 events=$4 spec=$5
  shift 5
  if [ "$DRY" = 1 ]; then
    say "  \$ (cd $(reldir "$dir") && $*)   ← 표준 입력에 명령을 넣음"
    walk_spec "$events" "$spec"
    return 0
  fi
  step_begin "$step" "$name" "${events%/events.csv}"
  walk_spec "$events" "$spec" | (cd "$dir" && "$@")
  LAST_RC=${PIPESTATUS[1]}
  step_end "$LAST_RC"
  say "  종료 코드 $LAST_RC"
}

spec_engine() {
  cat <<EOF
cmd|status|$WAIT_STATUS
cmd|nits 600|$WAIT_NITS
cmd|nits 800|$WAIT_NITS
cmd|nits 1000|$WAIT_NITS
cmd||0
ask|S2|eye|600 → 800 → 1000에서 차례로 밝아졌나? (도구는 마지막 명령 뒤 120초에 스스로 끈다)
cmd|status|$WAIT_STATUS
cmd|off|$WAIT_OFF_ENGINE
cmd|nits 1200|$WAIT_REJECT
cmd|quit|0
EOF
}

spec_overlay() {
  cat <<EOF
cmd|status|$WAIT_STATUS
cmd|nits 600|$WAIT_NITS
cmd|off|$WAIT_OFF_OVERLAY
cmd|nits 800|$WAIT_NITS
cmd|off|$WAIT_OFF_OVERLAY
cmd|nits 1000|$WAIT_NITS
cmd||0
ask|S6|eye|nits마다 왼쪽 절반이 밝아지거나 하얗게 바뀌었나? 지금 무엇이 보이나(메모) (도구는 마지막 명령 뒤 120초에 스스로 끈다)
cmd|off|$WAIT_OFF_OVERLAY
cmd|quit|0
EOF
}

# ── 0. 준비 ───────────────────────────────────────────────────────────
write_meta() {
  {
    echo "시작 시각: $(now)"
    echo "--- sw_vers"
    sw_vers
    echo "--- 기종: $(sysctl -n hw.model)"
    echo "--- pmset -g batt (첫 두 줄)"
    pmset -g batt | head -2
    echo "--- 저장소"
    echo "커밋: $(git -C "$ROOT" rev-parse --short HEAD)"
    echo "브랜치: $(git -C "$ROOT" rev-parse --abbrev-ref HEAD)"
    echo "git status 변경 파일 수: $(git -C "$ROOT" status --porcelain | wc -l | tr -d ' ')"
    if [ "$PATCH" = 1 ]; then echo "인자: 패치"; else echo "인자: 전체"; fi
  } > "$RUN/meta.txt"
}

build_probe() {
  step_begin 0 build-probe "build.log"
  if [ "$DRY" = 1 ]; then
    say "  \$ (cd Tools/probe && swift build)"
    return 0
  fi
  {
    echo "=== swift build (Tools/probe) ==="
    (cd "$ROOT/Tools/probe" && swift build)
  } >> "$RUN/build.log" 2>&1
  LAST_RC=$?
  step_end "$LAST_RC"
  if [ "$LAST_RC" != 0 ]; then
    say "probe 빌드 실패. build.log 마지막 20줄:"
    tail -20 "$RUN/build.log" > "$TTY"
    return 1
  fi
  return 0
}

build_or_stop() { # name label cmd...  (ROOT에서 실행)
  local name=$1 label=$2 dir=$3
  shift 3
  if [ "$DRY" = 1 ]; then
    say "  \$ (cd $(reldir "$dir") && $*)"
    return 0
  fi
  say "  빌드 중: $label (출력은 build.log)"
  step_begin 0 "$name" "build.log"
  {
    echo "=== $label ==="
    (cd "$dir" && "$@")
  } >> "$RUN/build.log" 2>&1
  LAST_RC=$?
  step_end "$LAST_RC"
  if [ "$LAST_RC" != 0 ]; then
    say "빌드 실패: $label. build.log 마지막 20줄:"
    tail -20 "$RUN/build.log" > "$TTY"
    finish
    exit 1
  fi
}

step0_prepare() {
  say ""
  say "── 0. 준비"
  if [ "$DRY" = 1 ]; then
    say "  기록 폴더(만들지 않음): $RUN"
    say "  meta.txt, os.txt, steps.csv, checks.csv 등이 이 안에 쓰인다"
  else
    if ! (exec 3< /dev/tty) 2> /dev/null; then
      echo "터미널(/dev/tty)을 열 수 없다. 터미널에서 직접 실행하세요." >&2
      exit 1
    fi
    if [ -e "$RUN" ]; then
      echo "이미 있는 기록 폴더는 덮어쓰지 않는다: $RUN" >&2
      exit 1
    fi
    mkdir -p "$OUT" && mkdir "$RUN" || { echo "기록 폴더를 만들 수 없다: $RUN" >&2; exit 1; }
    echo "step,name,start,end,exit_code,output" > "$RUN/steps.csv"
    echo "time,step,item,answer,note" > "$RUN/checks.csv"
    write_meta
    trap on_int INT
    say "기록 폴더: $RUN"
  fi

  # 1. 한 번에 확인
  say ""
  say "  시작 전 확인:"
  say "    - 전원 연결"
  say "    - 자동 밝기, True Tone, Night Shift 끔"
  say "    - 밝기 슬라이더 16/16"
  say "    - 터미널에 손쉬운 사용 권한 (S4)"
  say "    - 이 터미널 창을 화면 오른쪽 절반에 둠 (S6)"
  if [ "$DRY" = 1 ]; then
    say "  pmset -g batt가 AC Power가 아니면 그 사실도 같이 보인다"
    say "  [질문 0 prep] 위를 모두 했나? y가 아니면 끝낸다"
  else
    if ! pmset -g batt | head -1 | grep -q 'AC Power'; then
      say "  ※ 전원이 연결돼 있지 않습니다: $(pmset -g batt | head -1)"
    fi
    ask 0 prep "위를 모두 했나? (y가 아니면 여기서 끝낸다)"
    if [ "$LAST_ANSWER" != y ]; then
      say "준비가 안 돼 끝낸다."
      finish
      exit 0
    fi
  fi

  # 2. 빌드
  say ""
  say "  빌드:"
  build_or_stop build-app "xcodebuild (앱)" "$ROOT" xcodebuild -project "$APP_PROJECT" -scheme "$APP_SCHEME" build
  build_or_stop build-boost-engines "swift build (Packages/BoostEngines)" "$ROOT/Packages/BoostEngines" swift build
  if [ "$PATCH" = 0 ]; then
    build_or_stop build-probe "swift build (Tools/probe)" "$ROOT/Tools/probe" swift build
  else
    say "  (probe 빌드는 S4를 더 돌릴 때)"
  fi

  # 3. 앱 경로
  if [ "$DRY" = 1 ]; then
    say "  앱 경로: xcodebuild … -showBuildSettings의 BUILT_PRODUCTS_DIR(첫 줄) + /$APP_BUNDLE_NAME, 실행 파일 이름은 EXECUTABLE_NAME"
    say "  이후 도구는 swift run --skip-build …"
    return 0
  fi
  local settings built
  settings=$(cd "$ROOT" && xcodebuild -project "$APP_PROJECT" -scheme "$APP_SCHEME" -showBuildSettings 2> /dev/null)
  built=$(printf '%s\n' "$settings" | awk '/^ *BUILT_PRODUCTS_DIR = / { sub(/^ *BUILT_PRODUCTS_DIR = /, ""); print; exit }')
  EXE=$(printf '%s\n' "$settings" | awk '/^ *EXECUTABLE_NAME = / { sub(/^ *EXECUTABLE_NAME = /, ""); print; exit }')
  [ -n "$EXE" ] || EXE="$EXE_NAME_DEFAULT"
  APP="$built/$APP_BUNDLE_NAME"
  if [ -z "$built" ] || [ ! -d "$APP" ]; then
    say "앱을 찾을 수 없다: $APP"
    finish
    exit 1
  fi
  say "  앱: $APP"
}

# ── S1. 읽기 ──────────────────────────────────────────────────────────
step_s1() {
  say ""
  say "── S1. 읽기 (화면 안 바뀜)"
  confirm_start S1 읽기 || return 0

  if [ "$DRY" = 1 ]; then
    say "  \$ sw_vers > $RUN/os.txt"
  else
    sw_vers > "$RUN/os.txt"
  fi

  app_open
  if [ "$DRY" = 1 ]; then
    say "  [질문 S1 diagnostics] 설정 > 진단에서 '파일로 저장'을 누르고 Enter → ${OUT}에 이번 실행 뒤 생긴 diagnostics-*.txt를 찾는다(없으면 한 번 더 묻고, 그래도 없으면 checks.csv에 적고 넘어감)"
  else
    tty_read "[S1 diagnostics] 앱 설정 > 진단에서 '파일로 저장'을 누르고 Enter: "
    collect_diagnostics_files
    if [ ! -s "$RUN/diagnostics-files.txt" ]; then
      tty_read "  진단 파일이 아직 없다. 다시 '파일로 저장'을 누르고 Enter: "
      collect_diagnostics_files
    fi
    if [ -s "$RUN/diagnostics-files.txt" ]; then
      say "  진단 파일: $(cat "$RUN/diagnostics-files.txt")"
    else
      say "  진단 파일을 찾지 못했다. 기록하고 넘어간다"
      csv_line "$(now)" S1 diagnostics skip "진단 파일 없음(OUT에 새 diagnostics-*.txt 없음)" >> "$RUN/checks.csv"
    fi
  fi

  if [ "$DRY" = 1 ]; then
    say "  \$ (cd Packages/SystemBridge && swift test) > $RUN/systembridge-test.txt"
  else
    step_begin S1 systembridge-test "systembridge-test.txt"
    (cd "$ROOT/Packages/SystemBridge" && swift test) > "$RUN/systembridge-test.txt" 2>&1
    LAST_RC=$?
    step_end "$LAST_RC"
    say "  swift test 종료 코드 $LAST_RC (전체 출력: systembridge-test.txt)"
    tail -3 "$RUN/systembridge-test.txt" > "$TTY"
  fi
}

# ── S2. 엔진 쓰기 ─────────────────────────────────────────────────────
step_s2() {
  say ""
  say "── S2. 엔진 쓰기 (화면 밝아짐)"
  confirm_start S2 엔진-쓰기 || return 0
  if ! ensure_app_off S2; then
    step_skip S2 엔진-쓰기
    say "  앱이 켜져 있어 S2를 건너뜀"
    return 0
  fi
  drive_tool S2 direct-engine-lab "$ROOT/Packages/BoostEngines" "$RUN/engine/events.csv" "$(spec_engine)" \
    swift run --skip-build direct-engine-lab --native-max "$NATIVE_MAX" --out "$RUN/engine"
}

# ── S3. release-check ─────────────────────────────────────────────────
step_s3() {
  say ""
  say "── S3. release-check (화면 잠깐 밝아짐)"
  confirm_start S3 release-check || return 0
  say "  release-check가 메뉴바 앱을 끄고 다시 켭니다"
  run_tool S3 release-check "release-check" "$ROOT/Packages/BoostEngines" \
    swift run --skip-build direct-lab release-check --out "$RUN/release-check"
  if [ "$DRY" = 1 ]; then
    say "  release-check/summary.txt에 \"가 확인\"이 없으면(종료 코드가 0이 아니어도) 절차대로 한 번 더(판정 아님, 다시 돌림):"
  elif grep -qsF "가 확인" "$RUN/release-check/summary.txt"; then
    return 0
  else
    say "  summary.txt에 \"가 확인\"이 없다. 절차대로 한 번 더 돈다(--rounds 5)"
  fi
  run_tool S3 release-check-2 "release-check-2" "$ROOT/Packages/BoostEngines" \
    swift run --skip-build direct-lab release-check --rounds 5 --out "$RUN/release-check-2"
}

# ── S4. 램프 ──────────────────────────────────────────────────────────
step_s4() {
  say ""
  say "── S4. 램프 (약 10분)"
  confirm_start S4 램프 || return 0
  if ! ensure_app_off S4; then
    step_skip S4 램프
    say "  앱이 켜져 있어 S4를 건너뜀 (ramp-smooth, ramp-suite 모두)"
    return 0
  fi
  if [ "$DRY" = 1 ]; then
    say "  실행 전 $RAMP_ROOT 목록을 저장"
  else
    RAMP_BEFORE=$(ls -1 "$RAMP_ROOT" 2> /dev/null | sort)
  fi
  run_tool S4 ramp-smooth "$RAMP_ROOT" "$ROOT/Tools/probe" swift run --skip-build probe ramp-smooth
  say "  키보드·트랙패드를 건드리지 마세요. (ramp-suite가 앱을 끄고 켭니다)"
  run_tool S4 ramp-suite "$RAMP_ROOT" "$ROOT/Tools/probe" swift run --skip-build probe ramp-suite --app "$APP"
  if [ "$DRY" = 1 ]; then
    say "  실행 후 목록과 비교해 새 항목을 $RUN/ramp-folders.txt에"
  else
    comm -13 <(printf '%s\n' "$RAMP_BEFORE" | sed '/^$/d') <(ls -1 "$RAMP_ROOT" 2> /dev/null | sort) \
      | sed "s#^#$RAMP_ROOT/#" > "$RUN/ramp-folders.txt"
    say "  새 램프 기록: $(wc -l < "$RUN/ramp-folders.txt" | tr -d ' ')개 (ramp-folders.txt)"
  fi
}

# ── S5. 앱 화면 확인 ──────────────────────────────────────────────────
# 질문 글은 docs/os-update-check.md S5의 "하는 일 → 통과"를 따른다.
s5_item() { # 번호
  case "$1" in
    1) ask S5 1 "밝기 올림 키(F2)로 최대까지 올리고 몇 번 더 누른다 → 평소 최대보다 더 밝아지고 앱 OSD가 뜨나?" ;;
    2) ask S5 2 "부스트 상태에서 밝기 내림 키(F1)로 100% 아래까지 내린다 → 번쩍이거나 튀지 않고 부드럽게 내려오나?" ;;
    3) ask S5 3 "다시 부스트한 뒤 긴급 해제 단축키(기본 ⌃⌥⌘B, 설정에서 바꿨으면 그 키) → 바로 평소 최대 밝기로 돌아오나?" ;;
    4) ask S5 4 "다시 부스트한 뒤 메뉴에서 \"종료\" → 평소 밝기로 돌아오나?" ;;
    5) ask S5 5 "다시 부스트한 뒤 HDR 영상(예: YouTube HDR)을 재생 → 잠깐 어두워지고(물러남) 메뉴에 HDR 표시, 영상을 끄면 다시 밝아지나?" ;;
    6) ask S5 6 "OSD 모습 → 유리 투명, 둥근 모서리 바깥에 네모 없음, 뒤 흐림이 맞나?" ;;
    7) ask S5 7 "전체 화면 앱과 Space 전환 중 키 → OSD가 맞는 화면에 뜨고 밝기가 유지되나?" ;;
    8) ask S5 8 "잠자기 → 깨기 → 밝기가 (설정한 대로) 유지되나?" ;;
    9) ask S5 9 "앱 시작 밝기, 로그인 시 실행 → 설정한 대로 되나?" ;;
  esac
}

# 4번은 앱을 끄므로 맨 뒤. 4번 뒤 앱이 꺼졌는지 steps.csv에 적는다.
s5_item4_and_check() {
  s5_item 4
  if [ "$DRY" = 1 ]; then
    say "  4번 뒤 pgrep -x <실행 파일>로 앱이 꺼졌는지 보고 steps.csv에 적는다"
    return 0
  fi
  local t rc outtext
  t=$(now)
  if app_running; then rc=1; outtext="app-still-running"; else rc=0; outtext="app-off"; fi
  csv_line S5 app-quit-check "$t" "$t" "$rc" "$outtext" >> "$RUN/steps.csv"
  say "  4번 뒤 앱 상태: $outtext"
}

step_s5() { # all | required | optional
  local part=$1 i
  say ""
  say "── S5. 앱 화면 확인 ($part)"
  confirm_start S5 앱-화면-확인 || return 0
  app_open
  if [ "$part" != optional ]; then
    ask S5 pre "메뉴의 엔진 상태가 '엔진: 준비됨'(부스트 중이면 '엔진: 부스트 중')이고 빨간 진단 줄이 없나?"
    for i in 1 2 3 5; do s5_item "$i"; done
  fi
  if [ "$part" != required ]; then
    for i in 6 7 8 9; do s5_item "$i"; done
  fi
  if [ "$part" != optional ]; then
    s5_item4_and_check
  fi
}

# ── S6. B 엔진 ────────────────────────────────────────────────────────
step_s6() {
  say ""
  say "── S6. B 엔진 (D 실패 때 필수)"
  say "  터미널이 화면 오른쪽 절반에 있나? 왼쪽 절반이 하얗게 덮일 수 있다(알려진 문제)."
  say "  안 보이면 ⌃⌥⌘B (긴급 해제)"
  confirm_start S6 B-엔진 || return 0
  if ! ensure_app_off S6; then
    step_skip S6 B-엔진
    say "  앱이 켜져 있어 S6을 건너뜀"
    return 0
  fi
  drive_tool S6 overlay-lab "$ROOT/Packages/BoostEngines" "$RUN/overlay/events.csv" "$(spec_overlay)" \
    swift run --skip-build overlay-lab --area left --out "$RUN/overlay"
  ask S6 restore "화면이 원래대로 돌아왔나?"
}

# ── 전체 흐름 ─────────────────────────────────────────────────────────
say "NFR-5 macOS 업데이트 점검 — $(sw_vers -productVersion) ($BUILD), 범위: $([ "$PATCH" = 1 ] && echo 패치 || echo 전체)$([ "$DRY" = 1 ] && echo ', dry-run')"

step0_prepare
step_s1
step_s2
step_s3

if [ "$PATCH" = 0 ]; then
  step_s4
  step_s5 all
  step_s6
else
  step_s5 required
  if [ "$DRY" = 1 ]; then
    say ""
    say "  [질문 PATCH more] 필수에 실패·경고·이상한 점이 있었나? 있으면 S4, S5 선택, S6도 돌린다 [y/N]"
    say "  (y를 고르면 이어서) probe 빌드 → S4 → S5 선택 6–9 → S6"
  else
    say ""
    tty_read "[PATCH more] 필수에 실패·경고·이상한 점이 있었나? 있으면 S4, S5 선택, S6도 돌린다 [y/N]: "
    case "$REPLY_TEXT" in
      y|Y)
        csv_line "$(now)" PATCH more y "" >> "$RUN/checks.csv"
        if build_probe; then
          step_s4
        fi
        step_s5 optional
        step_s6
        ;;
      *)
        csv_line "$(now)" PATCH more n "" >> "$RUN/checks.csv"
        ;;
    esac
  fi
fi

if [ "$DRY" = 1 ]; then
  say ""
  say "끝나면 RUN 경로와 \"이 폴더를 Claude에게 알려 주세요\"를 보인다. (dry-run: 아무것도 만들거나 쓰지 않았다)"
else
  finish
fi
