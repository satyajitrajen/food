package api_test

import (
	"context"
	"net/http"
	"strings"
	"testing"

	"foodpos/backend/internal/models"
)

func TestOwnerDeviceRecovery(t *testing.T) {
	const (
		pairing = "/api/v1/saas/org/pairing"
		reset   = "/api/v1/saas/org/owner-pin/reset"
		rotate  = "/api/v1/saas/org/rotate-code"
	)
	e := newEnv(t)
	assert := func(method, path string, body any, authenticated bool, want int) map[string]any {
		t.Helper()
		got, response := e.do(t, method, path, body, authenticated)
		if got != want {
			t.Fatalf("%s %s: got %d, want %d", method, path, got, want)
		}
		return response
	}
	register := func(email string) map[string]any {
		return assert(http.MethodPost, "/api/v1/auth/register", map[string]string{
			"org_name": "Pairing Test", "owner_name": "Owner", "password": "owner-password",
			"email": email, "outlet_name": "First Outlet",
		}, false, http.StatusCreated)
	}
	first := register("pairing-first@example.test")
	other := register("pairing-second@example.test")
	firstToken := first["token"].(string)
	firstOrgID := first["org"].(map[string]any)["id"].(string)
	outletID := first["outlet"].(map[string]any)["id"].(string)
	oldCode := first["org_code"].(string)
	oldPIN := first["admin_pin"].(string)
	resetBody := func(password, pin string) map[string]string {
		return map[string]string{"password": password, "new_pin": pin}
	}

	assert(http.MethodGet, pairing, nil, false, 401)
	assert(http.MethodPost, reset, resetBody("owner-password", "024689"), false, 401)
	e.login(t)
	assert(http.MethodGet, pairing, nil, true, 403)
	assert(http.MethodPost, reset, resetBody("owner-password", "024689"), true, 403)
	e.token = assert(http.MethodPost, "/api/v1/admin/login", map[string]string{
		"email": "admin@foodpos.test", "password": "secret123",
	}, false, 200)["token"].(string)
	assert(http.MethodGet, pairing, nil, true, 403)

	// Scope owner does not grant the primary owner role.
	hash, _ := e.mgr.HashPassword("owner-password")
	admin, err := e.st.CreateAccount(context.Background(), models.AccountCreate{
		OrgID: firstOrgID, Name: "Delegated admin", Email: "delegated-admin@example.test", PasswordHash: hash, Role: "admin",
	})
	if err != nil {
		t.Fatal(err)
	}
	e.token, _ = e.mgr.IssueOwnerToken(admin.ID, admin.Name, admin.Role, firstOrgID)
	assert(http.MethodGet, pairing, nil, true, 403)
	assert(http.MethodPost, reset, resetBody("owner-password", "024689"), true, 403)
	assert(http.MethodPost, rotate, nil, true, 403)

	e.token = other["token"].(string)
	if assert(http.MethodGet, pairing, nil, true, 200)["org_code"] != other["org_code"] {
		t.Fatal("pairing lookup did not stay within the authenticated tenant")
	}
	e.token = firstToken
	if assert(http.MethodGet, pairing, nil, true, 200)["org_code"] != oldCode {
		t.Fatal("pairing lookup did not return the existing code")
	}
	account := assert(http.MethodGet, "/api/v1/saas/me", nil, true, 200)["account"].(map[string]any)
	if _, leaked := account["PasswordHash"]; leaked {
		t.Fatal("account endpoint exposed a password hash")
	}
	assert(http.MethodPost, reset, resetBody("owner-password", "１２３４"), true, 400)
	assert(http.MethodPost, reset, resetBody(strings.Repeat("x", 73), "024689"), true, 400)
	assert(http.MethodPost, reset, resetBody("wrong-password", "024689"), true, 403)
	assert(http.MethodPost, "/api/v1/saas/staff", map[string]string{
		"name": "Cashier", "role": "cashier", "pin": "424242",
	}, true, 201)
	assert(http.MethodPost, reset, resetBody("owner-password", "424242"), true, 409)

	var staffID string
	if err := e.st.DB.QueryRow(`SELECT id FROM staff WHERE org_id = ? AND is_protected = 1`, firstOrgID).Scan(&staffID); err != nil {
		t.Fatal(err)
	}
	login := func(pin string, status int) map[string]any {
		return assert(http.MethodPost, "/api/v1/auth/login",
			map[string]string{"staff_id": staffID, "outlet_id": outletID, "pin": pin}, false, status)
	}
	oldSession := login(oldPIN, 200)
	if res := assert(http.MethodPost, reset, resetBody("owner-password", "024689"), true, 200); len(res) != 1 || res["reset"] != true {
		t.Fatal("reset should only return confirmation, never credentials")
	}
	assert(http.MethodPost, "/api/v1/auth/refresh", map[string]any{"refresh_token": oldSession["refresh_token"]}, false, 401)
	login(oldPIN, 401)
	login("024689", 200)

	newCode := assert(http.MethodPost, rotate, nil, true, 200)["org_code"]
	if newCode == oldCode || assert(http.MethodGet, pairing, nil, true, 200)["org_code"] != newCode {
		t.Fatal("pairing did not return the replacement code")
	}
	assert(http.MethodPost, "/api/v1/auth/device-options", map[string]any{"org_code": oldCode}, false, 404)
	opts := assert(http.MethodPost, "/api/v1/auth/device-options", map[string]any{"org_code": newCode}, false, 200)
	if _, leaked := opts["org_code"]; leaked || opts["admin_pin"] != nil {
		t.Fatal("public device options exposed credentials")
	}
}
