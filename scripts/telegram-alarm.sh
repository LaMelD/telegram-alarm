#!/usr/bin/env bash
# telegram-alarm: Claude Code 작업 완료·권한 대기 알림을 텔레그램으로 보낸다.
#
#   telegram-alarm.sh send "요약"     Claude가 호출. [server][project] 프리픽스를 붙여 전송
#   telegram-alarm.sh session-start  SessionStart 훅. 전송 지시문을 컨텍스트에 주입
#   telegram-alarm.sh prompt         UserPromptSubmit 훅. 이번 턴 전송 마커 삭제
#   telegram-alarm.sh stop           Stop 훅. 미전송이면 종료를 막고 전송을 요구
#   telegram-alarm.sh notify         Notification 훅. 권한 대기 메시지를 바로 전송
#   telegram-alarm.sh prefix         이 서버·디렉토리에서 붙을 프리픽스 출력
#   telegram-alarm.sh off | on       이 세션의 알림 끄기 / 켜기
#   telegram-alarm.sh default [on|off]  새 세션의 기본값 보기 / 바꾸기 (설정 없으면 on)
#   telegram-alarm.sh status         토큰·chat_id 설정 상태와 설정 방법 출력 (토큰은 끝 4자리만)
#   telegram-alarm.sh setup          터미널에서 실행. 토큰 숨김 입력, chat_id 자동 조회, 저장, 테스트 전송
#
# 필요: bash, curl. 환경변수 TELEGRAM_BOT_TOKEN, TELEGRAM_CHAT_ID
#   또는 setup이 만드는 ~/.claude/telegram-alarm.env (환경변수가 우선)
# 프리픽스 덮어쓰기: ~/.claude/server-id (server), ./.claude-project-id (project)
set -u
SELF="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
# 다중 사용자 호스트에서 /tmp/telegram-alarm 이 타 계정 소유면 쓰기 불가 → 사용자별 디렉토리
MARK="${TMPDIR:-/tmp}/telegram-alarm-$(id -u)/${CLAUDE_CODE_SESSION_ID:-default}"
DEFAULT_FILE="$HOME/.claude/telegram-alarm-default"  # 내용이 off면 기본 꺼짐
CONF="$HOME/.claude/telegram-alarm.env"  # setup이 저장. 환경변수에 없는 값만 여기서 채운다
CMD="${1:-}"
case "$CMD" in
  send|session-start|prompt|stop|notify|prefix|on|off|default|status|setup) ;;
  *) sed -n '2,17p' "$0" >&2; exit 1 ;;
esac

SRC=none
[ -n "${TELEGRAM_BOT_TOKEN:-}" ] && [ -n "${TELEGRAM_CHAT_ID:-}" ] && SRC=환경변수
if [ -f "$CONF" ]; then
  while IFS='=' read -r k v; do
    case "$k" in TELEGRAM_BOT_TOKEN|TELEGRAM_CHAT_ID) [ -z "${!k:-}" ] && export "$k=$v" ;; esac
  done < "$CONF"
  [ "$SRC" = none ] && [ -n "${TELEGRAM_BOT_TOKEN:-}" ] && [ -n "${TELEGRAM_CHAT_ID:-}" ] && SRC="$CONF"
fi

default_value() { [ "$(tr -d '[:space:]' 2>/dev/null < "$DEFAULT_FILE")" = off ] && echo off || echo on; }

# 세션 플래그(.on/.off)가 있으면 그것, 없으면 기본값
enabled() {
  [ -f "$MARK.on" ] && return 0
  [ -f "$MARK.off" ] && return 1
  [ "$(default_value)" = on ]
}

instructions() {
  cat <<CTX
# telegram-alarm (필수)
- 사용자의 요청에 대한 작업이 완료되면, 최종 응답을 하기 전에 반드시 아래 명령으로 결과를 텔레그램에 전송한다. 선택이 아니라 필수다.
- 전송 없이 작업 완료를 보고하지 마라. 전송하지 않으면 Stop 훅이 종료를 막는다.
- 명령: bash $SELF send "<내용>"
- 내용은 사용자가 터미널을 보지 않아도 결과를 알 수 있게 쓴다. "답변함", "완료함" 같은 메타 서술 금지. 답변·결과의 핵심 내용 자체를 담는다.
- 질문에 답한 경우: 답의 핵심을 3~5줄로 요약한다.
- 작업한 경우: 무엇을 바꿨고 결과가 무엇인지, 실패·미완료·사용자 확인이 필요한 사항을 쓴다.
- 한국어로 쓴다. [server][project] 프리픽스는 스크립트가 붙이므로 쓰지 않는다.
CTX
}

session_status() {
  if enabled; then
    echo "telegram-alarm: 이 세션은 알림이 켜져 있다. 아래 규칙을 따른다."
    instructions
  else
    echo "telegram-alarm: 이 세션은 알림이 꺼져 있다. 이 세션에서는 텔레그램 전송(telegram-alarm.sh send)을 하지 마라. 켜려면 /telegram-alarm:on"
  fi
}

case "$CMD" in
  off|on)
    mkdir -p "$(dirname "$MARK")" && rm -f "$MARK.on" "$MARK.off" && : > "$MARK.$CMD"
    session_status
    exit 0 ;;
  default)
    case "${2:-}" in
      on|off) mkdir -p "$HOME/.claude" && echo "$2" > "$DEFAULT_FILE" ;;
      "") ;;
      *) echo "telegram-alarm: default 뒤에는 on 또는 off" >&2; exit 1 ;;
    esac
    echo "telegram-alarm: 새 세션 기본값은 $(default_value) (따로 켜고 끈 세션은 그대로)"
    session_status
    exit 0 ;;
  session-start|stop|notify)
    enabled || exit 0 ;;  # 꺼진 세션: 지시문 주입·종료 차단·권한 알림 모두 생략
  send)
    enabled || { echo "telegram-alarm: 이 세션은 알림이 꺼져 있어 전송하지 않았다"; exit 0; } ;;
esac

prefix() {
  local server project top
  if [ -f ~/.claude/server-id ]; then server=$(tr -d '[:space:]' < ~/.claude/server-id)
  else server=$(hostname -s); fi
  if [ -f .claude-project-id ]; then project=$(tr -d '[:space:]' < .claude-project-id)
  elif top=$(git rev-parse --show-toplevel 2>/dev/null); then project=$(basename "$top")
  elif [ "$PWD" = "$HOME" ]; then project=global
  else project=$(basename "$PWD"); fi
  echo "[$server][$project]"
}

# getUpdates 응답에서 마지막 chat 객체 한 줄
last_chat() { grep -Eo '"chat":\{[^}]*\}' | tail -1; }
# chat 객체에서 필드 하나 (문자열·숫자 모두)
field() { sed -n "s/.*\"$1\":\"*\([^\",}]*\).*/\1/p"; }

# 텔레그램 API 호출. 토큰이 ps에 보이지 않게 URL은 argv 대신 stdin 설정(-K -)으로 넘긴다
tg() {
  local method=$1; shift
  printf 'url = "https://api.telegram.org/bot%s/%s"\n' "$TELEGRAM_BOT_TOKEN" "$method" \
    | curl -sS --max-time 15 -K - "$@"
}

send() {
  local body res
  body="$(prefix) $1"
  body="${body:0:4096}"  # 텔레그램 메시지 길이 상한
  res=$(tg sendMessage --data-urlencode "chat_id=$TELEGRAM_CHAT_ID" --data-urlencode "text=$body") \
    || { echo "telegram-alarm: 전송 실패 (curl)" >&2; return 1; }
  case "$res" in
    *'"ok":true'*) return 0 ;;
    *) echo "telegram-alarm: 전송 실패: $res" >&2; return 1 ;;
  esac
}

if [ -z "${TELEGRAM_BOT_TOKEN:-}" ] || [ -z "${TELEGRAM_CHAT_ID:-}" ]; then
  case "$CMD" in
    send) echo "telegram-alarm: 토큰·chat_id 가 설정되지 않았다. 터미널에서 bash $SELF setup" >&2; exit 1 ;;
    prefix|status|setup) ;;
    *) exit 0 ;;  # 훅은 조용히 통과
  esac
fi

case "$CMD" in
  send)
    shift; text="$*"
    [ -z "$text" ] && text=$(cat)
    [ -z "$text" ] && { echo "telegram-alarm: 보낼 내용이 없다" >&2; exit 1; }
    send "$text" || exit 1
    mkdir -p "$(dirname "$MARK")" && : > "$MARK"
    echo "telegram-alarm: 전송 완료"
    ;;
  session-start)
    instructions
    ;;
  prefix)
    prefix
    ;;
  status)
    if [ "$SRC" = none ]; then
      echo "telegram-alarm: 토큰·chat_id 미설정 (알림이 가지 않는다)"
    else
      echo "telegram-alarm: 설정됨 (출처: $SRC) 토큰 ...${TELEGRAM_BOT_TOKEN: -4}, chat_id $TELEGRAM_CHAT_ID"
    fi
    echo "설정·변경: Claude 밖의 터미널에서 bash $SELF setup 실행 (토큰은 화면에 안 보이게 입력, chat_id는 자동 조회)"
    echo "토큰을 채팅이나 슬래시 명령 인자로 입력하지 마라. 대화 기록에 평문으로 남는다."
    [ "$SRC" = 환경변수 ] && echo "참고: 환경변수가 설정되어 있어 setup으로 저장한 값보다 환경변수가 우선한다."
    ;;
  setup)
    [ -t 0 ] || { echo "telegram-alarm: setup은 터미널에서 직접 실행해야 한다" >&2; exit 1; }
    printf '봇 토큰 (@BotFather 에서 /newbot 으로 발급, 입력은 화면에 안 보임): '
    read -rs token; echo
    [ -n "$token" ] || { echo "토큰이 비었다" >&2; exit 1; }
    TELEGRAM_BOT_TOKEN=$token
    me=$(tg getMe)
    case "$me" in *'"ok":true'*) ;; *) echo "토큰 확인 실패: $me" >&2; exit 1 ;; esac
    bot=$(field username <<<"$me")
    printf '텔레그램에서 @%s 에게 아무 메시지나 보낸 뒤 Enter: ' "$bot"; read -r _
    # 마지막으로 메시지를 보낸 채팅이 남의 것일 수 있으니 이름을 보여주고 확인받는다
    obj=$(tg getUpdates | last_chat); chat=
    if [ -n "$obj" ]; then
      name="$(field first_name <<<"$obj") $(field last_name <<<"$obj")$(field title <<<"$obj")"
      user=$(field username <<<"$obj")
      printf '찾은 채팅: %s%s (chat_id %s). 맞으면 y: ' "$name" "${user:+ @$user}" "$(field id <<<"$obj")"
      read -r yn; [ "$yn" = y ] || [ "$yn" = Y ] && chat=$(field id <<<"$obj")
    fi
    if [ -z "$chat" ]; then printf 'chat_id 직접 입력: '; read -r chat; fi
    [ -n "$chat" ] || { echo "chat_id가 비었다" >&2; exit 1; }
    (umask 077; mkdir -p "$HOME/.claude" && printf 'TELEGRAM_BOT_TOKEN=%s\nTELEGRAM_CHAT_ID=%s\n' "$token" "$chat" > "$CONF") && chmod 600 "$CONF"
    echo "저장: $CONF (chat_id $chat)"
    TELEGRAM_CHAT_ID=$chat
    send "telegram-alarm 설정 완료" && echo "테스트 메시지 전송 완료. 새 Claude Code 세션부터 알림이 간다."
    [ "$SRC" = 환경변수 ] && echo "주의: 환경변수 TELEGRAM_BOT_TOKEN/CHAT_ID 가 있어 그쪽이 우선한다. 저장한 값을 쓰려면 환경변수를 지워라."
    exit 0
    ;;
  prompt)
    rm -f "$MARK"
    ;;
  stop)
    [ -f "$MARK" ] && exit 0
    grep -Eq '"stop_hook_active": *true' && exit 0  # 이미 훅 때문에 이어가는 중이면 무한루프 방지
    echo "텔레그램 요약을 아직 보내지 않았다. 지금 bash $SELF send \"<요약>\" 을 실행한 뒤 종료하라." >&2
    exit 2
    ;;
  notify)
    msg=$(sed -n 's/.*"message":"\([^"]*\)".*/\1/p')
    send "🔔 ${msg:-권한 승인 대기 중}"
    ;;
esac
