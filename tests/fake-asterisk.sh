#!/bin/sh
# Stand-in for "asterisk -rx <command>" in tests.
#   FAKE_AST_LOG   append every command to this file
#   FAKE_AST_DOWN  if non-empty, behave as if Asterisk is not running
#   FAKE_AST_FAIL  commands containing this text report a failure
[ "$1" = "-rx" ] || { echo "fake-asterisk: unsupported arguments: $*"; exit 2; }
cmd=$2
[ -n "${FAKE_AST_LOG:-}" ] && echo "$cmd" >> "$FAKE_AST_LOG"
if [ -n "${FAKE_AST_DOWN:-}" ]; then
	echo "Unable to connect to remote asterisk (does /var/run/asterisk/asterisk.ctl exist?)"
	exit 1
fi
case "$cmd" in
	"core show version")
		# Real Asterisk can print warnings before the answer.
		echo "No ethernet interface found for seeding global EID. You will have to set it manually."
		echo "Asterisk 23.2.2 built by test"; exit 0 ;;
	"pjsip set logger on") echo "PJSIP Logging enabled"; exit 0 ;;
	"pjsip set logger off") echo "PJSIP Logging disabled"; exit 0 ;;
	"channel originate "*) exit 0 ;;
esac
if [ -n "${FAKE_AST_FAIL:-}" ]; then
	case "$cmd" in
		*"$FAKE_AST_FAIL"*) echo "Unable to reload: simulated failure"; exit 0 ;;
	esac
fi
echo "Module reloaded successfully."
