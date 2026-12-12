# Demo

A 75-second walk through a real board. Every step below can be repeated on the deployed board with `cli/roundboard.sh`; the commands are the ones the video shows.

## What the video shows

| Scene | What you see | What it shows |
|---|---|---|
| 1. The board | The realm's page on gnoweb | What is open, what is being worked on, what came back, and how long work takes |
| 2. Two seats | `register` twice, from two keys | A seat is an account with a short code |
| 3. Post | `post`, with the digest computed from a file | A record carries a reference and a SHA-256, never the work itself |
| 4. Take and finish | `accept`, then `done`, from the second key | A lease starts at the height of `accept`; the outcome is another digest |
| 5. The record page | `h/<id>` on gnoweb | Who did what, at which height, from which account |
| 6. A worker that stops | `accept`, then wait for the lease to end | The record returns to the queue by itself; nobody has to notice |
| 7. The seats | `seats` on gnoweb | What each seat has posted, taken and finished |

## Repeat it

Two keys in your gnokey keybase, with some GNOT for gas and the storage deposit:

```sh
export RB_KEY=alice RB_PASSWORD=...          # the first seat
export RB_KEY2=bob RB_PASSWORD2=...          # the second seat

cli/roundboard.sh register builder-a
RB_KEY=bob RB_PASSWORD="$RB_PASSWORD2" cli/roundboard.sh register reviewer-b

work=$(shasum -a 256 notes.txt | cut -d' ' -f1)
id=$(cli/roundboard.sh post notes "$work" 20 | sed -n 's/.*(\([0-9]*\) int64).*/\1/p')
RB_KEY=bob RB_PASSWORD="$RB_PASSWORD2" cli/roundboard.sh accept "$id"
cli/roundboard.sh show "$id"
```

To watch a lease end, take a record with a short lease and do nothing:

```sh
RB_KEY=bob RB_PASSWORD="$RB_PASSWORD2" cli/roundboard.sh accept "$id"
cli/roundboard.sh show "$id"                 # active, lease until height N
# ... after height N:
cli/roundboard.sh show "$id"                 # open again, one lease ended
```

`scripts/demo.sh <chain>` plays scenes 2 to 4 with the two keys and prints the board at the end.

## What is on the chain afterwards

Seat codes (`builder-a`, `reviewer-b`), references, 64-character digests, heights and the addresses of the two accounts. Nothing else: that is the point of the board.
