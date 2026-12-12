package core

import "testing"

var (
	digestA = "1111111111111111111111111111111111111111111111111111111111111111"
	digestB = "2222222222222222222222222222222222222222222222222222222222222222"
	digestC = "abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789"
)

// ready returns a board with three seats, registered at height 10.
func ready() *Board {
	b := &Board{}
	for _, code := range []string{"builder-a", "reviewer-b", "runner-c"} {
		if _, err := b.Register(code, 10); err != nil {
			panic(err)
		}
	}
	return b
}

func TestRegister(t *testing.T) {
	b := &Board{}
	s, err := b.Register("builder-a", 10)
	if err != nil || s.ID != 1 || s.Joined != 10 {
		t.Fatalf("first seat: %v %v", s, err)
	}
	s, err = b.Register("reviewer-b", 11)
	if err != nil || s.ID != 2 {
		t.Fatalf("second seat: %v %v", s, err)
	}
	if _, err := b.Register("builder-a", 12); err != ErrSeatTaken {
		t.Fatalf("duplicate code: got %v", err)
	}
	if len(b.Count) != 2 {
		t.Fatalf("tallies: %d", len(b.Count))
	}
	if got, ok := b.SeatByID(3); ok || got.ID != 0 {
		t.Fatalf("unknown seat returned %v", got)
	}
}

func TestValidCode(t *testing.T) {
	for _, code := range []string{"ab", "", "Builder", "builder_a", "a b", "-abc", "01234567890123456789012345", "道具"} {
		if ValidCode(code) {
			t.Errorf("%q should be rejected", code)
		}
	}
	for _, code := range []string{"abc", "builder-a", "r2d2", "012345678901234567890123"} {
		if !ValidCode(code) {
			t.Errorf("%q should be accepted", code)
		}
	}
}

func TestValidRef(t *testing.T) {
	for _, ref := range []string{"a", "job-42", "batch.2026-12-12", "a:b_c-d.e", "0123456789012345678901234567890123456789012345678901234567890123"} {
		if !ValidRef(ref) {
			t.Errorf("%q should be accepted", ref)
		}
	}
	for _, ref := range []string{"-a", ".a", "a b", "Job", "任務", "a/b", "a?b", "01234567890123456789012345678901234567890123456789012345678901234"} {
		if ValidRef(ref) {
			t.Errorf("%q should be rejected", ref)
		}
	}
}

func TestValidDigest(t *testing.T) {
	if !ValidDigest(digestA) || !ValidDigest(digestC) {
		t.Fatal("a 64 character lowercase hex string is a digest")
	}
	for _, s := range []string{"", digestA[:63], digestA + "0", "ABCDEF0123456789abcdef0123456789abcdef0123456789abcdef0123456789", "g111111111111111111111111111111111111111111111111111111111111111"} {
		if ValidDigest(s) {
			t.Errorf("%q should be rejected", s)
		}
	}
}

func TestPostRejectsBadInput(t *testing.T) {
	b := ready()
	cases := []struct {
		name   string
		poster int64
		ref    string
		digest string
		lease  int64
		want   error
	}{
		{"unknown seat", 9, "job-1", digestA, 100, ErrNoSuchSeat},
		{"bad ref", 1, "Job 1", digestA, 100, ErrBadRef},
		{"bad digest", 1, "job-1", "abc", 100, ErrBadDigest},
		{"zero lease", 1, "job-1", digestA, 0, ErrBadLease},
		{"huge lease", 1, "job-1", digestA, 1000001, ErrBadLease},
	}
	for _, c := range cases {
		if _, err := b.Post(c.poster, c.ref, c.digest, c.lease, 20); err != c.want {
			t.Errorf("%s: got %v, want %v", c.name, err, c.want)
		}
	}
	if len(b.Records) != 0 || b.NextID != 0 {
		t.Fatalf("a rejected post must not change the board")
	}
}

func TestHappyPath(t *testing.T) {
	b := ready()
	rec, err := b.Post(1, "job-1", digestA, 100, 20)
	if err != nil || rec.ID != 1 || rec.Status != Open || rec.Lease != 100 {
		t.Fatalf("post: %v %v", rec, err)
	}
	rec, err = b.Accept(2, 1, 25)
	if err != nil || rec.Status != Active || rec.Taker != 2 || rec.LeaseUntil != 125 {
		t.Fatalf("accept: %v %v", rec, err)
	}
	rec, err = b.Done(2, 1, digestB, 40)
	if err != nil || rec.Status != Done || rec.Result != digestB || rec.Closed != 40 || rec.LeaseUntil != 0 {
		t.Fatalf("done: %v %v", rec, err)
	}
	st := b.Stats(40)
	if st.Open != 0 || st.Active != 0 || st.Done != 1 || st.FinishBlocks != 20 {
		t.Fatalf("stats: %+v", st)
	}
	if b.Count[0].Posts != 1 || b.Count[1].Takes != 1 || b.Count[1].Dones != 1 {
		t.Fatalf("tallies: %+v", b.Count)
	}
	// A finished record is closed to every action.
	if _, err := b.Accept(3, 1, 41); err != ErrNotOpen {
		t.Errorf("accept done: %v", err)
	}
	if _, err := b.Done(2, 1, digestC, 41); err != ErrNotActive {
		t.Errorf("done twice: %v", err)
	}
	if _, err := b.Cancel(1, 1, 41); err != ErrNotOpen {
		t.Errorf("cancel done: %v", err)
	}
	if _, err := b.Release(2, 1, 41); err != ErrNotActive {
		t.Errorf("release done: %v", err)
	}
}

func TestOnlyTheOwnerCanAct(t *testing.T) {
	b := ready()
	if _, err := b.Post(1, "job-1", digestA, 100, 20); err != nil {
		t.Fatal(err)
	}
	if _, err := b.Cancel(2, 1, 21); err != ErrWrongSeat {
		t.Errorf("cancel by another seat: %v", err)
	}
	if _, err := b.Accept(1, 1, 21); err != ErrSameSeat {
		t.Errorf("take own record: %v", err)
	}
	if _, err := b.Accept(9, 1, 21); err != ErrNoSuchSeat {
		t.Errorf("take by unknown seat: %v", err)
	}
	if _, err := b.Accept(2, 1, 21); err != nil {
		t.Fatal(err)
	}
	if _, err := b.Done(3, 1, digestB, 22); err != ErrWrongSeat {
		t.Errorf("done by another seat: %v", err)
	}
	if _, err := b.Release(3, 1, 22); err != ErrWrongSeat {
		t.Errorf("release by another seat: %v", err)
	}
	if _, err := b.Cancel(1, 1, 22); err != ErrNotOpen {
		t.Errorf("cancel an active record: %v", err)
	}
	if _, err := b.Accept(3, 1, 22); err != ErrNotOpen {
		t.Errorf("take an active record: %v", err)
	}
}

func TestNoSuchRecord(t *testing.T) {
	b := ready()
	if _, err := b.Cancel(1, 1, 21); err != ErrNoSuchRecord {
		t.Errorf("cancel: %v", err)
	}
	if _, err := b.Accept(2, 1, 21); err != ErrNoSuchRecord {
		t.Errorf("accept: %v", err)
	}
	if _, err := b.Release(2, 1, 21); err != ErrNoSuchRecord {
		t.Errorf("release: %v", err)
	}
	if _, err := b.Done(2, 1, digestB, 21); err != ErrNoSuchRecord {
		t.Errorf("done: %v", err)
	}
	if got, ok := b.Get(0); ok || got.ID != 0 {
		t.Errorf("get 0 returned %v", got)
	}
}

func TestLeaseEndsAtTheLastValidHeight(t *testing.T) {
	b := ready()
	if _, err := b.Post(1, "job-1", digestA, 10, 20); err != nil {
		t.Fatal(err)
	}
	if _, err := b.Accept(2, 1, 30); err != nil {
		t.Fatal(err)
	}
	// The lease covers heights 31 to 40. At 40 the taker can still finish.
	if _, err := b.Done(2, 1, digestB, 40); err != nil {
		t.Fatalf("done on the last height of the lease: %v", err)
	}
	if _, err := b.Post(1, "job-2", digestA, 10, 41); err != nil {
		t.Fatal(err)
	}
	if _, err := b.Accept(3, 2, 41); err != nil {
		t.Fatal(err)
	}
	// At 41 the lease is still running, so Done must refuse for the wrong
	// reason check: it is another seat.
	if _, err := b.Done(2, 2, digestB, 41); err != ErrWrongSeat {
		t.Errorf("done by another seat inside the lease: %v", err)
	}
}

func TestLeaseOverReturnsRecordToQueue(t *testing.T) {
	b := ready()
	b.Post(1, "job-1", digestA, 10, 20)
	b.Accept(2, 1, 30)
	// Height 41 is past the lease (it covered 31 to 40). The taker can no
	// longer finish or release, and the refusal itself changes nothing.
	if _, err := b.Done(2, 1, digestB, 41); err != ErrLeaseOver {
		t.Fatalf("done after the lease: %v", err)
	}
	if _, err := b.Release(2, 1, 41); err != ErrLeaseOver {
		t.Fatalf("release after the lease: %v", err)
	}
	got, _ := b.Get(1)
	if got.Status != Active || got.Taker != 2 || got.Bounces != 0 {
		t.Fatalf("a refusal must leave the record as it was: %+v", got)
	}
	// A reader already counts it as open, before anything writes that down.
	if st := b.Stats(41); st.Open != 1 || st.Active != 0 {
		t.Fatalf("stats after the lease: %+v", st)
	}
	// The next action that goes through puts it back in the queue first.
	rec, err := b.Accept(3, 1, 50)
	if err != nil || rec.Taker != 3 || rec.LeaseUntil != 60 || rec.Bounces != 1 {
		t.Fatalf("second take: %v %v", rec, err)
	}
	if b.Count[1].Bounces != 1 || b.Count[1].Dones != 0 || b.Count[1].Takes != 1 {
		t.Fatalf("tally after a bounce: %+v", b.Count[1])
	}
	if rec, err = b.Done(3, 1, digestC, 55); err != nil || rec.Status != Done {
		t.Fatalf("done by the second taker: %v %v", rec, err)
	}
}

func TestReleaseIsNotABounce(t *testing.T) {
	b := ready()
	if _, err := b.Post(1, "job-1", digestA, 10, 20); err != nil {
		t.Fatal(err)
	}
	if _, err := b.Accept(2, 1, 30); err != nil {
		t.Fatal(err)
	}
	rec, err := b.Release(2, 1, 33)
	if err != nil || rec.Status != Open || rec.Bounces != 0 || rec.Taker != 0 {
		t.Fatalf("release: %v %v", rec, err)
	}
	if b.Count[1].Takes != 1 || b.Count[1].Bounces != 0 {
		t.Fatalf("tally after a release: %+v", b.Count[1])
	}
	// Back in the queue nobody holds the record, so any seat that tries to
	// release or finish it is told it is not being worked on, whoever asks.
	if _, err := b.Release(3, 1, 34); err != ErrNotActive {
		t.Errorf("release of a record nobody holds: %v", err)
	}
	if _, err := b.Done(3, 1, digestB, 34); err != ErrNotActive {
		t.Errorf("done on a record nobody holds: %v", err)
	}
	if _, err := b.Done(2, 1, digestB, 34); err != ErrNotActive {
		t.Errorf("done on a record nobody holds, by the seat that released it: %v", err)
	}
}

func TestSweepRequeuesOnlyExpiredLeases(t *testing.T) {
	b := ready()
	b.Post(1, "job-1", digestA, 10, 20)
	b.Post(1, "job-2", digestA, 10, 20)
	b.Accept(2, 1, 30) // lease 31 to 40
	b.Accept(2, 2, 35) // lease 36 to 45
	if n := b.Sweep(40); n != 0 {
		t.Fatalf("nothing to sweep at 40, got %d", n)
	}
	if n := b.Sweep(41); n != 1 {
		t.Fatalf("one lease ended at 41, got %d", n)
	}
	if n := b.Sweep(41); n != 0 {
		t.Fatalf("a swept record is not swept twice, got %d", n)
	}
	if n := b.Sweep(46); n != 1 {
		t.Fatalf("the second lease ends at 46, got %d", n)
	}
	st := b.Stats(46)
	if st.Open != 2 || st.Active != 0 || st.Bounces != 2 {
		t.Fatalf("stats after the sweep: %+v", st)
	}
}

func TestStatsCountsAnEndedLeaseAsOpen(t *testing.T) {
	b := ready()
	b.Post(1, "job-1", digestA, 10, 20)
	b.Post(1, "job-2", digestA, 10, 20)
	b.Accept(2, 1, 30)
	b.Cancel(1, 2, 31)
	if st := b.Stats(35); st.Open != 0 || st.Active != 1 || st.Cancelled != 1 || st.Bounces != 0 {
		t.Fatalf("inside the lease: %+v", st)
	}
	// No sweep has run; the reader still sees the queue as it really is.
	if st := b.Stats(41); st.Open != 1 || st.Active != 0 || st.Bounces != 0 {
		t.Fatalf("after the lease, before the sweep: %+v", st)
	}
	if st := b.Stats(41); st.Seats != 3 || st.Done != 0 || st.FinishBlocks != -1 {
		t.Fatalf("seats and finish: %+v", st)
	}
}

func TestLists(t *testing.T) {
	b := ready()
	b.Post(1, "job-1", digestA, 10, 20)
	b.Post(1, "job-2", digestA, 10, 21)
	b.Post(1, "job-3", digestA, 10, 22)
	b.Accept(2, 2, 23)
	b.Cancel(1, 3, 24)
	open := b.ListOpen(24, 0, 10)
	if len(open) != 1 || open[0].ID != 1 {
		t.Fatalf("open: %+v", open)
	}
	// Record 2 was taken at 23 with a lease of 10. Before the lease ends it
	// is not in the queue; after it ends it is, without any sweep.
	if open = b.ListOpen(33, 0, 10); len(open) != 1 {
		t.Fatalf("inside the lease the record is not open: %+v", open)
	}
	if open = b.ListOpen(34, 0, 10); len(open) != 2 || open[0].ID != 2 || open[1].ID != 1 {
		t.Fatalf("after the lease the record is back in the queue: %+v", open)
	}
	active := b.ListActive(24, 0, 10)
	if len(active) != 1 || active[0].ID != 2 || active[0].Taker != 2 {
		t.Fatalf("active: %+v", active)
	}
	if active = b.ListActive(34, 0, 10); len(active) != 0 {
		t.Fatalf("an ended lease is not active: %+v", active)
	}
	finished := b.ListFinished(0, 10)
	if len(finished) != 1 || finished[0].ID != 3 {
		t.Fatalf("finished: %+v", finished)
	}
	if got := b.ListOpen(24, 0, 0); len(got) != 1 {
		t.Fatalf("a zero limit falls back to the default: %d", len(got))
	}
	// The newest come first, and the limit is respected.
	for i := 4; i <= 25; i++ {
		b.Post(1, "job-x", digestA, 10, int64(100+i))
	}
	got := b.ListOpen(24, 0, 3)
	if len(got) != 3 || got[0].ID != 25 || got[2].ID != 23 {
		t.Fatalf("newest first: %+v", got)
	}
	// A list is a copy: changing it does not change the board.
	got[0].Status = Done
	if inside, _ := b.Get(25); inside.Status != Open {
		t.Fatalf("a list leaked the board's storage: %+v", inside)
	}
}

func TestPages(t *testing.T) {
	b := ready()
	// Open at height 24: record 1 and records 4 to 25, that is 23 records.
	b.Post(1, "job-1", digestA, 10, 20)
	b.Post(1, "job-2", digestA, 10, 21)
	b.Post(1, "job-3", digestA, 10, 22)
	b.Accept(2, 2, 23)
	b.Cancel(1, 3, 24)
	for i := 4; i <= 25; i++ {
		b.Post(1, "job-x", digestA, 10, int64(100+i))
	}
	pages := [][]int64{}
	for offset := 0; ; offset += 5 {
		page := b.ListOpen(24, offset, 5)
		ids := []int64{}
		for _, r := range page {
			ids = append(ids, r.ID)
		}
		pages = append(pages, ids)
		if len(page) < 5 {
			break
		}
	}
	// Every open record is reached exactly once, newest first, and the
	// oldest, which has waited longest, is on the last page.
	seen := map[int64]int{}
	order := []int64{}
	for _, ids := range pages {
		order = append(order, ids...)
		for _, id := range ids {
			seen[id]++
		}
	}
	if len(seen) != 23 || len(order) != 23 {
		t.Fatalf("pages reach %d records in %d places: %v", len(seen), len(order), pages)
	}
	for id, n := range seen {
		if n != 1 {
			t.Fatalf("record %d appears %d times: %v", id, n, pages)
		}
	}
	if order[0] != 25 || order[len(order)-1] != 1 {
		t.Fatalf("newest first, oldest last: %v", order)
	}
	for i := 1; i < len(order); i++ {
		if order[i] >= order[i-1] {
			t.Fatalf("pages are not in order: %v", order)
		}
	}
	if got := b.ListOpen(24, 23, 5); len(got) != 0 {
		t.Fatalf("a page past the end is empty: %+v", got)
	}
	if got := b.ListOpen(24, -5, 5); len(got) != 5 || got[0].ID != 25 {
		t.Fatalf("a negative offset is the first page: %+v", got)
	}
	if got := b.ListFinished(1, 5); len(got) != 0 {
		t.Fatalf("the finished list pages too: %+v", got)
	}
}

func TestLimits(t *testing.T) {
	b := ready()
	for i := 0; i < 130; i++ {
		b.Post(1, "job-x", digestA, 10, int64(100+i))
	}
	if got := len(b.ListOpen(24, 0, -5)); got != DefaultLimit {
		t.Fatalf("a negative limit falls back to the default: %d", got)
	}
	if got := len(b.ListOpen(24, 0, 7)); got != 7 {
		t.Fatalf("a limit within range is kept: %d", got)
	}
	if got := len(b.ListOpen(24, 0, MaxLimit+5)); got != MaxLimit {
		t.Fatalf("a limit above the maximum is capped: %d", got)
	}
}

func TestSeatStats(t *testing.T) {
	b := ready()
	b.Post(1, "job-1", digestA, 10, 20)
	b.Post(2, "job-2", digestA, 10, 20)
	b.Accept(2, 1, 21)
	b.Release(2, 1, 22)
	b.Accept(3, 1, 23)
	b.Done(3, 1, digestB, 24)
	rows := b.SeatStats()
	if len(rows) != 3 {
		t.Fatalf("rows: %d", len(rows))
	}
	if rows[0].Code != "builder-a" || rows[0].Posts != 1 || rows[0].Takes != 0 || rows[0].Dones != 0 {
		t.Fatalf("builder-a: %+v", rows[0])
	}
	if rows[1].Code != "reviewer-b" || rows[1].Posts != 1 || rows[1].Takes != 1 || rows[1].Dones != 0 || rows[1].Bounces != 0 {
		t.Fatalf("reviewer-b: %+v", rows[1])
	}
	if rows[2].Code != "runner-c" || rows[2].Posts != 0 || rows[2].Takes != 1 || rows[2].Dones != 1 {
		t.Fatalf("runner-c: %+v", rows[2])
	}
}

func TestStatusNames(t *testing.T) {
	names := map[Status]string{Open: "Open", Active: "Active", Done: "Done", Cancelled: "Cancelled", Status(9): "Unknown"}
	for s, want := range names {
		if got := s.String(); got != want {
			t.Errorf("%d: got %q, want %q", int(s), got, want)
		}
	}
}

// same reports whether two boards hold the same records and tallies.
func same(x, y *Board) bool {
	if len(x.Records) != len(y.Records) || x.NextID != y.NextID {
		return false
	}
	for i := range x.Records {
		if x.Records[i] != y.Records[i] {
			return false
		}
	}
	for i := range x.Count {
		if x.Count[i] != y.Count[i] {
			return false
		}
	}
	return true
}

func TestRefusedCallChangesNothing(t *testing.T) {
	b := ready()
	b.Post(1, "job-1", digestA, 10, 20)
	b.Post(1, "job-2", digestA, 10, 20)
	b.Post(1, "job-3", digestA, 10, 20)
	b.Accept(2, 1, 30) // lease 31 to 40
	b.Accept(2, 2, 60) // lease 61 to 70
	b.Cancel(1, 3, 25)
	b.Done(2, 3, digestB, 26)
	before := &Board{NextID: b.NextID, Records: append([]Record(nil), b.Records...), Count: append([]Tally(nil), b.Count...)}
	for height := int64(45); height <= 65; height++ {
		refused := []func(){
			func() { b.Cancel(2, 1, height) },                  // not the poster
			func() { b.Cancel(1, 2, height) },                  // held under a live lease
			func() { b.Cancel(1, 3, height) },                  // finished
			func() { b.Release(3, 1, height) },                 // not the taker
			func() { b.Release(2, 1, height) },                 // lease over
			func() { b.Done(2, 1, digestC, height) },           // lease over
			func() { b.Done(3, 2, digestC, height) },           // not the taker
			func() { b.Done(2, 2, "not a digest", height) },    // bad digest
			func() { b.Accept(1, 1, height) },                  // the poster
			func() { b.Accept(9, 1, height) },                  // unknown seat
			func() { b.Accept(3, 99, height) },                 // unknown record
			func() { b.Post(9, "job-x", digestA, 10, height) }, // unknown seat
			func() { b.Post(1, "Bad Ref", digestA, 10, height) },
		}
		for i, call := range refused {
			call()
			if !same(before, b) {
				t.Fatalf("refused call %d at height %d changed the board:\nbefore %+v\nafter  %+v", i, height, before.Records, b.Records)
			}
		}
	}
}

func TestAcceptIsFirstComeFirstServed(t *testing.T) {
	b := ready()
	b.Post(1, "job-1", digestA, 10, 20)
	if rec, err := b.Accept(2, 1, 30); err != nil || rec.Taker != 2 {
		t.Fatalf("first take: %v %v", rec, err)
	}
	// The same height, another seat: the record is already held.
	if _, err := b.Accept(3, 1, 30); err != ErrNotOpen {
		t.Fatalf("second take at the same height: %v", err)
	}
	if rec, _ := b.Get(1); rec.Taker != 2 || rec.Accepted != 30 {
		t.Fatalf("the first take stands: %+v", rec)
	}
	if b.Count[2].Takes != 0 {
		t.Fatalf("a refused take is not counted: %+v", b.Count[2])
	}
}

func TestTakerCanRetakeAfterItsLeaseEnded(t *testing.T) {
	b := ready()
	b.Post(1, "job-1", digestA, 10, 20)
	b.Accept(2, 1, 30)
	// The lease ended at 40. The same seat may take the record again.
	rec, err := b.Accept(2, 1, 50)
	if err != nil || rec.Taker != 2 || rec.LeaseUntil != 60 || rec.Bounces != 1 {
		t.Fatalf("retake: %v %v", rec, err)
	}
	if b.Count[1].Takes != 2 || b.Count[1].Bounces != 1 {
		t.Fatalf("tally: %+v", b.Count[1])
	}
}

func TestPosterCanWithdrawARecordWhoseLeaseEnded(t *testing.T) {
	b := ready()
	b.Post(1, "job-1", digestA, 10, 20)
	b.Accept(2, 1, 30)
	// Inside the lease the poster cannot withdraw it.
	if _, err := b.Cancel(1, 1, 35); err != ErrNotOpen {
		t.Fatalf("cancel inside the lease: %v", err)
	}
	rec, err := b.Cancel(1, 1, 41)
	if err != nil || rec.Status != Cancelled || rec.Bounces != 1 || rec.Taker != 0 {
		t.Fatalf("cancel after the lease: %v %v", rec, err)
	}
	// The bounce is the taker's, the withdrawal the poster's.
	if b.Count[1].Bounces != 1 || b.Count[0].Cancels != 1 {
		t.Fatalf("tallies: poster %+v taker %+v", b.Count[0], b.Count[1])
	}
}

func TestRefAndCodeAdmitOnlyTheirCharacters(t *testing.T) {
	// Every byte, in the middle of a reference and of a seat code: only
	// the characters of each set go through. That is what keeps a
	// reference from carrying markdown or a line break into a page.
	for c := 0; c < 256; c++ {
		ch := string(rune(c))
		b := ready()
		_, refErr := b.Post(1, "a"+ch+"b", digestA, 10, 20)
		wantRef := (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '.' || c == '-' || c == '_' || c == ':'
		if (refErr == nil) != wantRef {
			t.Errorf("byte %d in a reference: accepted %v", c, refErr == nil)
		}
		b = &Board{}
		_, codeErr := b.Register("a"+ch+"c", 10)
		wantCode := (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '-'
		if (codeErr == nil) != wantCode {
			t.Errorf("byte %d in a seat code: accepted %v", c, codeErr == nil)
		}
	}
	// The first character is narrower still: a letter or a digit.
	b := ready()
	if _, err := b.Post(1, ".job", digestA, 10, 20); err != ErrBadRef {
		t.Errorf("a reference must start with a letter or digit: %v", err)
	}
	if _, err := (&Board{}).Register("-abc", 10); err != ErrBadCode {
		t.Errorf("a seat code must start with a letter or digit: %v", err)
	}
}

func TestLeaseCannotOverflow(t *testing.T) {
	b := ready()
	for _, lease := range []int64{-1, 0, 1000001, 1 << 62, (1<<63 - 1)} {
		if _, err := b.Post(1, "job-1", digestA, lease, 20); err != ErrBadLease {
			t.Errorf("lease %d: got %v", lease, err)
		}
	}
	if b.NextID != 0 {
		t.Fatalf("a refused post must not change the board: %d", b.NextID)
	}
	b.Post(1, "job-1", digestA, 1000000, (1 << 62))
	if rec, err := b.Accept(2, 1, (1 << 62)); err != nil || rec.LeaseUntil != (1<<62)+1000000 {
		t.Fatalf("a long lease near a high height must not overflow: %v %v", rec, err)
	}
}
