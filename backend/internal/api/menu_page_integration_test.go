package api_test

import (
	"io"
	"net/http"
	"strings"
	"testing"
)

func TestCustomerMenuShowsExactPricesAndDietaryLabels(t *testing.T) {
	e := newEnv(t)
	const outletID = "out-qr-test"
	for _, q := range []string{
		`INSERT INTO outlets (id, org_id, name) VALUES ('out-qr-test', 'org-01', 'Guest & Co.')`,
		`INSERT INTO menu_categories (id, outlet_id, name) VALUES ('cat-qr-test', 'out-qr-test', 'Quick <Bites>')`,
		`INSERT INTO menu_items (id, outlet_id, category_id, name, price_paise, is_veg, is_available, is_bestseller) VALUES
		('m-qr-veg', 'out-qr-test', 'cat-qr-test', 'Veg <Roll>', 12505, 1, 1, 1),
		('m-qr-nonveg', 'out-qr-test', 'cat-qr-test', 'Chicken Roll', 16000, 0, 0, 0)`,
		`INSERT INTO product_variants (id, menu_item_id, name, price_paise) VALUES ('v-qr-test', 'm-qr-veg', 'Large & Spicy', 14950)`,
	} {
		if _, err := e.st.DB.Exec(q); err != nil {
			t.Fatal(err)
		}
	}

	res, err := e.client.Get(e.ts.URL + "/m/" + outletID)
	if err != nil {
		t.Fatal(err)
	}
	defer res.Body.Close()
	if res.StatusCode != http.StatusOK || res.Header.Get("Content-Type") != "text/html; charset=utf-8" {
		t.Fatalf("guest menu: status %d, type %s", res.StatusCode, res.Header.Get("Content-Type"))
	}
	body, err := io.ReadAll(res.Body)
	if err != nil {
		t.Fatal(err)
	}
	page := string(body)
	for _, want := range []string{
		`<html lang="en">`, `Guest &amp; Co.`, `Quick &lt;Bites&gt;`, `Veg &lt;Roll&gt;`,
		`To order, speak to a staff member at your table or at the counter.`,
		`<div class="price">₹125.05</div>`, `Large &amp; Spicy ₹149.50`, `<div class="price">₹160</div>`,
		`class="diet veg"><span class="mark" aria-hidden="true"></span>Vegetarian`,
		`class="diet nonveg"><span class="mark" aria-hidden="true"></span>Non-vegetarian`,
		`>BESTSELLER</span>`, `>UNAVAILABLE</span>`,
	} {
		if !strings.Contains(page, want) {
			t.Errorf("guest menu is missing %q", want)
		}
	}
	if strings.Contains(page, "Order at the counter") {
		t.Error("guest menu tells all guests to order at the counter")
	}
}
