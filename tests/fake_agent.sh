#!/bin/sh
[ -n "$FAKE_AGENT_COUNT" ] && echo run >>"$FAKE_AGENT_COUNT"
[ -n "$FAKE_AGENT_PID" ] && echo $$ >"$FAKE_AGENT_PID"
[ -n "$FAKE_AGENT_PWD" ] && pwd >"$FAKE_AGENT_PWD"
if [ -n "$FAKE_AGENT_STDIN" ]; then
	cat >"$FAKE_AGENT_STDIN"
else
	cat >/dev/null
fi
[ -n "$FAKE_AGENT_SLEEP" ] && sleep "$FAKE_AGENT_SLEEP"
if [ "$FAKE_AGENT_STYLE" = kiro ]; then
	printf '\033[38;5;141m> \033[0mI will read the file.\033[0m\n'
	printf 'Using tool: read_file {"path": "a.lua"}\033[0m\n'
	[ -n "$FAKE_AGENT_OUT" ] && while IFS= read -r line; do printf '%s\033[0m\n' "$line"; done <"$FAKE_AGENT_OUT"
elif [ -n "$FAKE_AGENT_OUT" ]; then
	cat "$FAKE_AGENT_OUT"
fi
[ -n "$FAKE_AGENT_TAIL" ] && printf '%s\n' "$FAKE_AGENT_TAIL"
exit "${FAKE_AGENT_EXIT:-0}"
