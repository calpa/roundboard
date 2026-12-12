#!/usr/bin/env bash
# roundboard: the command line for a Roundboard realm.
#
# It wraps gnokey so a machine can post, take and finish records from a
# scheduler. Every command that changes something is one signed transaction.
#
#   roundboard register <code>
#   roundboard post <ref> <digest> [leaseBlocks]
#   roundboard accept <id>
#   roundboard release <id>
#   roundboard done <id> <resultDigest>
#   roundboard cancel <id>
#   roundboard sweep
#
# Read-only:
#   roundboard render [page]      the board, or h/<id>, seats, help
#   roundboard show <id>          one record
#
# Settings come from the environment:
#   RB_KEY       name of the key in the gnokey keybase (required to sign)
#   RB_PASSWORD  password of that key; if unset it is read from the terminal
#   RB_CHAINID   default onyx-1 (the Gno.land testnet)
#   RB_REMOTE    default https://rpc.onyx.testnets.gno.land:443
#   RB_PKGPATH   default gno.land/r/g1fk9xu66qv7pu0v4sfcj96raa82g5nw5jcs2sxl/roundboard
#   RB_GAS_WANTED, RB_GAS_FEE   default 10000000 and 10000ugnot
#
# A transaction that times out is not retried: it may have gone through, and
# posting twice would add the record twice. Look at the board first.

set -euo pipefail

: "${RB_CHAINID:=onyx-1}"
: "${RB_REMOTE:=https://rpc.onyx.testnets.gno.land:443}"
: "${RB_PKGPATH:=gno.land/r/g1fk9xu66qv7pu0v4sfcj96raa82g5nw5jcs2sxl/roundboard}"
: "${RB_GAS_WANTED:=10000000}"
: "${RB_GAS_FEE:=10000ugnot}"

usage() {
	sed -n '2,33p' "$0" | sed 's/^# \{0,1\}//'
	exit 2
}

die() {
	echo "roundboard: $*" >&2
	exit 2
}

# signed <gnokey arguments...>: run gnokey with the key's password on stdin.
signed() {
	if [ -n "${RB_PASSWORD:-}" ]; then
		printf '%s\n' "$RB_PASSWORD" | gnokey "$@" -insecure-password-stdin
	else
		gnokey "$@"
	fi
}

# call <function> [arguments...]: sign and broadcast one call. gnokey takes
# the call's arguments as a repeated -args flag, one per argument.
call() {
	local func=$1
	shift
	local args=()
	local a
	for a in "$@"; do
		args+=(-args "$a")
	done
	signed maketx call -pkgpath "$RB_PKGPATH" -func "$func" ${args[@]+"${args[@]}"} \
		-gas-fee "$RB_GAS_FEE" -gas-wanted "$RB_GAS_WANTED" \
		-chainid "$RB_CHAINID" -remote "$RB_REMOTE" "$RB_KEY"
}

# gnokey_read <arguments...>: gnokey query, giving up after RB_QUERY_TIMEOUT
# seconds (30 unless set). A chain can accept the connection and never
# answer. GNU timeout is used when it is installed.
gnokey_read() {
	if command -v timeout > /dev/null 2>&1; then
		timeout "${RB_QUERY_TIMEOUT:-30}" gnokey query "$@"
	else
		gnokey query "$@"
	fi
}

# evaluate <expression>: read the value of one expression in the realm,
# without a key. The chain prints a string as a Gno literal. When the chain
# answers with an error instead, or does not answer in time, whatever came
# back goes to stderr and the command fails.
evaluate() {
	local out
	out=$(gnokey_read vm/qeval -data "$RB_PKGPATH.$1" -remote "$RB_REMOTE" 2>&1) || {
		printf '%s\n' "$out" >&2
		return 1
	}
	case "$out" in
	*'--= Error'*|*'Data: '*)
		printf '%s\n' "$out" >&2
		return 1
		;;
	esac
	printf '%s\n' "$out" | sed -n 's/^data: //p'
}

# unquote <printed string>: turn the literal back into text.
unquote() {
	local s=$1
	s=${s#(\"}
	s=${s%\" string)}
	printf '%s' "$s" | sed -e 's/\\n/\n/g' -e 's/\\t/\t/g' -e 's/\\"/"/g' -e 's/\\\\/\\/g'
}

# read_page <page>: print one page of the realm as markdown. The page name
# becomes part of an expression the chain evaluates, so it is limited to
# the characters a page name is made of.
read_page() {
	case "$1" in
	*[!a-z0-9/_-]*) die "a page is made of lowercase letters, digits, slash, hyphen or underscore" ;;
	esac
	local raw
	raw=$(evaluate "Render(\"$1\")") || die "the realm did not answer; is it deployed, and enabled on this chain?"
	# The same prefix unquote() takes off: the chain printed a string.
	if [ "${raw#(\"}" = "$raw" ]; then
		printf '%s\n' "$raw" >&2
		die "the realm did not return a page"
	fi
	unquote "$raw"
}

need_key() {
	[ -n "${RB_KEY:-}" ] || die "set RB_KEY to the name of your gnokey key"
}

digest_ok() {
	[ "${#1}" -eq 64 ] && [[ "$1" != *[!0-9a-f]* ]]
}

cmd=${1:-}
[ -n "$cmd" ] || usage
shift

case "$cmd" in
register)
	[ "$#" -eq 1 ] || usage
	need_key
	call Register "$1"
	;;
post)
	[ "$#" -eq 2 ] || [ "$#" -eq 3 ] || usage
	need_key
	digest_ok "$2" || die "the digest must be 64 lowercase hex characters"
	call Post "$1" "$2" "${3:-0}"
	;;
accept | release | cancel)
	[ "$#" -eq 1 ] || usage
	need_key
	case "$cmd" in
	accept) call Accept "$1" ;;
	release) call Release "$1" ;;
	cancel) call Cancel "$1" ;;
	esac
	;;
done)
	[ "$#" -eq 2 ] || usage
	need_key
	digest_ok "$2" || die "the result must be 64 lowercase hex characters"
	call Done "$1" "$2"
	;;
sweep)
	[ "$#" -eq 0 ] || usage
	need_key
	call Sweep
	;;
render)
	[ "$#" -le 1 ] || usage
	read_page "${1:-}"
	;;
show)
	[ "$#" -eq 1 ] && [[ "$1" =~ ^[0-9]+$ ]] || usage
	read_page "h/$1"
	;;
*)
	usage
	;;
esac
