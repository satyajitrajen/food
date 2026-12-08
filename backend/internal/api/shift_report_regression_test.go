package api_test

import (
	"fmt"
	"testing"
)

func TestShiftCloseRequiresMatchingIdentityAndReturnsSavedSnapshot(t *testing.T) {
	f := newFixture(t)
	cashier := f.cashier(t)
	const closePath = "/api/v1/shifts/current/close"
	first := f.openShift(t, cashier)
	f.must(t, 200, cashier, "POST", closePath, map[string]any{"shift_id": first, "counted_paise": 100000})
	current := f.openShift(t, cashier)
	other := newFixture(t)
	foreign := other.openShift(t, other.cashier(t))
	for _, test := range []struct {
		id   string
		want int
		code string
	}{
		{first, 409, "shift_changed"},
		{foreign, 409, "shift_changed"},
		{"", 400, "missing_shift_id"},
	} {
		req := map[string]any{"counted_paise": 5}
		if test.id != "" {
			req["shift_id"] = test.id
		}
		status, body := f.call(cashier, "POST", closePath, req, "")
		if status != test.want || errCode(body) != test.code {
			t.Fatalf("close with shift_id %q: %d %v", test.id, status, body)
		}
	}
	if got := f.shift(t, cashier)["id"]; got != current {
		t.Fatalf("current shift after stale close = %v, want %s", got, current)
	}
	f.must(t, 201, cashier, "POST", "/api/v1/shifts/current/cash-move", map[string]any{
		"type": "cash_in", "amount_paise": 5000, "reason": "Float",
	})
	closed := f.must(t, 200, cashier, "POST", closePath, map[string]any{
		"shift_id": current, "counted_paise": 105000,
		"denominations": map[string]any{"d500": 2, "d50": 1},
	})
	if closed["id"] != current || closed["status"] != "closed" || closed["closed_at"] == nil ||
		num(closed["counted_paise"]) != 105000 || num(closed["cash_in_paise"]) != 5000 {
		t.Fatalf("close did not return the saved closed snapshot: %v", closed)
	}
	var notes500 int
	if err := f.e.st.DB.QueryRow(`SELECT d500 FROM shift_denominations WHERE shift_id = ? AND kind = 'close'`, current).Scan(&notes500); err != nil || notes500 != 2 {
		t.Fatalf("saved close denominations = %d, %v", notes500, err)
	}
}

func TestShiftDenominationFailureRollsBackOpenAndClose(t *testing.T) {
	f := newFixture(t)
	cashier := f.cashier(t)
	// Fits the Go request but not the SQL integer column; exercises a
	// denomination write failure after the shift row was already changed.
	bad := map[string]any{"d500": int64(1) << 40}
	f.must(t, 500, cashier, "POST", "/api/v1/shifts/open", map[string]any{
		"opening_paise": 0, "denominations": bad,
	})
	if got := f.must(t, 200, cashier, "GET", "/api/v1/shifts/current", nil)["shift"]; got != nil {
		t.Fatalf("failed opening left a shift open: %v", got)
	}
	id := f.openShift(t, cashier)
	f.must(t, 500, cashier, "POST", "/api/v1/shifts/current/close", map[string]any{
		"shift_id": id, "counted_paise": 0, "denominations": bad,
	})
	if got := f.shift(t, cashier); got["id"] != id || got["status"] != "open" || got["counted_paise"] != nil {
		t.Fatalf("failed close changed the shift: %v", got)
	}
	f.must(t, 200, cashier, "POST", "/api/v1/shifts/current/close", map[string]any{
		"shift_id": id, "counted_paise": 100000, "denominations": map[string]any{"d500": 2},
	})
}

func TestOrderTypeReportUsesAllSalesAndRefundsOnTheirISTDays(t *testing.T) {
	f := newFixture(t)
	admin := f.admin(t)
	exec := func(q string, args ...any) {
		t.Helper()
		if _, err := f.e.st.DB.Exec(q, args...); err != nil {
			t.Fatal(err)
		}
	}
	const (
		before = "2026-10-09T18:29:59.999999Z"
		start  = "2026-10-09T18:30:00.000000Z"
		end    = "2026-10-10T18:30:00.000000Z"
	)
	prefix := "sale-" + f.outlet
	exec(`INSERT INTO orders (id,outlet_id,order_number,type,status,grand_total_paise,payment_method,waiter_id,waiter_name,paid_at,created_at,updated_at)
		SELECT ? || n,?,n::text,'takeaway','completed',10000,'cash',?,'Waiter A',?,?,? FROM generate_series(1,125) n`,
		prefix, f.outlet, f.waiterA, start, before, start)
	for _, row := range []struct {
		suffix, typ, status, paidAt string
		amount                      int
	}{
		{"-prior", "takeaway", "refunded", before, 10000},
		{"-next", "takeaway", "completed", end, 10000},
		{"-delivery", "delivery", "completed", start, 7500},
	} {
		exec(`INSERT INTO orders (id,outlet_id,order_number,type,status,grand_total_paise,payment_method,paid_at,created_at,updated_at)
			VALUES (?,?,?,?,?,?,'card',?,?,?)`,
			prefix+row.suffix, f.outlet, row.suffix, row.typ, row.status, row.amount, row.paidAt, before, row.paidAt)
	}
	exec(`INSERT INTO order_items (id,order_id,menu_item_id,quantity,unit_paise,total_paise,name)
		VALUES (?, ?, ?, 2, 5000, 10000, 'Dal Snapshot'), (?, ?, ?, 1, 7500, 7500, 'Delivery Dish')`,
		prefix+"-item-1", prefix+"1", f.item, prefix+"-item-2", prefix+"-delivery", f.item)
	exec(`INSERT INTO order_payments (id,order_id,method,amount_paise)
		VALUES (?, ?, 'cash', 2000), (?, ?, 'upi', 8000)`, prefix+"-cash", prefix+"1", prefix+"-upi", prefix+"1")
	for i, refund := range []struct {
		order, ts string
		amount    int
	}{
		{prefix + "-prior", start, 5000},
		{prefix + "1", end, 3000},
		{prefix + "-delivery", start, 2000},
	} {
		exec(`INSERT INTO refunds (id,outlet_id,order_id,amount_paise,mode,ts) VALUES (?,?,?,?,'original',?)`,
			fmt.Sprintf("%s-refund%d", prefix, i), f.outlet, refund.order, refund.amount, refund.ts)
	}
	exec(`INSERT INTO expenses (id,outlet_id,title,category,amount,method,ts) VALUES (?,?,'Spices','raw_materials',1500,'upi',?)`,
		prefix+"-expense", f.outlet, start)

	const day = "/api/v1/reports/dashboard?from=2026-10-10&to=2026-10-10"
	check := func(rep map[string]any, fields map[string]int64) {
		t.Helper()
		for k, want := range fields {
			if got := num(rep[k]); got != want {
				t.Errorf("%s = %d, want %d", k, got, want)
			}
		}
	}
	rep := f.must(t, 200, admin, "GET", day+"&order_type=takeaway", nil)
	if rep["order_type"] != "takeaway" {
		t.Fatalf("missing filter echo: %v", rep)
	}
	check(rep, map[string]int64{
		"sales_paise": 1250000, "order_count": 125, "aov_paise": 10000,
		"refunds_paise": 5000, "net_sales_paise": 1245000, "expenses_paise": 0,
	})
	if byType := rep["sales_by_type"].(map[string]any); len(byType) != 1 || num(byType["takeaway"]) != 1250000 {
		t.Errorf("sales by type = %v", byType)
	}
	if byTender := rep["sales_by_tender"].(map[string]any); len(byTender) != 2 || num(byTender["cash"]) != 1242000 || num(byTender["upi"]) != 8000 {
		t.Errorf("sales by tender = %v", byTender)
	}
	for section, want := range map[string]map[string]any{
		"top_items":      {"name": "Dal Snapshot", "revenue_paise": float64(10000), "quantity": float64(2)},
		"top_categories": {"category": "Mains", "revenue_paise": float64(10000), "quantity": float64(2)},
		"staff_sales":    {"staff_name": "Waiter A", "order_count": float64(125), "revenue_paise": float64(1250000)},
	} {
		rows := rep[section].([]any)
		if len(rows) != 1 {
			t.Fatalf("%s = %v, want one filtered row", section, rows)
		}
		for k, v := range want {
			if got := rows[0].(map[string]any)[k]; got != v {
				t.Errorf("%s.%s = %v, want %v", section, k, got, v)
			}
		}
	}
	check(f.must(t, 200, admin, "GET", day+"&order_type=delivery", nil), map[string]int64{
		"sales_paise": 7500, "order_count": 1, "refunds_paise": 2000, "net_sales_paise": 5500,
	})
	check(f.must(t, 200, admin, "GET", day+"&order_type=dine_in", nil), map[string]int64{
		"sales_paise": 0, "order_count": 0, "refunds_paise": 0,
	})
	check(f.must(t, 200, admin, "GET", day, nil), map[string]int64{
		"sales_paise": 1257500, "order_count": 126, "refunds_paise": 7000, "expenses_paise": 1500,
	})
	check(f.must(t, 200, admin, "GET", "/api/v1/reports/dashboard?from=2026-10-11&to=2026-10-11&order_type=takeaway", nil), map[string]int64{
		"sales_paise": 10000, "order_count": 1, "refunds_paise": 3000,
	})
	if body := f.must(t, 400, admin, "GET", day+"&order_type=all", nil); errCode(body) != "invalid_order_type" {
		t.Fatalf("unexpected filter validation: %v", body)
	}
}
