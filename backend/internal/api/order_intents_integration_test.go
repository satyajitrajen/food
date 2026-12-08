package api_test

import (
	"bytes"
	"encoding/json"
	"fmt"
	"net/http"
	"testing"
)

func orderIntentRequest(t *testing.T, e *env, path, key string, payload any) (int, map[string]any) {
	t.Helper()
	var body bytes.Buffer
	if payload != nil {
		if err := json.NewEncoder(&body).Encode(payload); err != nil {
			t.Fatal(err)
		}
	}
	req, err := http.NewRequest(http.MethodPost, e.ts.URL+path+"?outlet_id=out-01", &body)
	if err != nil {
		t.Fatal(err)
	}
	req.Header.Set("Authorization", "Bearer "+e.token)
	req.Header.Set("Content-Type", "application/json")
	req.Header.Set("Idempotency-Key", key)
	resp, err := e.client.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	var out map[string]any
	if err := json.NewDecoder(resp.Body).Decode(&out); err != nil {
		t.Fatal(err)
	}
	return resp.StatusCode, out
}

func TestOrderIntentRecoversCommittedWritesAndFencesLateSubmissions(t *testing.T) {
	e := newEnv(t)
	e.login(t)
	code, order := e.do(t, "POST", "/api/v1/orders?outlet_id=out-01", map[string]any{
		"type": "takeaway",
	}, true)
	if code != 201 {
		t.Fatalf("create order: %d %v", code, order)
	}
	id := order["id"].(string)
	path := "/api/v1/orders/" + id
	code, order = e.do(t, "POST", path+"/items", map[string]any{
		"menu_item_id": "m-01", "quantity": 2,
	}, true)
	if code != 201 {
		t.Fatalf("add items: %d %v", code, order)
	}
	if code, shift := e.do(t, "POST", "/api/v1/shifts/open?outlet_id=out-01", map[string]any{
		"opening_paise": 0,
	}, true); code != 201 && code != 409 {
		t.Fatalf("open shift: %d %v", code, shift)
	}
	key := func(n int) string { return fmt.Sprintf("intent-v1-%032x", n) }
	req := func(kind, action string, n int, payload any) (int, map[string]any) {
		t.Helper()
		return orderIntentRequest(t, e, path+"/"+kind+"/"+action, key(n), payload)
	}
	expectStatus := func(kind string, n int, want string) map[string]any {
		t.Helper()
		code, got := req(kind, "resolve", n, nil)
		if code != 200 || got["status"] != want {
			t.Fatalf("resolve %s: %d %v; want %s", kind, code, got, want)
		}
		if data, ok := got["data"].(map[string]any); ok {
			return data
		}
		return nil
	}
	expectStatus("kot", 1, "not_applied")
	if code, body := req("kot", "submit", 1, nil); code != 409 {
		t.Fatalf("late kitchen send after fence: %d %v", code, body)
	}
	code, kot := req("kot", "submit", 2, nil)
	if code != 201 {
		t.Fatalf("submit kitchen ticket: %d %v", code, kot)
	}
	if recovered := expectStatus("kot", 2, "applied"); recovered["id"] != kot["id"] ||
		recovered["kot_number"] != kot["kot_number"] || recovered["order_id"] != id {
		t.Fatalf("wrong authoritative kitchen ticket: %v (original %v)", recovered, kot)
	}
	if code, body := req("kot", "submit", 9, nil); code != 409 {
		t.Fatalf("empty kitchen send should roll back: %d %v", code, body)
	}
	expectStatus("kot", 9, "not_applied")

	payment := map[string]any{"method": "cash", "amount_received_paise": order["grand_total_paise"]}
	expectStatus("pay", 3, "not_applied")
	if code, body := req("pay", "submit", 3, payment); code != 409 {
		t.Fatalf("late payment after fence: %d %v", code, body)
	}
	code, paid := req("pay", "submit", 4, payment)
	if code != 200 || paid["status"] != "completed" {
		t.Fatalf("submit payment: %d %v", code, paid)
	}
	if recovered := expectStatus("pay", 4, "applied"); recovered["invoice_number"] != paid["invoice_number"] {
		t.Fatalf("wrong recovered payment: %v (original %v)", recovered, paid)
	}
	// A paid order alone never proves this separate payment intent ran.
	expectStatus("pay", 5, "not_applied")
	cashier := e.token
	code, manager := e.do(t, "POST", "/api/v1/auth/login", map[string]string{
		"staff_id": "st-02", "pin": "9999", "outlet_id": "out-01",
	}, false)
	if code != 200 {
		t.Fatalf("login as manager: %d %v", code, manager)
	}
	e.token = manager["token"].(string)
	expectStatus("pay", 4, "not_applied") // same key, different actor
	e.token = cashier
	expectStatus("pay", 4, "applied")

	refund := map[string]any{"amount_paise": 100, "reason": "Partial refund", "mode": "cash", "manager_pin": "9999"}
	expectStatus("refund", 6, "not_applied")
	if code, body := req("refund", "submit", 6, refund); code != 409 {
		t.Fatalf("late refund after fence: %d %v", code, body)
	}
	if code, body := req("refund", "submit", 7, refund); code != 200 {
		t.Fatalf("submit partial refund: %d %v", code, body)
	}
	if code, body := req("refund", "submit", 7, refund); code != 409 {
		t.Fatalf("replayed partial refund was not blocked: %d %v", code, body)
	}
	if recovered := expectStatus("refund", 7, "applied"); recovered["refunded_paise"] != float64(100) {
		t.Fatalf("wrong recovered refund: %v", recovered)
	}
	expectStatus("refund", 8, "not_applied")

	for _, table := range []string{"order_payments", "refunds", "kots"} {
		var count int
		if err := e.st.DB.QueryRow(`SELECT COUNT(*) FROM `+table+` WHERE order_id = ?`, id).Scan(&count); err != nil || count != 1 {
			t.Fatalf("%s rows = %d, want one (error %v)", table, count, err)
		}
	}
}
