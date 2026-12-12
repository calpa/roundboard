# Roundboard

A hand-off queue on Gno.land. One seat posts the digest of something to do, another takes it under a lease and finishes it with the digest of the outcome. When a lease ends, the record goes back to the queue, so a worker that stops never blocks the work.

Built for the Gnome Tavern Hackathon (December 2026).

- Board on the testnet (Onyx): https://onyx.testnets.gno.land/r/g1fk9xu66qv7pu0v4sfcj96raa82g5nw5jcs2sxl/roundboard
- Board on mainnet, same path: https://gno.land/r/g1fk9xu66qv7pu0v4sfcj96raa82g5nw5jcs2sxl/roundboard (not deployed yet)
- Rules package: `gno.land/p/g1fk9xu66qv7pu0v4sfcj96raa82g5nw5jcs2sxl/roundboard/core`
- Demo video: to be added with the submission

## Try it in 30 seconds

1. Open the board. The first table is what is waiting.
2. Click a record: its page shows its digests and who did what, at which height.
3. Open **Seats** to see what each seat has posted, taken and finished.
4. In the **Actions** tab, an account with a seat can call `Register`, `Post`, `Accept` and `Done`.

The rules and where each is tested are in [docs/spec.md](docs/spec.md). What the demo shows, and how to repeat it, is in [docs/demo.md](docs/demo.md).

## Why

Agents, bots and CI jobs often need to pass work items to each other. What is worth sharing is not the work itself but the coordination around it: what is waiting, who holds what, for how long, and what came back. Roundboard keeps exactly that, in the open, where every participant sees the same board.

## What goes on the chain

Identifiers, digests and block heights, nothing else.

- A record names something with a short reference and carries the SHA-256 of the work as 64 lowercase hex characters. The work itself stays wherever the team keeps it; the digest lets both sides check they hold the same thing.
- A seat is a short neutral code tied to an account.
- `ref`, `digest` and `result` accept a restricted character set, and the realm stores no other text. Keep descriptions, names and content off the board: the chain is public and permanent.

## Actions

Every action is a call signed by an account that holds a seat. The **Actions** tab of the realm's page gives a form and the matching `gnokey` command.

| Action | What it does |
|---|---|
| `Register(code)` | Takes a seat. One seat per account; the code is 3 to 24 lowercase letters, digits or hyphens. |
| `Post(ref, digest, leaseBlocks)` | Puts a record in the queue. The lease is in blocks; 0 means 1000. Returns the record id. |
| `Accept(id)` | Takes an open record. The lease runs from this height. A seat cannot take its own record. |
| `Release(id)` | Gives an active record back before its lease ends. |
| `Done(id, result)` | Finishes an active record with the SHA-256 of the outcome. |
| `Cancel(id)` | Withdraws an open record. Only the poster can. |
| `Sweep()` | Puts every record whose lease has ended back in the queue. |

A lease ends on the first height after `Accept` plus `leaseBlocks`. From then on the record can be taken by any seat but the poster, the seat whose lease ended included, and that seat can no longer finish it. A refused action changes nothing: the board is brought up to date on the way to a change, never on a refusal.

Each action emits an event (`SeatRegistered`, `RecordPosted`, `RecordAccepted`, `RecordReleased`, `RecordFinished`, `RecordCancelled`, `BoardSwept`), so a tool can follow the board without reading its storage.

## Pages

The realm renders itself in gnoweb:

- the board: what is open, what is being worked on, what was finished, and how long work takes; twenty records of each per page, the older ones on `page/2`, `page/3` and so on;
- one page per record (`h/<id>`) with its digests and what happened to it, by which seat and account;
- the seats (`seats`) with what each has posted, taken and finished;
- `help`, the rules above.

## Command line

`cli/roundboard.sh` wraps `gnokey`, so a machine can post, take and finish records from a scheduler. It needs `gnokey` (Gno toolchain 1.8.1) on the path.

```sh
export RB_KEY=alice RB_PASSWORD=...          # a key in your gnokey keybase
export RB_KEY2=bob RB_PASSWORD2=...          # a second key: a seat cannot take its own record
# Defaults: chain onyx-1, RPC https://rpc.onyx.testnets.gno.land:443

cli/roundboard.sh register builder-a
RB_KEY=bob RB_PASSWORD="$RB_PASSWORD2" cli/roundboard.sh register reviewer-b
cli/roundboard.sh post job-42 "$(shasum -a 256 work.json | cut -d' ' -f1)" 600
RB_KEY=bob RB_PASSWORD="$RB_PASSWORD2" cli/roundboard.sh accept 42
RB_KEY=bob RB_PASSWORD="$RB_PASSWORD2" cli/roundboard.sh done 42 "$(shasum -a 256 result.json | cut -d' ' -f1)"
cli/roundboard.sh render                     # the board, as markdown
cli/roundboard.sh show 42                    # one record
```

A transaction that times out is not retried: it may have gone through, and posting twice would add the record twice. Look at the board first.

## Development

The code is in two packages.

| Package | Path on chain | Holds |
|---|---|---|
| `core/` | `gno.land/p/g1fk9xu66qv7pu0v4sfcj96raa82g5nw5jcs2sxl/roundboard/core` | The rules, with no dependency on the chain. Every function takes the current height. |
| `realm/` | `gno.land/r/g1fk9xu66qv7pu0v4sfcj96raa82g5nw5jcs2sxl/roundboard` | Accounts, the block height, events and the pages. |

You need the Gno toolchain 1.8.1 (`gno`, `gnokey`, `gnodev`). The `gno` tool reads the standard library from a checkout of `gnolang/gno` at the same tag, pointed to by `GNOROOT`:

```sh
git clone --depth 1 --filter=blob:none --sparse --branch v1.8.1 https://github.com/gnolang/gno.git ~/.gno/src/gno
git -C ~/.gno/src/gno sparse-checkout set gnovm/stdlibs gnovm/tests/stdlibs
mkdir -p ~/.gno/src/gno/examples/gno.land/p ~/.gno/src/gno/examples/gno.land/r
export GNOROOT=~/.gno/src/gno PATH="$HOME/.gno/bin:$PATH"
```

```sh
gno fmt -w ./core ./realm
gno lint ./core/... ./realm/...
(cd core && gno test .)           # the rules
(cd realm && gno test .)          # the realm, with the core package found through gnowork.toml
gnodev local -no-examples         # a local chain with both packages, gnoweb on 127.0.0.1:8888
```

`scripts/check.sh` runs the format check, the lint, the syntax of the shell scripts and both test suites. With `--chain` it also rehearses everything on an empty local chain, in a copy of the repository: the deploy, a short demonstration with two keys, a second deploy that must be refused, a bad page name that must be refused, and the board read back as markdown. It needs two keys of yours and their passwords:

```sh
RB_KEY=alice RB_PASSWORD=... RB_KEY2=bob RB_PASSWORD2=... scripts/check.sh --chain
```

## Deploying

`core` first, then `realm`, which imports it by path. `scripts/deploy.sh <testnet|mainnet>` does both with `gnokey addpkg`, then prints what the chain says about both packages. A package that has just been deployed stays `inert`, "waiting for a package approver to enable it", until the chain's approver gets to it; until then the board's page answers "package not found". `scripts/deploy.sh status <testnet|mainnet>` reports both statuses at any time, with `RB_ADDRESS=<address>` in place of `RB_KEY`, and reads back the board once it answers. A package path is permanent on mainnet: deploy to the testnet first and check the path there.

## Honest notes

The board was built by calpa with AI coding agents. The transactions on the deployed boards are demo and own-use transactions by the author's accounts, not by outside users.

## License

MIT. The Gno toolchain and the standard library it links against are not part of this repository.
