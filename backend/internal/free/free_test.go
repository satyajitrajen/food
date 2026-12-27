package free

import (
	"testing"
	"time"
)

func TestPeriod(t *testing.T) {
	now := time.Date(2027, 3, 31, 18, 0, 0, 0, time.UTC) // 23:30 on 31 March in India
	for v, want := range map[string]bool{"": false, "open": true, " OPEN ": true, "2027-03-31": true, "2027-03-30": false} {
		p, err := Parse(v)
		if err != nil || p.On(now) != want {
			t.Errorf("%q: on=%v err=%v, want %v", v, p.On(now), err, want)
		}
	}
	p, _ := Parse("2027-03-31")
	if p.On(now.Add(30 * time.Minute)) {
		t.Error("still free after midnight in India")
	}
	if p.End() == nil {
		t.Error("a dated offer needs an end")
	}
	if o, _ := Parse("open"); o.End() != nil {
		t.Error("an open offer has no end")
	}
	for _, bad := range []string{"yes", "31-03-2027", "2027-13-01"} {
		if _, err := Parse(bad); err == nil {
			t.Errorf("%q accepted", bad)
		}
	}
}
