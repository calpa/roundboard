package roundboard

import (
	"strings"
	"testing"

	core "gno.land/p/g1fk9xu66qv7pu0v4sfcj96raa82g5nw5jcs2sxl/roundboard/core"
)

const (
	alice = "g1jg8mtutu9khhfwc4nxmuhcpftf0pajdhfvsqf5"
	bob   = "g1cxqycg8mntks7w8f9p2t9c4x6m6j7s5xq3xv5m7"
	carol = "g1cxqycg8mntks7w8f9p2t9c4x6m6j7s5xq3xv5m8"
	digA  = "1111111111111111111111111111111111111111111111111111111111111111"
	digB  = "2222222222222222222222222222222222222222222222222222222222222222"
	// base is where the realm's pages live on the web.
	base = "/r/g1fk9xu66qv7pu0v4sfcj96raa82g5nw5jcs2sxl/roundboard"
)

// reset empties the board. Package state outlives one test, so every test
// starts from an empty board.
func reset() {
	board = core.Board{}
	seatOf = make(map[string]int64)
	trail = make(map[int64][]Event)
}

// refusal runs call and returns the panic it raised with, or "" when the
// call went through. A panic raised inside a crossing function crosses a
// realm boundary on its way out, which a plain recover does not catch;
// revive does.
func refusal(call func()) string {
	r := revive(call)
	if r == nil {
		return ""
	}
	if s, ok := r.(string); ok {
		return s
	}
	return "not a string"
}

// twoSeats registers builder-a for alice and reviewer-b for bob, and
// leaves alice as the signer.
func twoSeats(cur realm) {
	testing.SetOriginCaller(address(alice))
	Register(cross(cur), "builder-a")
	testing.SetOriginCaller(address(bob))
	Register(cross(cur), "reviewer-b")
	testing.SetOriginCaller(address(alice))
}

func TestRegister(cur realm, t *testing.T) {
	reset()
	testing.SetOriginCaller(address(alice))
	if id := Register(cross(cur), "builder-a"); id != 1 {
		t.Fatalf("first seat id: %d", id)
	}
	if SeatOf(address(alice)) != "builder-a" {
		t.Fatalf("SeatOf: %q", SeatOf(address(alice)))
	}
	testing.SetOriginCaller(address(bob))
	if r := refusal(func() { Register(cross(cur), "builder-a") }); r == "" {
		t.Fatal("a used code must be refused")
	}
	if id := Register(cross(cur), "reviewer-b"); id != 2 {
		t.Fatalf("second seat id: %d", id)
	}
	testing.SetOriginCaller(address(alice))
	if r := refusal(func() { Register(cross(cur), "third-c") }); !strings.Contains(r, "already holds seat 1") {
		t.Fatalf("a second seat for one account: %q", r)
	}
	if r := refusal(func() { Register(cross(cur), "Bad Code") }); r == "" {
		t.Fatal("a bad code must be refused")
	}
}

func TestFlow(cur realm, t *testing.T) {
	reset()
	twoSeats(cur)
	if id := Post(cross(cur), "job-1", digA, 0); id != 1 {
		t.Fatalf("post: %d", id)
	}
	if rec, ok := Record(1); !ok || rec.Lease != DefaultLease {
		t.Fatalf("a zero lease means the default: %+v %v", rec, ok)
	}
	// The poster cannot take its own record.
	if r := refusal(func() { Accept(cross(cur), 1) }); !strings.Contains(r, "cannot take its own") {
		t.Fatalf("the poster taking its own record: %q", r)
	}

	testing.SetOriginCaller(address(bob))
	Accept(cross(cur), 1)
	if rec, _ := Record(1); rec.Status != core.Active || rec.Taker != 2 {
		t.Fatalf("accept: %+v", rec)
	}
	Done(cross(cur), 1, digB)
	if rec, _ := Record(1); rec.Status != core.Done || rec.Result != digB {
		t.Fatalf("done: %+v", rec)
	}

	events := Events(1)
	if len(events) != 3 || events[0].What != "posted" || events[1].Seat != "reviewer-b" || events[2].What != "finished" {
		t.Fatalf("events: %+v", events)
	}
	if events[0].Actor != alice || events[2].Actor != bob {
		t.Fatalf("actors: %q %q", events[0].Actor, events[2].Actor)
	}
	// Changing the copy must not change what the realm keeps.
	events[0].What = "changed"
	if Events(1)[0].What != "posted" {
		t.Fatal("Events leaked the realm's storage")
	}
}

func TestRecordOfUnknownId(cur realm, t *testing.T) {
	reset()
	if rec, ok := Record(999); ok || rec.ID != 0 {
		t.Fatalf("an unknown record must say so: %+v %v", rec, ok)
	}
	if events := Events(999); len(events) != 0 {
		t.Fatalf("an unknown record has no events: %+v", events)
	}
}

func TestReleaseAndCancel(cur realm, t *testing.T) {
	reset()
	twoSeats(cur)
	Post(cross(cur), "job-1", digA, 50)
	Post(cross(cur), "job-2", digA, 50)

	testing.SetOriginCaller(address(bob))
	Accept(cross(cur), 1)
	// Only the taker releases.
	testing.SetOriginCaller(address(alice))
	if r := refusal(func() { Release(cross(cur), 1) }); !strings.Contains(r, "another seat") {
		t.Fatalf("release by another seat: %q", r)
	}
	testing.SetOriginCaller(address(bob))
	Release(cross(cur), 1)
	if rec, _ := Record(1); rec.Status != core.Open || rec.Taker != 0 || rec.Bounces != 0 {
		t.Fatalf("release: %+v", rec)
	}
	// Back in the queue, the record's page no longer names a taker but
	// still says when it was last taken, and the board lists it as open.
	md := Render("h/1")
	if strings.Contains(md, "| Taker |") || !strings.Contains(md, "| Last taken |") {
		t.Errorf("record page after a release:\n%s", md)
	}
	if md = Render(""); !strings.Contains(md, "2 open · 0 active") || !strings.Contains(md, "| job-1 |") {
		t.Errorf("the board does not list a released record as open:\n%s", md)
	}
	// Only the poster withdraws.
	if r := refusal(func() { Cancel(cross(cur), 2) }); !strings.Contains(r, "another seat") {
		t.Fatalf("withdraw by another seat: %q", r)
	}
	testing.SetOriginCaller(address(alice))
	Cancel(cross(cur), 2)
	if rec, _ := Record(2); rec.Status != core.Cancelled {
		t.Fatalf("cancel: %+v", rec)
	}
	// Record 1 is back in the queue after the release, so the poster can
	// still withdraw it.
	Cancel(cross(cur), 1)
	if rec, _ := Record(1); rec.Status != core.Cancelled {
		t.Fatalf("cancel after a release: %+v", rec)
	}
	testing.SetOriginCaller(address(carol))
	if Sweep(cross(cur)) != 0 {
		t.Fatal("nothing to sweep")
	}
}

func TestAccountWithoutASeat(cur realm, t *testing.T) {
	reset()
	twoSeats(cur)
	Post(cross(cur), "job-1", digA, 10)
	testing.SetOriginCaller(address(carol))
	for name, call := range map[string]func(){
		"Post":    func() { Post(cross(cur), "job-1", digA, 10) },
		"Accept":  func() { Accept(cross(cur), 1) },
		"Release": func() { Release(cross(cur), 1) },
		"Done":    func() { Done(cross(cur), 1, digB) },
		"Cancel":  func() { Cancel(cross(cur), 1) },
	} {
		if r := refusal(call); !strings.Contains(r, "holds no seat; call Register first") {
			t.Errorf("%s by an account without a seat: %q", name, r)
		}
	}
	if SeatOf(address(carol)) != "" {
		t.Fatal("an account without a seat has no code")
	}
	if Sweep(cross(cur)) != 0 {
		t.Fatal("Sweep needs no seat and finds nothing to do")
	}
}

func TestCallFromARealmIsRefused(cur realm, t *testing.T) {
	reset()
	// No origin caller is set, so the realm sees its caller as a package,
	// not an account: that is what a call from another realm looks like.
	for name, call := range map[string]func(){
		"Register": func() { Register(cross(cur), "builder-a") },
		"Post":     func() { Post(cross(cur), "job-1", digA, 10) },
		"Accept":   func() { Accept(cross(cur), 1) },
		"Release":  func() { Release(cross(cur), 1) },
		"Done":     func() { Done(cross(cur), 1, digB) },
		"Cancel":   func() { Cancel(cross(cur), 1) },
		"Sweep":    func() { Sweep(cross(cur)) },
	} {
		if r := refusal(call); !strings.Contains(r, "only an account can call this") {
			t.Errorf("%s from a realm: %q", name, r)
		}
	}
	if st := board.Stats(0); st.Seats != 0 {
		t.Fatalf("a call from a realm must register nothing: %+v", st)
	}
}

func TestPagesDoNotEchoThePageName(cur realm, t *testing.T) {
	reset()
	// A crafted address must not be able to put a link or an image on the
	// realm's own page: nothing the visitor typed is ever printed back.
	attacks := []string{
		"h/[click](https://evil.example)",
		"![img](https://evil.example/i.png)",
		"h/-1", "h/+5", "h/", "h/007x", "h/9999999999999999999", "h/9223372036854775808",
		"page/1", "page/x", "page/0", "page/-2", "page/1000000001", "page/99999999999999999",
		"seats/../../etc", "<script>alert(1)</script>", "a\nb",
	}
	for _, path := range attacks {
		md := Render(path)
		if strings.Contains(md, "evil.example") || strings.Contains(md, "<script>") || strings.Contains(md, "](") && strings.Contains(md, "https://evil") {
			t.Errorf("page %q echoes what it was given:\n%s", path, md)
		}
		if strings.Contains(md, "\nalert") {
			t.Errorf("page %q echoes a line break it was given:\n%s", path, md)
		}
	}
	for _, want := range []string{"No such record", "No such page"} {
		if !strings.Contains(Render("h/-1"), want) && !strings.Contains(Render("nope"), want) {
			t.Errorf("an unknown page says so with %q", want)
		}
	}
	// A record's page is h/ and its number, leading zeros and all.
	twoSeats(cur)
	Post(cross(cur), "job-1", digA, 50)
	for _, path := range []string{"h/1", "h/01", "h/0001"} {
		if md := Render(path); !strings.Contains(md, "job-1") {
			t.Errorf("page %q is the record's page:\n%s", path, md)
		}
	}
}

func TestBoardPages(cur realm, t *testing.T) {
	reset()
	// Nothing is echoed back and there is one page.
	md := Render("")
	for _, want := range []string{"0 seats · 0 records", "Nothing is waiting", "Nobody is working", "[Seats](" + base + ":seats)"} {
		if !strings.Contains(md, want) {
			t.Errorf("empty board lacks %q:\n%s", want, md)
		}
	}
	if strings.Contains(md, "Older records") {
		t.Errorf("an empty board has no second page:\n%s", md)
	}

	// Twenty-five open records: the oldest is on page 2, and the first
	// page says so.
	twoSeats(cur)
	for i := 1; i <= 25; i++ {
		Post(cross(cur), "job-x", digA, 50)
	}
	if rec, _ := Record(25); rec.ID != 25 {
		t.Fatalf("ids: %+v", rec)
	}
	md = Render("")
	if strings.Count(md, "| [") != core.DefaultLimit {
		t.Errorf("the first page holds %d records, not %d:\n%s", strings.Count(md, "| ["), core.DefaultLimit, md)
	}
	// The first page holds the newest twenty, records 6 to 25.
	if !strings.Contains(md, "| [#25](") || !strings.Contains(md, "| [#6](") || strings.Contains(md, "| [#5](") {
		t.Errorf("the first page holds the newest twenty:\n%s", md)
	}
	if !strings.Contains(md, "[Older records]("+base+":page/2)") {
		t.Errorf("the first page links to the second:\n%s", md)
	}
	if strings.Contains(md, "Newer records") {
		t.Errorf("the first page does not link to a newer one:\n%s", md)
	}
	md = Render("page/2")
	if !strings.Contains(md, "Page 2") || !strings.Contains(md, "[Newer records]("+base+")") {
		t.Errorf("the second page links back:\n%s", md)
	}
	// Page 2 holds the five oldest: records 1 to 5.
	if strings.Count(md, "| [#") != 5 || !strings.Contains(md, "| [#1](") || !strings.Contains(md, "| [#5](") || strings.Contains(md, "| [#6](") {
		t.Errorf("the second page holds exactly the five oldest:\n%s", md)
	}
	if strings.Contains(md, "Older records") {
		t.Errorf("there is no third page:\n%s", md)
	}
	// The oldest record, waiting longest, is reachable in two clicks.
	if md = Render("h/1"); !strings.Contains(md, "job-x") {
		t.Errorf("the oldest record's page:\n%s", md)
	}
}

func TestThirdPage(cur realm, t *testing.T) {
	reset()
	twoSeats(cur)
	for i := 0; i < 45; i++ {
		Post(cross(cur), "job-x", digA, 50)
	}
	// Page 3 holds the five oldest records. It is not full, so it offers no
	// fourth page; its newer link goes to page 2, not to page 1.
	md := Render("page/3")
	if !strings.Contains(md, "Page 3") || strings.Count(md, "| [#") != 5 || !strings.Contains(md, "| [#1](") {
		t.Errorf("the third page holds the five oldest of 45:\n%s", md)
	}
	if strings.Contains(md, "Older records") {
		t.Errorf("a page that is not full offers no older records:\n%s", md)
	}
	if !strings.Contains(md, "[Newer records]("+base+":page/2)") {
		t.Errorf("the third page links to the second:\n%s", md)
	}
	if !strings.Contains(Render("page/2"), "[Older records]("+base+":page/3)") {
		t.Errorf("the second page links to the third\n")
	}
}

func TestPages(cur realm, t *testing.T) {
	reset()
	twoSeats(cur)
	Post(cross(cur), "job-42", digA, 50)
	testing.SetOriginCaller(address(bob))
	Accept(cross(cur), 1)

	md := Render("")
	for _, want := range []string{"2 seats · 1 records", "0 open · 1 active", "[#1](" + base + ":h/1)", "job-42", "reviewer-b", "builder-a"} {
		if !strings.Contains(md, want) {
			t.Errorf("board page lacks %q:\n%s", want, md)
		}
	}
	md = Render("h/1")
	for _, want := range []string{"# Record [#1](" + base + ":h/1) · Active", digA, "builder-a", "reviewer-b", "posted", "taken", alice, "until height 173", "[Back to the board](" + base + ")"} {
		if !strings.Contains(md, want) {
			t.Errorf("record page lacks %q:\n%s", want, md)
		}
	}
	md = Render("seats")
	for _, want := range []string{"| builder-a |", "| reviewer-b |"} {
		if !strings.Contains(md, want) {
			t.Errorf("seats page lacks %q:\n%s", want, md)
		}
	}
	for page, want := range map[string]string{"h/99": "No such record", "h/x": "No such record", "nope": "No such page", "page/1": "No such page", "help": "How to use Roundboard"} {
		if md := Render(page); !strings.Contains(md, want) {
			t.Errorf("page %q lacks %q", page, want)
		}
	}

	Done(cross(cur), 1, digB)
	md = Render("")
	for _, want := range []string{"0 open · 0 active · 1 done", "0 blocks on average", "| [#1](" + base + ":h/1) | job-42 | builder-a | reviewer-b |"} {
		if !strings.Contains(md, want) {
			t.Errorf("board page after Done lacks %q:\n%s", want, md)
		}
	}
}

func TestTrailKeepsEverything(cur realm, t *testing.T) {
	reset()
	twoSeats(cur)
	Post(cross(cur), "job-1", digA, 50)
	// Twenty-five rounds of take and give back: the trail keeps all fifty
	// steps, oldest first.
	for i := 0; i < 25; i++ {
		testing.SetOriginCaller(address(bob))
		Accept(cross(cur), 1)
		Release(cross(cur), 1)
	}
	events := Events(1)
	if len(events) != 51 {
		t.Fatalf("the trail keeps every step: %d", len(events))
	}
	for i, e := range events {
		if e.Height != 123 {
			t.Fatalf("step %d: %+v", i, e)
		}
		want := "taken"
		if i == 0 {
			want = "posted"
		} else if i%2 == 0 {
			want = "released"
		}
		if e.What != want {
			t.Fatalf("step %d is %q, want %q", i, e.What, want)
		}
	}
	if md := Render("h/1"); strings.Count(md, "| taken |") != 25 || strings.Count(md, "| released |") != 25 {
		t.Errorf("the record page shows every step:\n%s", md)
	}
}
