package api_test

import (
	"context"
	"os"
	"reflect"
	"testing"

	"foodpos/backend/internal/store"
)

func refundAllocations(t *testing.T, body map[string]any) map[string]int64 {
	t.Helper()
	refund, _ := body["refund"].(map[string]any)
	allocations, ok := refund["allocations"].([]any)
	if !ok {
		t.Fatalf("refund lacks allocations: %v", body)
	}
	out := map[string]int64{}
	for _, raw := range allocations {
		leg := raw.(map[string]any)
		out[leg["method"].(string)] += num(leg["amount_paise"])
	}
	return out
}

func TestOriginalSplitRefundAllocatesNetTenders(t *testing.T) {
	f := newFixture(t)
	c := f.cashier(t)
	shiftID := f.openShift(t, c)
	id := f.orderWithItem(t, c, 1)
	path := "/api/v1/orders/" + id
	paid := f.must(t, 200, c, "POST", path+"/pay", map[string]any{
		"method": "cash", // legacy clients sent the first method here
		"splits": []map[string]any{
			{"method": "cash", "amount_paise": 5000},
			{"method": "upi", "amount_paise": 5000},
			{"method": "card", "amount_paise": 3000},
		},
	})
	if paid["payment_method"] != "split" || num(paid["change_paise"]) != 3000 {
		t.Fatalf("split payment did not post net of change: %v", paid)
	}
	f.must(t, 200, c, "POST", "/api/v1/shifts/current/close", map[string]any{
		"shift_id": shiftID, "counted_paise": 102000,
	})
	full := map[string]any{"is_full_refund": true, "mode": "original", "manager_pin": "9999"}
	if code, body := f.call(c, "POST", path+"/refund", full, ""); code != 409 || errCode(body) != "shift_required" {
		t.Fatalf("mixed refund without shift: %d %v", code, body)
	}
	if got := num(f.must(t, 200, c, "GET", path, nil)["refunded_paise"]); got != 0 {
		t.Fatalf("refund partially persisted without a shift: %d", got)
	}
	f.openShift(t, c)
	partial := map[string]any{"amount_paise": 3333, "mode": "original", "manager_pin": "9999"}
	for range 2 {
		code, body := f.call(c, "POST", path+"/refund", partial, "split-partial-"+id)
		want := map[string]int64{"cash": 667, "upi": 1666, "card": 1000}
		if code != 200 || !reflect.DeepEqual(refundAllocations(t, body), want) {
			t.Fatalf("partial refund: %d %v; want %v", code, body, want)
		}
	}
	// Two contenders cannot both consume the same balances.
	type result struct {
		code int
		body map[string]any
	}
	results := make(chan result, 2)
	for range 2 {
		go func() {
			code, body := f.call(c, "POST", path+"/refund", full, "")
			results <- result{code, body}
		}()
	}
	succeeded := 0
	for range 2 {
		res := <-results
		switch res.code {
		case 200:
			succeeded++
			want := map[string]int64{"cash": 1333, "upi": 3334, "card": 2000}
			if !reflect.DeepEqual(refundAllocations(t, res.body), want) || res.body["order"].(map[string]any)["status"] != "refunded" {
				t.Fatalf("full remaining refund: %v; want %v", res.body, want)
			}
		case 409:
		default:
			t.Fatalf("concurrent refund: %d %v", res.code, res.body)
		}
	}
	if succeeded != 1 {
		t.Fatalf("concurrent refunds succeeded %d times", succeeded)
	}
	sh := f.shift(t, c)
	shift, err := f.e.st.GetCurrentShift(context.Background(), f.outlet)
	if err != nil || shift == nil || shift.ExpectedCash() != 98000 ||
		num(sh["refunds_cash_paise"]) != 2000 || num(sh["refunds_digital_paise"]) != 8000 {
		t.Fatalf("shift should lose only the original net cash: %v", sh)
	}
}

func TestLegacyRefundBackfillPreservesDrawerAndRemainingTenders(t *testing.T) {
	f := newFixture(t)
	c := f.cashier(t)
	shiftID := f.openShift(t, c)
	id := f.orderWithItem(t, c, 1)
	path := "/api/v1/orders/" + id
	f.must(t, 200, c, "POST", path+"/pay", map[string]any{
		"splits": []map[string]any{
			{"method": "cash", "amount_paise": 4000},
			{"method": "upi", "amount_paise": 6000},
		},
	})
	oldID := store.NewID("rf")
	// Old code recorded an Original split refund entirely in digital.
	for _, q := range []struct {
		sql  string
		args []any
	}{
		{`INSERT INTO refunds (id, outlet_id, order_id, amount_paise, mode, ts, shift_id)
			VALUES (?, ?, ?, 2500, 'original', ?, ?)`, []any{oldID, f.outlet, id, store.TimeStr(store.Now()), shiftID}},
		{`UPDATE orders SET refunded_paise = 2500 WHERE id = ?`, []any{id}},
		{`UPDATE shifts SET refunds_digital = 2500 WHERE id = ?`, []any{shiftID}},
	} {
		if _, err := f.e.st.DB.Exec(q.sql, q.args...); err != nil {
			t.Fatal(err)
		}
	}
	migration, err := os.ReadFile("../db/migrations/023_refund_allocations.sql")
	if err != nil {
		t.Fatal(err)
	}
	if _, err := f.e.st.DB.Exec(string(migration)); err != nil {
		t.Fatal(err)
	}
	var source, method string
	var amount int64
	if err := f.e.st.DB.QueryRow(`SELECT source_method, method, amount_paise FROM refund_allocations WHERE refund_id = ?`, oldID).
		Scan(&source, &method, &amount); err != nil || source != "legacy" || method != "digital" || amount != 2500 {
		t.Fatalf("historical payout was not preserved: %s %s %d, %v", source, method, amount, err)
	}
	// Explicit UPI may refund across original tender boundaries, but its
	// principal must be removed before the next Original refund.
	override := f.must(t, 200, c, "POST", path+"/refund",
		map[string]any{"amount_paise": 4000, "mode": "upi", "manager_pin": "9999"})
	if got := refundAllocations(t, override); !reflect.DeepEqual(got, map[string]int64{"upi": 4000}) {
		t.Fatalf("override payout = %v", got)
	}
	got := f.must(t, 200, c, "POST", path+"/refund",
		map[string]any{"is_full_refund": true, "mode": "original", "manager_pin": "9999"})
	if alloc := refundAllocations(t, got); !reflect.DeepEqual(alloc, map[string]int64{"cash": 3500}) {
		t.Fatalf("post-backfill refund = %v, want 3500 remaining cash", alloc)
	}
	sh := f.shift(t, c)
	shift, err := f.e.st.GetCurrentShift(context.Background(), f.outlet)
	if err != nil || shift == nil || shift.ExpectedCash() != 100500 ||
		num(sh["refunds_cash_paise"]) != 3500 || num(sh["refunds_digital_paise"]) != 6500 {
		t.Fatalf("cash/digital refunds did not reconcile: %v", sh)
	}
}
