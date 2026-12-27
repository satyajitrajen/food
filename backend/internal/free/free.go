// Package free holds the offer period in which the app costs nothing.
//
// FREE_UNTIL sets it: empty means no offer, "open" means free with no end date, and a
// date (2027-03-31) means free through the end of that day in India. To end an open
// offer, set a date at least 30 days ahead: apps then count down to it.
package free

import (
	"fmt"
	"strings"
	"time"
)

// Message is shown when someone tries to pay during the offer.
const Message = "This app is free right now. No payment is needed."

var ist = time.FixedZone("IST", 5*3600+1800)

// Period is the offer. The zero value is no offer.
type Period struct {
	open bool
	end  time.Time
}

// Parse reads FREE_UNTIL.
func Parse(v string) (Period, error) {
	v = strings.TrimSpace(v)
	switch strings.ToLower(v) {
	case "":
		return Period{}, nil
	case "open":
		return Period{open: true}, nil
	}
	d, err := time.ParseInLocation("2006-01-02", v, ist)
	if err != nil {
		return Period{}, fmt.Errorf(`FREE_UNTIL must be empty, "open" or a date like 2027-03-31, not %q`, v)
	}
	return Period{end: d.AddDate(0, 0, 1)}, nil
}

// On reports whether the app is free at t.
func (p Period) On(t time.Time) bool { return p.open || t.Before(p.end) }

// End is when a dated offer stops, or nil while no end is set.
func (p Period) End() *time.Time {
	if p.open || p.end.IsZero() {
		return nil
	}
	e := p.end
	return &e
}
