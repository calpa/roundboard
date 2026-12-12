# Roundboard: the rules and why

The README says what Roundboard is and how to use it. This page is for people reading the code: the rules the board enforces, the choices behind them, and where each rule is tested.

## The two packages

`core` holds the rules and knows nothing about accounts, signatures or the chain. Every function takes the current height as an argument. That is what makes a lease deterministic: it ends at the same height on every chain and in every test.

`realm` is thin. It maps the signer of a transaction to a seat, gives `core` the block height, keeps a short trail of what happened to each record, emits events and draws the pages. No rule lives there.

## A record's life

```
Post ──> Open ──Accept──> Active ──Done──> Done
           │                 │
           │                 ├──Release──> Open
           │                 └──lease ends──> Open (counted as a bounce)
           └──Cancel──> Cancelled
```

| Rule | Where | Tested by |
|---|---|---|
| A seat code is 3 to 24 lowercase letters, digits or hyphens, and is used once. | `core.Register`, `core.ValidCode` | `TestRegister`, `TestValidCode` |
| A reference is 1 to 64 characters from a small set; a digest is 64 lowercase hex characters. | `core.ValidRef`, `core.ValidDigest` | `TestValidRef`, `TestValidDigest` |
| A lease is 1 to 1,000,000 blocks and is fixed when the record is posted. | `core.Post` | `TestPostRejectsBadInput` |
| Only a seat can act; an unknown seat or record changes nothing. | every function in `core` | `TestNoSuchRecord`, `TestSeatNeeded` |
| A seat cannot take its own record. | `core.Accept` | `TestOnlyTheOwnerCanAct` |
| Only the poster withdraws; only the taker releases or finishes. | `core.Cancel`, `Release`, `Done` | `TestOnlyTheOwnerCanAct` |
| The lease runs from the height of `Accept` and covers the next `Lease` heights, the last one included. | `core.Accept` | `TestLeaseEndsAtTheLastValidHeight` |
| On the first height after the lease the taker can no longer finish or release. | `core.Done`, `core.Release` | `TestLeaseOverReturnsRecordToQueue` |
| The next action that goes through brings a record whose lease has ended back to the queue first, with one more bounce for the seat that held it. | `core.Accept`, `core.Cancel`, `core.expire` | `TestLeaseOverReturnsRecordToQueue`, `TestPosterCanWithdrawARecordWhoseLeaseEnded` |
| The seat whose lease ended may take the record again. Two seats taking at the same height: the first call wins. | `core.Accept` | `TestTakerCanRetakeAfterItsLeaseEnded`, `TestAcceptIsFirstComeFirstServed` |
| A release is voluntary and is not a bounce. | `core.Release` | `TestReleaseIsNotABounce` |
| A refused call changes nothing: every check runs before the first write. | every function in `core` | `TestRefusedCallChangesNothing` |
| A reader counts a lease that has ended as open, and lists it with the open records, before any sweep. | `core.Stats`, `core.ListOpen`, `core.ListActive` | `TestStatsCountsAnEndedLeaseAsOpen`, `TestLists` |
| `Sweep` requeues only records whose lease has ended, and each once. | `core.Sweep` | `TestSweepRequeuesOnlyExpiredLeases` |
| A finished or withdrawn record is closed for good. | `core` | `TestHappyPath` |
| Lists are copies, newest first, and paged, so every record stays reachable. | `core.list` | `TestLists`, `TestPages`, `TestLimits` |
| Only a direct call from an account can act; no realm acts for a user. | `realm.account` | `TestCallFromARealmIsRefused` |
| An account without a seat is told to register, before any rule runs. | `realm.holder` | `TestAccountWithoutASeat` |
| One seat per account. | `realm.Register` | `TestRegister` |
| Only the characters of each set go into a reference or a seat code, byte by byte. | `core.ValidRef`, `core.ValidCode` | `TestRefAndCodeAdmitOnlyTheirCharacters` |
| A record that does not exist says so. | `realm.Record` | `TestRecordOfUnknownId` |
| A page never echoes what the visitor typed, so a crafted address puts nothing on the page. | `realm.Render`, `realm.parseID` | `TestPagesDoNotEchoThePageName` |
| The trail of a record keeps every step. | `realm.Events` | `TestTrailKeepsEverything` |

## Why a lease ends by height, not by time

The block height is the one clock every validator agrees on without asking anything outside the chain. A rule written on it gives the same answer when the tests run, on the testnet and on mainnet. It also keeps `core` free of the chain, so its tests need no network.

## Why a worker that stops does not block the work

The failure a hand-off queue must survive is a worker that takes a record and dies. With a lease the record returns to the queue by itself; `Sweep` only makes that visible everywhere sooner. A reader already treats such a record as open, and the next action on it puts it back, so the rule holds even if nobody ever calls `Sweep`.

## What goes on the chain

Identifiers, digests and heights.

- `ref`, `digest` and `result` pass a character-set check before anything is stored. The point is not that a word is impossible to write as a reference; it is that the board offers no field for a description, and the README tells users to keep names and content off it.
- A seat is a code. The account behind it is public like every signer on the chain, and the record page shows it so anyone can check who did what.

## What the realm refuses

- A call whose previous realm is not a user account (`cur.Previous().IsUserCall()`), so no realm can act for a user and a `MsgRun` cannot either.
- A second seat for an account, a used code, a bad code.
- An account without a seat, with a message that says to register.
- Everything `core` refuses, with the same message.

Every refusal is a panic, which aborts the transaction. The rules also check everything before the first write, so a refused call would leave nothing behind even without that.

## Events

`SeatRegistered`, `RecordPosted`, `RecordAccepted`, `RecordReleased`, `RecordFinished`, `RecordCancelled`, `BoardSwept`. They carry the record id and the digest of the work or of the outcome; `RecordPosted` also carries the reference, `SeatRegistered` the seat's code and `BoardSwept` how many records went back. Nothing else.

## Pages

`Render` draws what gnoweb shows. It never echoes the page name: gnoweb renders the answer as markdown, and a crafted address must not be able to put a link or an image on the realm's page. A record's page is `h/` and one to eighteen digits.

The board shows the newest twenty records of each list. When a list is longer, the page links to `page/2` for the next twenty, so the record that has waited longest stays reachable.

## Deployment

The namespace of both packages is the deployer's address, so the paths are the same on the testnet and on mainnet:

- `gno.land/p/<deployer>/roundboard/core`
- `gno.land/r/<deployer>/roundboard`

`core` goes first; `realm` imports it by path. `scripts/deploy.sh` refuses to run unless both packages declare exactly those paths, measures the gas of each deploy with a dry run, and reads the board back at the end.

## Not in this version

- Several boards in one realm. One realm is one board; a second board is a second realm.
- Assigning a record to one seat. Anything open can be taken by any other seat.
- A fee for taking work.
