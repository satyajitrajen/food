package api_test

import (
	"fmt"
	"net/http"
	"strings"
	"testing"
)

func TestOrderDraftSubmitAndResolve(t *testing.T) {
	f := newFixture(t)
	token := f.cashier(t)
	intent := fmt.Sprintf("intent-v1-%032x", 42)
	path := "/api/v1/order-drafts/submit?outlet_id=" + f.outlet
	payload := map[string]any{
		"lines": []map[string]any{{
			"menu_item_id":        f.item,
			"quantity":            2,
			"reviewed_unit_paise": 10000,
		}},
	}

	code, body := f.call(token, "POST", path, payload, intent)
	if code != http.StatusCreated {
		t.Fatalf("submit=%d %v", code, body)
	}
	orderID, _ := body["id"].(string)
	if orderID == "" || body["type"] != "takeaway" {
		t.Fatalf("unexpected order: %v", body)
	}

	code, body = f.call(token, "POST", path, payload, intent)
	if code != http.StatusConflict || errCode(body) != "intent_resolved" {
		t.Fatalf("replay submit=%d %v", code, body)
	}

	code, body = f.call(token, "POST", "/api/v1/order-drafts/resolve?outlet_id="+f.outlet, map[string]any{}, intent)
	if code != http.StatusOK || body["status"] != "applied" {
		t.Fatalf("resolve=%d %v", code, body)
	}
	data, _ := body["data"].(map[string]any)
	if data["id"] != orderID {
		t.Fatalf("resolve id=%v want %s", data["id"], orderID)
	}
}

func TestDailyCloseSnapshotExport(t *testing.T) {
	f := newFixture(t)
	token := f.admin(t)
	code, body := f.call(token, "GET", "/api/v1/reports/daily-close?outlet_id="+f.outlet, nil, "")
	if code != http.StatusOK {
		t.Fatalf("daily-close=%d %v", code, body)
	}
	if body["outlet_id"] != f.outlet {
		t.Fatalf("outlet=%v", body["outlet_id"])
	}
	csv, _ := body["export_csv"].(string)
	for _, part := range []string{"gross_sales", "net_sales", "current_open_bills"} {
		if !strings.Contains(csv, part) {
			t.Fatalf("export_csv missing %s: %q", part, csv)
		}
	}
}

func TestCounterPickupReadyFlow(t *testing.T) {
	f := newFixture(t)
	token := f.cashier(t)
	if code, body := f.call(token, "POST", "/api/v1/shifts/open?outlet_id="+f.outlet, map[string]any{"opening_paise": 0}, ""); code != 201 && code != 409 {
		t.Fatalf("open shift: %d %v", code, body)
	}
	order := f.must(t, 201, token, "POST", "/api/v1/orders?outlet_id="+f.outlet, map[string]any{"type": "takeaway"})
	id := order["id"].(string)
	f.must(t, 201, token, "POST", "/api/v1/orders/"+id+"/items?outlet_id="+f.outlet, map[string]any{
		"menu_item_id": f.item, "quantity": 1,
	})
	f.must(t, 200, token, "POST", "/api/v1/orders/"+id+"/pay?outlet_id="+f.outlet, map[string]any{
		"method": "cash", "amount_received_paise": 10000,
	})

	code, body := f.call(token, "GET", "/api/v1/counter/tickets?outlet_id="+f.outlet, nil, "")
	if code != 200 {
		t.Fatalf("tickets=%d %v", code, body)
	}
	tickets, _ := body["tickets"].([]any)
	if len(tickets) == 0 {
		t.Fatalf("expected a pickup ticket: %v", body)
	}
	first := tickets[0].(map[string]any)
	if first["status"] != "needs_ready" {
		t.Fatalf("status=%v body=%v", first["status"], body)
	}
	f.must(t, 204, token, "POST", "/api/v1/counter/tickets/"+id+"?outlet_id="+f.outlet, map[string]any{"status": "ready"})
	created := f.must(t, 201, token, "POST", "/api/v1/counter/display?outlet_id="+f.outlet, map[string]any{})
	path, _ := created["path"].(string)
	if !strings.HasPrefix(path, "/pickup#") {
		t.Fatalf("display path=%v", created)
	}
}
