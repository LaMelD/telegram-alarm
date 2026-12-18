#!/usr/bin/env bash
# 훅 분기 검사. bash tests/test_hooks.sh 로 실행. 네트워크 안 씀.
set -u
S="$(cd "$(dirname "$0")/.." && pwd)/scripts/telegram-alarm.sh"
export TMPDIR=$(mktemp -d) HOME=$(mktemp -d) TELEGRAM_BOT_TOKEN=x TELEGRAM_CHAT_ID=1 CLAUDE_CODE_SESSION_ID=test-session
MARK="$TMPDIR/telegram-alarm-$(id -u)/test-session"
fail=0
check() { if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: expected [$3] got [$2]"; fail=1; fi; }

echo '{"session_id":"test-session","stop_hook_active":false}' | bash "$S" stop 2>"$TMPDIR/err.txt"; rc=$?
check "stop blocks when not sent (exit 2)" "$rc" 2
check "block reason mentions send" "$(grep -c "send" "$TMPDIR/err.txt")" 1

echo '{"session_id":"test-session","stop_hook_active":true}' | bash "$S" stop; check "stop passes when already continuing" "$?" 0

mkdir -p "$(dirname "$MARK")"; : > "$MARK"
echo '{"stop_hook_active":false}' | bash "$S" stop; check "stop passes after send (marker)" "$?" 0
echo '{}' | bash "$S" prompt; check "prompt removes marker" "$([ -f "$MARK" ] && echo present || echo gone)" gone
echo '{"stop_hook_active":false}' | bash "$S" stop 2>/dev/null; check "stop blocks again next turn" "$?" 2

echo '{"stop_hook_active":false}' | env -u TELEGRAM_BOT_TOKEN bash "$S" stop; check "silent pass without config" "$?" 0
env -u TELEGRAM_BOT_TOKEN bash "$S" send x 2>/dev/null; check "send errors without config" "$?" 1

out=$(echo '{}' | bash "$S" session-start)
check "session-start instruction has send command" "$(grep -c "telegram-alarm.sh send" <<<"$out")" 1
check "session-start instruction forbids meta summary" "$(grep -c "메타 서술 금지" <<<"$out")" 1

bash "$S" off >/dev/null; check "off creates flag" "$([ -f "$MARK.off" ] && echo yes)" yes
echo '{"stop_hook_active":false}' | bash "$S" stop; check "stop passes when off" "$?" 0
check "session-start silent when off" "$(echo '{}' | bash "$S" session-start)" ""
check "notify silent when off" "$(echo '{"message":"x"}' | bash "$S" notify; echo $?)" 0
check "send skipped when off" "$(bash "$S" send x | grep -c "꺼져")" 1
CLAUDE_CODE_SESSION_ID=other bash "$S" stop </dev/null 2>/dev/null; check "off is per-session" "$?" 2
out=$(bash "$S" on); check "on removes flag" "$([ -f "$MARK.off" ] && echo present || echo gone)" gone
check "on re-injects instruction" "$(grep -c "telegram-alarm.sh send" <<<"$out")" 1
echo '{"stop_hook_active":false}' | bash "$S" stop 2>/dev/null; check "stop blocks again after on" "$?" 2

check "default is on without config" "$(bash "$S" default | head -1 | grep -c "기본값은 on")" 1
rm -f "$MARK.on"; bash "$S" default off >/dev/null
check "default off writes file" "$(cat "$HOME/.claude/telegram-alarm-default")" off
CLAUDE_CODE_SESSION_ID=fresh bash "$S" stop </dev/null; check "default off: new session stop passes" "$?" 0
check "default off: session-start silent" "$(CLAUDE_CODE_SESSION_ID=fresh bash "$S" session-start </dev/null)" ""
CLAUDE_CODE_SESSION_ID=fresh bash "$S" on >/dev/null
CLAUDE_CODE_SESSION_ID=fresh bash "$S" stop </dev/null 2>/dev/null; check "default off: on overrides per session" "$?" 2
bash "$S" default bogus 2>/dev/null; check "default rejects bad value" "$?" 1
bash "$S" default on >/dev/null
CLAUDE_CODE_SESSION_ID=fresh2 bash "$S" stop </dev/null 2>/dev/null; check "default back on: new session blocks" "$?" 2

check "status unset" "$(env -u TELEGRAM_BOT_TOKEN -u TELEGRAM_CHAT_ID bash "$S" status | grep -c "미설정")" 1
check "status guides setup" "$(bash "$S" status | grep -c "telegram-alarm.sh setup")" 1
printf 'TELEGRAM_BOT_TOKEN=abc:secret1234\nTELEGRAM_CHAT_ID=42\n' > "$HOME/.claude/telegram-alarm.env"
st=$(env -u TELEGRAM_BOT_TOKEN -u TELEGRAM_CHAT_ID bash "$S" status)
check "status from file masks token" "$(grep -c "telegram-alarm.env) 토큰 ...1234, chat_id 42" <<<"$st")" 1
check "status never prints full token" "$(grep -c "secret" <<<"$st")" 0
echo '{"stop_hook_active":false}' | env -u TELEGRAM_BOT_TOKEN -u TELEGRAM_CHAT_ID bash "$S" stop 2>/dev/null
check "hooks use config file" "$?" 2
check "env wins over file" "$(bash "$S" status | grep -c "환경변수) .*chat_id 1$")" 1
rm "$HOME/.claude/telegram-alarm.env"
bash "$S" setup </dev/null 2>/dev/null; check "setup refuses without tty" "$?" 1
eval "$(sed -n '/^last_chat()/p;/^field()/p' "$S")"
obj=$(echo '{"result":[{"message":{"chat":{"id":11,"first_name":"Kim"}}},{"message":{"chat":{"id":-100777,"title":"Team","type":"group"},"text":"hi"}}]}' | last_chat)
check "last_chat picks last chat id" "$(field id <<<"$obj")" -100777
check "last_chat title" "$(field title <<<"$obj")" Team
check "field missing is empty" "$(field username <<<"$obj")" ""
check "field reads first_name" "$(echo '{"id":5,"first_name":"Lee","username":"lee_k"}' | field first_name)" Lee
check "token not in curl argv" "$(grep -c 'api.telegram.org/bot\$' "$S")" 0

cd "$TMPDIR"; echo " my-proj " > .claude-project-id
mkdir -p "$HOME/.claude"; echo "yss" > "$HOME/.claude/server-id"
check "prefix uses override files" "$(bash "$S" prefix)" "[yss][my-proj]"
rm .claude-project-id "$HOME/.claude/server-id"; cd "$HOME"
check "prefix is global in HOME" "$(env -u TELEGRAM_BOT_TOKEN bash "$S" prefix)" "[$(hostname -s)][global]"

exit $fail
