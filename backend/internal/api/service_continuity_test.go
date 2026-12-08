package api_test

import (
	"context"
	"testing"
)

func TestDineInCheckoutRequiresAllLiveLinesSent(t *testing.T) {
	f := newFixture(t)
	cashier := f.cashier(t)
	f.openShift(t, cashier)
	order := f.must(t, 201, cashier, "POST", "/api/v1/orders", map[string]any{
		"type": "dine_in", "table_id": f.table,
	})
	path := "/api/v1/orders/" + order["id"].(string)
	add := func() {
		f.must(t, 201, cashier, "POST", path+"/items", map[string]any{
			"menu_item_id": f.item, "quantity": 1,
		})
	}
	payment := map[string]any{"method": "upi"}
	assertBlocked := func() {
		t.Helper()
		if code, body := f.call(cashier, "POST", path+"/pay", payment, ""); code != 409 || errCode(body) != "kot_required" {
			t.Fatalf("unsent dine-in checkout = %d %v, want 409 kot_required", code, body)
		}
	}
	add()
	assertBlocked()
	f.must(t, 201, cashier, "POST", path+"/kot", nil)
	add()
	assertBlocked()
	f.must(t, 201, cashier, "POST", path+"/kot", nil)
	f.must(t, 200, cashier, "POST", path+"/pay", payment)
}

func TestCounterCanCheckOutWithoutDispatchButDeliveryCannot(t *testing.T) {
	f := newFixture(t)
	cashier := f.cashier(t)
	f.openShift(t, cashier)
	takeaway := f.orderWithItem(t, cashier, 1)
	f.must(t, 200, cashier, "POST", "/api/v1/orders/"+takeaway+"/pay", map[string]any{"method": "upi"})
	delivery := f.must(t, 201, cashier, "POST", "/api/v1/orders", map[string]any{
		"type": "delivery", "customer_phone": "9876543210", "delivery_address": "10 Example Street, Pune",
	})
	path := "/api/v1/orders/" + delivery["id"].(string)
	f.must(t, 201, cashier, "POST", path+"/items", map[string]any{"menu_item_id": f.item, "quantity": 1})
	if code, body := f.call(cashier, "POST", path+"/pay", map[string]any{"method": "upi"}, ""); code != 409 || errCode(body) != "kot_required" {
		t.Fatalf("unsent delivery checkout = %d %v, want 409 kot_required", code, body)
	}
}

func TestExpiredOutletCanFinishServiceButCannotStartNewWork(t *testing.T) {
	f := newFixture(t)
	cashier := f.cashier(t)
	waiter := f.login(t, f.waiterA, fxPIN)
	shiftID := f.openShift(t, cashier)
	path := "/api/v1/orders/" + f.orderWithItem(t, waiter, 1)

	if _, err := f.e.st.DB.Exec(`UPDATE org_subscriptions SET status = 'expired' WHERE org_id = 'org-01'`); err != nil {
		t.Fatal(err)
	}
	if err := f.e.st.SetOrgStatus(context.Background(), "org-01", "expired"); err != nil {
		t.Fatal(err)
	}

	f.must(t, 402, cashier, "POST", "/api/v1/orders", map[string]any{"type": "takeaway"})
	f.must(t, 402, cashier, "POST", "/api/v1/shifts/open", map[string]any{"opening_paise": 0})
	f.must(t, 402, waiter, "POST", path+"/items", map[string]any{"menu_item_id": f.item, "quantity": 1})
	ticketStatus, ticket := f.call(waiter, "POST", path+"/kot/submit", nil, "intent-v1-00000000000000000000000000000001")
	if ticketStatus != 201 {
		t.Fatalf("KOT during wind-down: %d %v", ticketStatus, ticket)
	}
	f.must(t, 200, cashier, "PATCH", "/api/v1/kots/"+ticket["id"].(string), map[string]any{"status": "preparing"})
	f.must(t, 403, waiter, "POST", path+"/pay", map[string]any{"method": "upi"})
	const paymentKey = "intent-v1-00000000000000000000000000000002"
	if code, body := f.call(cashier, "POST", path+"/pay/submit", map[string]any{"method": "upi"}, paymentKey); code != 200 {
		t.Fatalf("payment during wind-down: %d %v", code, body)
	}
	if code, body := f.call(cashier, "POST", path+"/pay/resolve", nil, paymentKey); code != 200 || body["status"] != "applied" {
		t.Fatalf("payment recovery during wind-down: %d %v", code, body)
	}
	f.must(t, 200, cashier, "POST", "/api/v1/shifts/current/close", map[string]any{
		"shift_id": shiftID, "counted_paise": 100000,
	})
	f.must(t, 200, cashier, "GET", "/api/v1/reports/shift/"+shiftID+"/zreport", nil)

	if err := f.e.st.SuspendOrg(context.Background(), "org-01", "test", "administrative hold"); err != nil {
		t.Fatal(err)
	}
	f.must(t, 402, cashier, "PATCH", "/api/v1/kots/"+ticket["id"].(string), map[string]any{"status": "ready"})
	f.must(t, 402, cashier, "POST", path+"/pay", map[string]any{"method": "upi"})
}

func TestSoldOutDishCannotIncreaseAnExistingOrderLine(t *testing.T) {
	f := newFixture(t)
	cashier := f.cashier(t)
	path := "/api/v1/orders/" + f.orderWithItem(t, cashier, 2)
	order := f.must(t, 200, cashier, "GET", path, nil)
	line := order["items"].([]any)[0].(map[string]any)
	itemPath := path + "/items/" + line["id"].(string)
	if _, err := f.e.st.DB.Exec(`UPDATE menu_items SET is_available = 0 WHERE id = ?`, f.item); err != nil {
		t.Fatal(err)
	}
	if code, body := f.call(cashier, "PATCH", itemPath, map[string]any{"quantity": 3}, ""); code != 409 || errCode(body) != "item_unavailable" {
		t.Fatalf("increase sold-out line = %d %v, want 409 item_unavailable", code, body)
	}
	f.must(t, 200, cashier, "PATCH", itemPath, map[string]any{"quantity": 1})
}
