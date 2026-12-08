package api_test

import "testing"

func TestCreditApprovalUsesActiveManagersInTheCashiersOrg(t *testing.T) {
	f := newFixture(t)
	cashier := f.cashier(t)
	f.openShift(t, cashier)
	orderID := f.orderWithItem(t, cashier, 1)
	customer := f.must(t, 201, cashier, "POST", "/api/v1/customers", map[string]any{
		"name": "Meera", "phone": "9820000123",
	})
	for _, manager := range []struct {
		id     string
		pin    string
		org    string
		active int
	}{
		{"st-payout-foreign", "654320", "org-elsewhere", 1},
		{"st-payout-inactive", "654319", "org-01", 0},
		{"st-payout-active", "654321", "org-01", 1},
	} {
		hash, err := f.e.mgr.HashPIN(manager.pin)
		if err != nil {
			t.Fatal(err)
		}
		id := manager.id
		if _, err := f.e.st.DB.Exec(`INSERT INTO staff (id, org_id, name, role, pin_hash, is_active)
			VALUES (?, ?, 'Test Manager', 'manager', ?, ?)`, id, manager.org, hash, manager.active); err != nil {
			t.Fatal(err)
		}
		t.Cleanup(func() { _, _ = f.e.st.DB.Exec(`DELETE FROM staff WHERE id = ?`, id) })
	}

	path := "/api/v1/orders/" + orderID + "/pay"
	req := map[string]any{"method": "credit", "customer_id": customer["id"]}
	for _, pin := range []string{"654320", "654319"} {
		req["manager_pin"] = pin
		if code, body := f.call(cashier, "POST", path, req, ""); code != 403 || errCode(body) != "invalid_manager_pin" {
			t.Fatalf("out-of-scope approval: %d %v", code, body)
		}
	}
	req["manager_pin"] = "654321"
	order := f.must(t, 200, cashier, "POST", path, req)
	if order["payment_method"] != "credit" || order["manager_pin"] != nil {
		t.Fatalf("approved credit response = %v", order)
	}
}
