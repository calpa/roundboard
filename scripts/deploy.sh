#!/usr/bin/env bash
# Deploy Roundboard to a chain: the core package first, then the realm that
# imports it.
#
#   scripts/deploy.sh testnet
#   scripts/deploy.sh mainnet      (only with RB_I_HAVE_CHECKED_THE_PATH=yes)
#   scripts/deploy.sh dev          (a local gnodev on 127.0.0.1:26657)
#   scripts/deploy.sh status <chain>   what the chain says about both packages
#
# A package that has just been deployed is "inert" until the chain's
# approver enables it; on the testnet that takes minutes, longer when the
# approver is behind. Until then the realm's page and queries answer "package
# not found". The script reports the status after deploying.
#
# RB_KEY is the name of the deployer's key in the gnokey keybase; its
# RB_PASSWORD is read from the terminal when unset. The deployer's address is
# the namespace of both packages, so core/ and realm/ must declare it in
# their gnomod.toml, and realm/roundboard.gno in SelfPath.
#
# Only the package's code goes up: tests are left out, since every byte on
# chain locks a deposit. Each deploy first measures its gas with a dry run,
# then is sent with that much gas plus a fifth, because the fee is paid in
# full whatever the transaction ends up using.
#
# A package path is permanent. This script deploys each package once: when
# the chain already holds it, the chain refuses and nothing changes.

set -euo pipefail

cd "$(dirname "$0")/.."

: "${RB_MAX_DEPOSIT:=5000000ugnot}"
: "${RB_GAS_MARGIN:=120}"          # percent of the measured gas to ask for

usage() {
	sed -n '2,26p' "$0" | sed 's/^# \{0,1\}//'
	exit 2
}

die() {
	echo "deploy: $*" >&2
	exit 1
}

# query <arguments...>: read from the chain, giving up after
# RB_QUERY_TIMEOUT seconds. A chain can accept the connection and never
# answer, which the testnet's RPC does at times; without a limit gnokey
# waits for minutes. GNU timeout is used when it is installed.
query() {
	if command -v timeout > /dev/null 2>&1; then
		timeout "${RB_QUERY_TIMEOUT:-30}" gnokey query "$@"
	else
		gnokey query "$@"
	fi
}

# package_status prints the chain's own record of both packages, and reads
# the board back when the realm answers.
package_status() {
	local path record state reason pending
	for path in "$core_path" "$realm_path"; do
		record=
		query vm/qpkgmeta_json -data "$path" -remote "$RB_REMOTE" 2>/dev/null | sed -n 's/^data: //p' >"$stage/meta" || true
		read -r record <"$stage/meta" || true
		if [ -z "$record" ]; then
			echo "$path: not on $RB_CHAINID, or the chain did not answer"
			continue
		fi
		state=$(printf '%s' "$record" | sed -n 's/.*"status":"\([^"]*\)".*/\1/p')
		reason=$(printf '%s' "$record" | sed -n 's/.*"reason":"\([^"]*\)".*/\1/p')
		pending=$(printf '%s' "$record" | sed -n 's/.*"pending":\([a-z]*\).*/\1/p')
		echo "$path: $state${reason:+, $reason} (pending: ${pending:-unknown})"
	done
	if RB_PKGPATH="$realm_path" cli/roundboard.sh render >"$stage/board.md" 2>"$stage/board.err"; then
		echo "== the board reads back"
		head -n 3 "$stage/board.md"
	else
		echo "the board does not read back yet: ${RB_CHAINID}"
		sed -n '1,2p' "$stage/board.err"
	fi
}

[ "$#" -ge 1 ] || usage
mode=deploy
if [ "$1" = "status" ]; then
	mode=status
	shift
fi
[ "$#" -eq 1 ] || usage
target=$1
case "$target" in
testnet) export RB_CHAINID=onyx-1 RB_REMOTE=https://rpc.onyx.testnets.gno.land:443 ;;
dev) export RB_CHAINID=dev RB_REMOTE=http://127.0.0.1:26657 ;;
mainnet)
	if [ "$mode" = "deploy" ]; then
		[ "${RB_I_HAVE_CHECKED_THE_PATH:-}" = "yes" ] || die "a package path is permanent on mainnet; deploy to the testnet first, then set RB_I_HAVE_CHECKED_THE_PATH=yes"
	fi
	export RB_CHAINID=gnoland-1 RB_REMOTE=https://rpc.gno.land:443
	;;
*) usage ;;
esac

if [ -n "${RB_KEY:-}" ]; then
	address=$(gnokey list | awk -v key="$RB_KEY" '$2 == key {print $6; exit}')
	case "$address" in
	g1*) ;;
	*) die "cannot find the address of key $RB_KEY" ;;
	esac
elif [ "$mode" = "status" ] && [ -n "${RB_ADDRESS:-}" ]; then
	address=$RB_ADDRESS
else
	die "set RB_KEY to the name of the deployer's key"
fi

core_path="gno.land/p/$address/roundboard/core"
realm_path="gno.land/r/$address/roundboard"

# The module declared in each package must be the path it is deployed to,
# and the realm must import the core package at that path.
[ "$(sed -n 's/^module = "\(.*\)"$/\1/p' core/gnomod.toml)" = "$core_path" ] || die "core/gnomod.toml does not declare $core_path"
[ "$(sed -n 's/^module = "\(.*\)"$/\1/p' realm/gnomod.toml)" = "$realm_path" ] || die "realm/gnomod.toml does not declare $realm_path"
# Only the files that go up are looked at: the tests stay out of a deploy.
imports=$(ls realm/*.gno | grep -v '_test\.gno$' | xargs grep -h -o '"gno.land/p/[^"]*"' | sort -u)
[ "$imports" = "\"$core_path\"" ] || die "the realm must import the core package only, at $core_path (found: $imports)"
grep -q "SelfPath = \"$realm_path\"" realm/roundboard.gno || die "SelfPath is not $realm_path"

if [ "$mode" = "status" ]; then
	stage=$(mktemp -d)
	trap 'rm -rf "$stage"' EXIT
	package_status
	exit 0
fi

export GNOROOT="${GNOROOT:-$HOME/.gno/src/gno}"
(cd core && gno test .) >/dev/null
(cd realm && gno test .) >/dev/null
echo "tests pass"

stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT

# stage <dir>: copy a package without its tests.
stage() {
	mkdir -p "$stage/$1"
	cp "$1/gnomod.toml" "$stage/$1/"
	for f in "$1"/*.gno; do
		case "$f" in
		*_test.gno) ;;
		*) cp "$f" "$stage/$1/" ;;
		esac
	done
}
stage core
stage realm

# gnokey <arguments...>: run gnokey with the key's password on stdin.
gnokey_() {
	if [ -n "${RB_PASSWORD:-}" ]; then
		printf '%s\n' "$RB_PASSWORD" | gnokey "$@" -insecure-password-stdin "$RB_KEY"
	else
		gnokey "$@" "$RB_KEY"
	fi
}

# addpkg <path> <dir>: measure, then deploy.
addpkg() {
	local path=$1 dir=$2 wanted fee measure rc=0
	measure=$(gnokey_ maketx addpkg -pkgpath "$path" -pkgdir "$dir" -simulate only \
		-gas-wanted 200000000 -gas-fee 200000ugnot -max-deposit "$RB_MAX_DEPOSIT" \
		-chainid "$RB_CHAINID" -remote "$RB_REMOTE" 2>&1) || rc=$?
	wanted=$(printf '%s\n' "$measure" | sed -n 's/.*with 5% margin: \([0-9]*\).*/\1/p' | head -n 1)
	case "$wanted" in
	'' | *[!0-9]*)
		printf '%s\n' "$measure" | grep -E '^(--=|Data:)' >&2 || true
		die "could not measure the gas for $path; the chain may already hold it"
		;;
	esac
	wanted=$((wanted * RB_GAS_MARGIN / 100))
	fee=$((wanted / 1000 + 1))
	echo "== $path: about $wanted gas, fee $fee"
	local out rc=0
	out=$(gnokey_ maketx addpkg -pkgpath "$path" -pkgdir "$dir" \
		-gas-wanted "$wanted" -gas-fee "${fee}ugnot" -max-deposit "$RB_MAX_DEPOSIT" \
		-chainid "$RB_CHAINID" -remote "$RB_REMOTE" 2>&1) || rc=$?
	local ok
	ok=$(printf '%s\n' "$out" | grep -c '^OK!' || true)
	if [ "$rc" -ne 0 ] || [ "$ok" -lt 1 ]; then
		# The whole output, not a summary: what went wrong is in the lines
		# that do not match the summary's shape.
		printf '%s\n' "$out" | grep -v -E '^Enter password\.?$' >&2
		die "deploying $path failed; look at the board before trying again"
	fi
	printf '%s\n' "$out" | grep -E '^(OK!|GAS USED|HEIGHT|STORAGE DELTA|STORAGE FEE|PKGPATH|EVENTS)'
}

addpkg "$core_path" "$stage/core"
addpkg "$realm_path" "$stage/realm"

echo "== what the chain says"
package_status
echo "deployed to $RB_CHAINID: $realm_path"
