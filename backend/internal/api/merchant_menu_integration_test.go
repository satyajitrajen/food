package api_test

import (
	"fmt"
	"strings"
	"testing"
)

func TestOwnerMenuCSVPreviewAndReimport(t *testing.T) {
	const route = "/api/v1/saas/menu/import"
	e := newEnv(t)
	register := func(email string) (token, outletID string) {
		t.Helper()
		status, result := e.do(t, "POST", "/api/v1/auth/register", map[string]string{
			"org_name": "CSV Test", "owner_name": "Owner", "password": "owner-password",
			"email": email, "outlet_name": "First Outlet",
		}, false)
		if status != 201 {
			t.Fatalf("register: %d %v", status, result)
		}
		return result["token"].(string), result["outlet"].(map[string]any)["id"].(string)
	}
	token, outletID := register("menu-import-first@example.test")
	_, otherOutlet := register("menu-import-second@example.test")

	const header = "name,category,price_inr,diet\n"
	var b strings.Builder
	b.WriteString(header)
	for i := 1; i <= 100; i++ {
		fmt.Fprintf(&b, `"Chai, size %d",Drinks,49.50,veg`+"\n", i)
	}
	csv := b.String()
	var previewToken string
	call := func(outlet, csv string, apply bool, want int) map[string]any {
		t.Helper()
		got, result := e.do(t, "POST", route, map[string]any{
			"csv": csv, "outlet_id": outlet, "apply": apply, "preview_token": previewToken,
		}, true)
		if got != want {
			t.Fatalf("CSV apply=%v: %d, want %d: %v", apply, got, want, result)
		}
		return result
	}
	count := func(want int) {
		t.Helper()
		var got int
		if err := e.st.DB.QueryRow(`SELECT COUNT(*) FROM menu_items WHERE outlet_id = ?`, outletID).Scan(&got); err != nil || got != want {
			t.Fatalf("menu count: %d, want %d: %v", got, want, err)
		}
	}
	e.login(t)
	call(outletID, csv, false, 403)
	e.token = token
	call(otherOutlet, csv, false, 404)
	call(otherOutlet, csv, true, 404)
	call(outletID, csv+"Puri,Food,10.001,veg\n", true, 400)
	call(outletID, csv, true, 409)
	preview := call(outletID, csv, false, 200)
	if preview["new"] != float64(100) || preview["rows"].([]any)[0].(map[string]any)["price_paise"] != float64(4950) {
		t.Fatal("preview did not preserve the full menu and exact prices")
	}
	count(0)
	previewToken = preview["preview_token"].(string)
	call(outletID, csv+"Puri,Food,10,veg\n", true, 409)
	if call(outletID, csv, true, 200)["new"] != float64(100) {
		t.Fatal("initial import did not add all dishes")
	}
	count(100)
	if _, err := e.st.DB.Exec(`UPDATE menu_items SET price_paise = 6000, is_deleted = 1, is_available = 0 WHERE outlet_id = ? AND name = 'Chai, size 1'`, outletID); err != nil {
		t.Fatal(err)
	}
	if call(outletID, csv, true, 200)["skipped"] != float64(100) {
		t.Fatal("reimport did not skip all duplicates")
	}
	count(100)
	var price, deleted int
	if err := e.st.DB.QueryRow(`SELECT price_paise, is_deleted FROM menu_items WHERE outlet_id = ? AND name = 'Chai, size 1'`, outletID).Scan(&price, &deleted); err != nil || price != 6000 || deleted != 1 {
		t.Fatalf("import modified a prior item: price=%d deleted=%d: %v", price, deleted, err)
	}
}
