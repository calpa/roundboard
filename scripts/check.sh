#!/usr/bin/env bash
# Check everything that can be checked without a network: format, lint, the
# shell scripts' syntax and the tests of both packages.
#
#   scripts/check.sh            format, lint, syntax, tests
#   scripts/check.sh --chain    the same, then a rehearsal on a local chain
#
# The rehearsal copies the repository, points the copy at the namespace of a
# key you name, starts an empty local chain with gnodev, deploys both
# packages with scripts/deploy.sh, plays scripts/demo.sh with a second key,
# and checks that a second deploy is refused, that a bad page name is
# refused and that the board reads back as markdown. Nothing in the working
# tree is touched. It needs gnodev, two keys in your gnokey keybase and
# their passwords, and takes about a minute:
#
#   RB_KEY=alice RB_PASSWORD=... RB_KEY2=bob RB_PASSWORD2=... scripts/check.sh --chain

set -euo pipefail

cd "$(dirname "$0")/.."
export GNOROOT="${GNOROOT:-$HOME/.gno/src/gno}"
export PATH="$HOME/.gno/bin:$PATH"

command -v gno >/dev/null || {
	echo "check: the Gno toolchain is not on the path (see README, Development)" >&2
	exit 2
}
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT


echo "== format"
# gno fmt -diff prints what it would change and fails when there is anything.
gno fmt -diff ./core ./realm
echo "== lint"
gno lint ./core/... ./realm/...
echo "== shell syntax"
for script in cli/roundboard.sh scripts/deploy.sh scripts/demo.sh scripts/check.sh; do
	bash -n "$script"
done
echo "== tests"
(cd core && gno test . -v >"$out/core.log" 2>&1) || {
	cat "$out/core.log" >&2
	exit 1
}
(cd realm && gno test . -v >"$out/realm.log" 2>&1) || {
	cat "$out/realm.log" >&2
	exit 1
}
core_n=$(grep -c -- '--- PASS' "$out/core.log" || true)
realm_n=$(grep -c -- '--- PASS' "$out/realm.log" || true)
# A suite that ran fewer tests than it has is not green, whatever it printed.
if [ "$core_n" -lt 24 ] || [ "$realm_n" -lt 11 ]; then
	echo "check: fewer tests ran than the suites hold (core $core_n, realm $realm_n)" >&2
	exit 1
fi
echo "core: $core_n tests"
echo "realm: $realm_n tests"

[ "${1:-}" = "--chain" ] || exit 0

for name in RB_KEY RB_KEY2 RB_PASSWORD RB_PASSWORD2; do
	[ -n "${!name:-}" ] || {
		echo "check: --chain needs $name" >&2
		exit 2
	}
done
command -v gnodev >/dev/null || {
	echo "check: --chain needs gnodev" >&2
	exit 2
}
lsof -nP -iTCP:8888 -sTCP:LISTEN >/dev/null 2>&1 && {
	echo "check: something already listens on 8888; stop it first" >&2
	exit 2
}

work=$(mktemp -d)
cleanup() {
	# Nothing listened on 8888 before this script started, so the chain
	# there is ours, whatever process it ended up in.
	lsof -nP -tiTCP:8888 -sTCP:LISTEN 2>/dev/null | xargs kill 2>/dev/null || true
	rm -rf "$work" "$out"
}
trap cleanup EXIT

addr=$(gnokey list | awk -v key="$RB_KEY" '$2 == key {print $6; exit}')
case "$addr" in
g1*) ;;
*) echo "check: cannot find the address of key $RB_KEY" >&2; exit 2 ;;
esac

echo "== a copy of the repository at the namespace of $RB_KEY"
mkdir -p "$work/placeholder/nothing" "$work/repo"
printf 'module = "gno.land/p/demo/nothing"\ngno = "0.9"\n' > "$work/placeholder/nothing/gnomod.toml"
printf 'package nothing\n\n// Answer is what this placeholder package exports.\nconst Answer = 42\n' > "$work/placeholder/nothing/nothing.gno"
rsync -a --exclude .git ./ "$work/repo/"
own=$(sed -n 's/^module = "gno.land\/r\/\(g1[a-z0-9]*\)\/roundboard"$/\1/p' "$work/repo/realm/gnomod.toml")
for f in core/gnomod.toml realm/gnomod.toml realm/roundboard.gno realm/render.gno realm/roundboard_test.gno cli/roundboard.sh; do
	sed -i.bak "s/$own/$addr/g" "$work/repo/$f" && rm -f "$work/repo/$f.bak"
done

echo "== an empty local chain"
(cd "$work" && exec gnodev local -no-examples -no-watch -extra-root "$work/placeholder") >"$work/node.log" 2>&1 &
node=$!
for _ in $(seq 1 30); do
	curl -s -m 2 -o /dev/null http://127.0.0.1:8888/ && break
	sleep 1
done
curl -s -m 5 -o /dev/null -X POST http://127.0.0.1:8888/reset || true
sleep 2
export RB_CHAINID=dev RB_REMOTE=http://127.0.0.1:26657 RB_PKGPATH="gno.land/r/$addr/roundboard"

echo "== deploy"
(cd "$work/repo" && bash scripts/deploy.sh dev | grep -E '^(==|OK!|GAS USED|STORAGE DELTA|deployed)')
echo "== demo"
(cd "$work/repo" && bash scripts/demo.sh dev | grep -E '^(==|   posted|\*\*)')
echo "== a second deploy is refused"
if (cd "$work/repo" && bash scripts/deploy.sh dev) >"$work/second.log" 2>&1; then
	echo "check: the second deploy was not refused" >&2
	exit 1
fi
grep -q "already hold it" "$work/second.log" || {
	echo "check: the second deploy failed for another reason:" >&2
	tail -n 5 "$work/second.log" >&2
	exit 1
}
echo "refused: the chain already holds the packages"
echo "== a bad page name is refused"
if "$work/repo/cli/roundboard.sh" render 'a b' >/dev/null 2>&1; then
	echo "check: a bad page name was not refused" >&2
	exit 1
fi
echo "refused"
echo "== the board reads back as markdown"
"$work/repo/cli/roundboard.sh" render >"$work/board.md"
head -n 1 "$work/board.md" | grep -q '^# Roundboard$' || {
	echo "check: the board did not read back as markdown:" >&2
	head -n 5 "$work/board.md" >&2
	exit 1
}
grep -q '^\*\*2 seats · 3 records · 2 open' "$work/board.md" || {
	echo "check: the board after the demo is not as expected:" >&2
	grep '^\*\*' "$work/board.md" >&2
	exit 1
}
echo "all checks pass"
