#!/usr/bin/env bash
# Play a small demonstration on a board: two seats, three records, one
# finished, two left waiting. Running it again adds three more records.
#
#   scripts/demo.sh testnet|dev|mainnet
#
# RB_KEY and RB_KEY2 are two gnokey keys with RB_PASSWORD and RB_PASSWORD2
# as their passwords. The seat codes are neutral on purpose: a board is
# public, and it shows codes, not names.

set -uo pipefail

cd "$(dirname "$0")/.."

usage() {
	sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'
	exit 2
}

[ "$#" -eq 1 ] || usage
case "$1" in
testnet) export RB_CHAINID=onyx-1 RB_REMOTE=https://rpc.onyx.testnets.gno.land:443 ;;
dev) export RB_CHAINID=dev RB_REMOTE=http://127.0.0.1:26657 ;;
mainnet) export RB_CHAINID=gnoland-1 RB_REMOTE=https://rpc.gno.land:443 ;;
*) usage ;;
esac
[ -n "${RB_KEY:-}" ] && [ -n "${RB_KEY2:-}" ] || {
	echo "demo: set RB_KEY and RB_KEY2 to two gnokey keys" >&2
	exit 2
}

rb() { cli/roundboard.sh "$@"; }

step() {
	echo "== $*"
}

# A failed step is reported and the demonstration goes on: a seat that is
# already registered, or a record that was taken meanwhile, is not a reason
# to stop.
try() {
	"$@" || echo "   (refused: the board already holds it, or the call failed; going on)"
}

sha() { printf '%s' "$1" | shasum -a 256 | cut -d' ' -f1; }

lease=${RB_DEMO_LEASE:-200}

# as1 and as2 run the command line as the first and the second seat. A
# password that is not set stays unset, and the command line asks for it.
as1() { RB_PASSWORD="${RB_PASSWORD:-}" cli/roundboard.sh "$@"; }
as2() { RB_PASSWORD="${RB_PASSWORD2:-}" RB_KEY="$RB_KEY2" cli/roundboard.sh "$@"; }

step "register the two seats"
try as1 register builder-a
try as2 register reviewer-b

step "post three records from the first seat"
ids=()
for n in 1 2 3; do
	out=$(as1 post "demo-$RANDOM-$n" "$(sha "demo work $n")" "$lease" 2>&1)
	id=$(printf '%s\n' "$out" | sed -n 's/.*(\([0-9]*\) int64).*/\1/p' | head -n 1)
	if [ -n "$id" ]; then
		ids+=("$id")
		echo "   posted record $id"
	else
		printf '%s\n' "$out" | grep -E 'Data:|refused|Error' | head -n 2
	fi
done
[ "${#ids[@]}" -eq 3 ] || {
	echo "demo: could not post three records; nothing else was done" >&2
	exit 1
}

step "the second seat takes the first one and finishes it"
try as2 accept "${ids[0]}"
try as2 done "${ids[0]}" "$(sha 'demo outcome')"

step "the second seat takes the second one and gives it back"
try as2 accept "${ids[1]}"
try as2 release "${ids[1]}"

step "the board now"
rb render
