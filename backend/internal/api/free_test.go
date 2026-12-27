package api_test

import (
	"context"
	"testing"
	"time"

	"foodpos/backend/internal/free"
	"foodpos/backend/internal/models"
)

// FOODPOS_FREE_UNTIL: an expired organization works again, a suspended one does not,
// nobody can pay, and the daily job leaves ended trials alone.
func TestFreeOffer(t *testing.T) {
	hits := map[string]string{}
	e, _ := newRenewEnv(t, &hits)
	registerOwner(t, e, "free-offer@test")
	owner := e.token
	orgID := subOrgIDForToken(t, e)
	ctx := context.Background()
	past := time.Now().AddDate(0, 0, -20)
	sub, err := e.st.GetSubscription(ctx, orgID)
	if err != nil {
		t.Fatal(err)
	}
	sub.Status, sub.TrialEndsAt = models.SubExpired, &past
	if err := e.st.UpsertSubscription(ctx, sub); err != nil {
		t.Fatal(err)
	}
	if err := e.st.SetOrgStatus(ctx, orgID, models.OrgExpired); err != nil {
		t.Fatal(err)
	}
	allowed := func(want bool, when string) {
		t.Helper()
		if ok, err := e.st.EntitlementOK(ctx, orgID); err != nil || ok != want {
			t.Fatalf("%s: ok=%v err=%v", when, ok, err)
		}
	}
	allowed(false, "before the offer")

	e.st.Free, _ = free.Parse("open")
	allowed(true, "during the offer")
	e.token = owner
	if code, me := e.do(t, "GET", "/api/v1/saas/org", nil, true); code != 200 || me["free_now"] != true || me["free_until"] != nil {
		t.Fatalf("dashboard: %d %v %v", code, me["free_now"], me["free_until"])
	}
	ent, err := e.st.GetEntitlement(ctx, orgID)
	if err != nil || ent.Status != models.SubActive || ent.ValidUntil.Before(time.Now().AddDate(0, 0, 30)) {
		t.Fatalf("offer entitlement: %+v %v", ent, err)
	}
	for _, p := range []string{"razorpay", "manual-order"} {
		e.token = owner
		if code, body := e.do(t, "POST", "/api/v1/saas/subscription/"+p, nil, true); code != 409 {
			t.Fatalf("%s during the offer: %d %v", p, code, body)
		}
	}
	if len(hits) != 0 {
		t.Fatalf("the gateway was called: %v", hits)
	}
	sub.Status = models.SubTrial
	_ = e.st.UpsertSubscription(ctx, sub)
	if n, _, _, err := e.st.ApplyDueTransitions(ctx, time.Now()); err != nil || n != 0 {
		t.Fatalf("daily job expired %d, err %v", n, err)
	}

	end := time.Now().AddDate(0, 0, 10)
	e.st.Free, _ = free.Parse(end.Format("2006-01-02"))
	if ent, _ := e.st.GetEntitlement(ctx, orgID); ent.ValidUntil.After(end.AddDate(0, 0, 9)) {
		t.Fatalf("offline access runs past the offer: %v", ent.ValidUntil)
	}
	if err := e.st.SetOrgStatus(ctx, orgID, models.OrgSuspended); err != nil {
		t.Fatal(err)
	}
	allowed(false, "suspended during the offer")
	_ = e.st.SetOrgStatus(ctx, orgID, models.OrgTrial)
	e.st.Free, _ = free.Parse("2026-01-01")
	allowed(false, "after the offer")
}

func TestFreeOfferAppStatus(t *testing.T) {
	hits := map[string]string{}
	e, _ := newRenewEnv(t, &hits)
	registerAndStaffLogin(t, e, "free-status@test")
	e.st.Free, _ = free.Parse("open")
	code, b := e.do(t, "GET", "/api/v1/saas/subscription/status", nil, true)
	if code != 200 || b["status"] != "active" || b["plan_name"] != "Free now" || b["price_paise"] != 0.0 || b["trial_days_left"] != 0.0 || b["trial_ends_at"] != nil {
		t.Fatalf("open offer: %d %v", code, b)
	}
	e.st.Free, _ = free.Parse(time.Now().AddDate(0, 0, 30).Format("2006-01-02"))
	if _, b = e.do(t, "GET", "/api/v1/saas/subscription/status", nil, true); b["status"] != "trial" || b["trial_days_left"].(float64) < 30 {
		t.Fatalf("dated offer: %v", b)
	}
}
