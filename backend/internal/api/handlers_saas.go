package api

// SaaS auth + owner APIs: self-registration, owner (email/password) login,
// terminal bootstrap by org code, and owner-scoped org management.

import (
	"crypto/rand"
	"errors"
	"fmt"
	"foodpos/backend/internal/leadfwd"
	"math/big"
	"net/http"
	"strings"
	"time"

	"foodpos/backend/internal/auth"
	"foodpos/backend/internal/httpx"
	"foodpos/backend/internal/mail"
	"foodpos/backend/internal/middleware"
	"foodpos/backend/internal/models"
	"foodpos/backend/internal/store"
)

const ownerSessionTTL = auth.RefreshTTL

// ---- Registration ----

func (s *Server) handleRegisterOrg(w http.ResponseWriter, r *http.Request) {
	var req models.RegisterOrgReq
	if err := httpx.Decode(r, &req); err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	req.OrgName = strings.TrimSpace(req.OrgName)
	req.Email = strings.ToLower(strings.TrimSpace(req.Email))
	req.OwnerName = strings.TrimSpace(req.OwnerName)
	req.OutletName = strings.TrimSpace(req.OutletName)
	if req.OrgName == "" || req.OwnerName == "" || req.Email == "" || req.OutletName == "" {
		httpx.ErrorJSON(w, r, httpx.NewError(400, "missing_fields", "org_name, owner_name, email and outlet_name are required"))
		return
	}
	phone, ok := normalizePhone(req.Phone)
	if !ok {
		httpx.ErrorJSON(w, r, httpx.NewError(400, "invalid_phone", "Enter a valid mobile number or leave it blank"))
		return
	}
	if len(req.Password) < 8 {
		httpx.ErrorJSON(w, r, httpx.NewError(400, "weak_password", "Password must be at least 8 characters"))
		return
	}

	pwHash, err := s.Auth.HashPassword(req.Password)
	if err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	// Initial POS admin PIN (4 digits) shown once to the owner.
	pin, err := randomPIN()
	if err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	pinHash, err := s.Auth.HashPIN(pin)
	if err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}

	res, err := s.Store.RegisterOrg(r.Context(), req.OrgName, req.Email, req.GSTIN, phone,
		req.OwnerName, pwHash, req.OutletName, req.Terminal, pinHash, req.PlanCode)
	if err != nil {
		if errors.Is(err, store.ErrUnknownPlan) {
			httpx.ErrorJSON(w, r, httpx.NewError(400, "invalid_plan", "Unknown plan code"))
			return
		}
		if isUniqueViolation(err) {
			httpx.ErrorJSON(w, r, httpx.NewError(409, "email_taken", "An account with this email already exists"))
			return
		}
		httpx.ErrorJSON(w, r, err)
		return
	}

	// The tenant is already committed. A session failure must not prompt a
	// second registration; the owner can sign in to the console separately.
	var token, refresh, tokenType string
	var expiresAt time.Time
	if access, err := s.Auth.IssueOwnerToken(res.Account.ID, res.Account.Name, res.Account.Role, res.Org.ID); err == nil {
		raw, hash := auth.NewRefreshToken()
		if err := s.Store.CreateSession(r.Context(), auth.ScopeOwner, res.Account.ID, hash,
			time.Now().Add(ownerSessionTTL)); err == nil {
			token, refresh, tokenType = access, raw, "Bearer"
			expiresAt = time.Now().Add(auth.AccessTTL)
		}
	}

	// Welcome e-mail (with verification link) when SMTP is configured.
	sender := s.mailer()
	trialDays := 0
	if res.Plan != nil {
		trialDays = res.Plan.TrialDays
	}
	if s.Store.Free.On(time.Now()) {
		trialDays = -1
	}
	if sender.Enabled() {
		if vt, verr := s.Store.CreateAccountToken(r.Context(), res.Account.ID, store.TokenVerify, accountTokenTTL); verr == nil {
			go func() {
				_ = sender.Send(req.Email, "Welcome to "+mail.Brand,
					mail.Welcome(req.OwnerName, req.OrgName, s.Cfg.AppBaseURL, vt, trialDays))
			}()
		}
	}

	leadfwd.Forward(leadfwd.Lead{
		Kind: "signup", Ref: res.Org.ID, Name: req.OwnerName, Company: req.OrgName,
		Email: req.Email, Phone: phone,
		Detail: "Free trial sign-up\nOutlet: " + req.OutletName + "\nPlan: " + req.PlanCode,
	})
	w.Header().Set("Cache-Control", "no-store")
	httpx.JSON(w, http.StatusCreated, models.RegisterOrgResp{
		Token: token, RefreshToken: refresh, TokenType: tokenType,
		ExpiresAt:    expiresAt,
		Org:          res.Org,
		Outlet:       res.Outlet,
		OrgCode:      res.OrgCode,
		AdminPIN:     pin,
		Plan:         *res.Plan,
		Subscription: *res.Subscription,
	})
}

// ---- Owner account login / refresh / logout ----

func (s *Server) handleAccountLogin(w http.ResponseWriter, r *http.Request) {
	var req models.AccountLoginReq
	if err := httpx.Decode(r, &req); err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	req.Email = strings.ToLower(strings.TrimSpace(req.Email))
	acc, err := s.Store.GetAccountByEmail(r.Context(), req.Email)
	if err != nil {
		httpx.ErrorJSON(w, r, httpx.NewError(401, "bad_credentials", "Invalid email or password"))
		return
	}
	if !acc.IsActive || !s.Auth.CheckPassword(acc.PasswordHash, req.Password) {
		httpx.ErrorJSON(w, r, httpx.NewError(401, "bad_credentials", "Invalid email or password"))
		return
	}
	org, err := s.Store.GetOrganization(r.Context(), acc.OrgID)
	if err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	token, err := s.Auth.IssueOwnerToken(acc.ID, acc.Name, acc.Role, acc.OrgID)
	if err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	refresh, hash := auth.NewRefreshToken()
	if err := s.Store.CreateSession(r.Context(), auth.ScopeOwner, acc.ID, hash, time.Now().Add(ownerSessionTTL)); err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	ent, err := s.Store.GetEntitlement(r.Context(), org.ID)
	if err != nil {
		ent = &models.Entitlement{Status: org.Status, GraceDays: store.GraceDays, ValidUntil: time.Now().AddDate(0, 0, 7)}
	}
	httpx.JSON(w, http.StatusOK, models.AccountLoginResp{
		Token: token, RefreshToken: refresh, TokenType: "Bearer",
		ExpiresAt: time.Now().Add(auth.AccessTTL),
		Account:   acc.Account, Org: *org, Entitlement: *ent,
		EntitlementToken: s.signedEntitlementToken(ent),
	})
}

func (s *Server) handleAccountRefresh(w http.ResponseWriter, r *http.Request) {
	var req refreshReq
	if err := httpx.Decode(r, &req); err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	if req.RefreshToken == "" {
		httpx.ErrorJSON(w, r, httpx.NewError(400, "missing_credentials", "refresh_token is required"))
		return
	}
	sess, err := s.Store.GetSession(r.Context(), auth.HashToken(req.RefreshToken))
	if err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	if sess.Revoked || time.Now().After(sess.ExpiresAt) || sess.Scope != auth.ScopeOwner {
		httpx.ErrorJSON(w, r, httpx.NewError(401, "invalid_refresh_token", "Refresh token is expired or revoked"))
		return
	}
	acc, err := s.Store.GetAccount(r.Context(), sess.ActorID)
	if err != nil || !acc.IsActive {
		httpx.ErrorJSON(w, r, httpx.ErrUnauthorized)
		return
	}
	org, err := s.Store.GetOrganization(r.Context(), acc.OrgID)
	if err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	_ = s.Store.RevokeSession(r.Context(), sess.ID)
	token, err := s.Auth.IssueOwnerToken(acc.ID, acc.Name, acc.Role, acc.OrgID)
	if err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	refresh, hash := auth.NewRefreshToken()
	if err := s.Store.CreateSession(r.Context(), auth.ScopeOwner, acc.ID, hash, time.Now().Add(ownerSessionTTL)); err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	ent, err := s.Store.GetEntitlement(r.Context(), org.ID)
	if err != nil {
		ent = &models.Entitlement{Status: org.Status, GraceDays: store.GraceDays, ValidUntil: time.Now().AddDate(0, 0, 7)}
	}
	httpx.JSON(w, http.StatusOK, models.AccountLoginResp{
		Token: token, RefreshToken: refresh, TokenType: "Bearer",
		ExpiresAt: time.Now().Add(auth.AccessTTL),
		Account:   acc.Account, Org: *org, Entitlement: *ent,
		EntitlementToken: s.signedEntitlementToken(ent),
	})
}

func (s *Server) handleAccountLogout(w http.ResponseWriter, r *http.Request) {
	var req refreshReq
	if err := httpx.Decode(r, &req); err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	sess, err := s.Store.GetSession(r.Context(), auth.HashToken(req.RefreshToken))
	if err == nil {
		_ = s.Store.RevokeSession(r.Context(), sess.ID)
	}
	httpx.JSON(w, http.StatusOK, map[string]any{"revoked": true})
}

// ---- Terminal bootstrap by org code ----

func (s *Server) handleDeviceOptions(w http.ResponseWriter, r *http.Request) {
	var req models.DeviceOptionsReq
	if err := httpx.Decode(r, &req); err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	org, err := s.Store.GetOrgByCode(r.Context(), strings.ToUpper(strings.TrimSpace(req.OrgCode)))
	if err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	outlets, err := s.Store.ListOutlets(r.Context(), org.ID)
	if err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	staff, err := s.Store.ListStaff(r.Context(), org.ID, "")
	if err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	httpx.JSON(w, http.StatusOK, map[string]any{
		"org_id": org.ID, "org_name": org.Name,
		"outlets": outlets, "staff": publicStaff(staff),
	})
}

// ---- Owner-scoped org management (/api/v1/saas) ----

func (s *Server) handleSaaSMe(w http.ResponseWriter, r *http.Request) {
	c, ok := middleware.ClaimsFrom(r.Context())
	if !ok || c.Scope != auth.ScopeOwner {
		httpx.ErrorJSON(w, r, httpx.ErrUnauthorized)
		return
	}
	acc, err := s.Store.GetAccount(r.Context(), c.ActorID)
	if err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	org, err := s.Store.GetOrganization(r.Context(), c.OrgID)
	if err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	sub, err := s.Store.GetSubscriptionWithPlan(r.Context(), c.OrgID)
	if err != nil {
		sub = nil
	}
	httpx.JSON(w, http.StatusOK, map[string]any{
		"account": acc.Account, "org": org, "subscription": sub,
	})
}

func (s *Server) handleSaaSOrg(w http.ResponseWriter, r *http.Request) {
	c, _ := middleware.ClaimsFrom(r.Context())
	outlets, err := s.Store.ListOutlets(r.Context(), c.OrgID)
	if err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	staff, err := s.Store.ListStaff(r.Context(), c.OrgID, "")
	if err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	invoices, err := s.Store.ListSaaSInvoices(r.Context(), c.OrgID)
	if err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	events, err := s.Store.ListOrgEvents(r.Context(), c.OrgID)
	if err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	org, err := s.Store.GetOrganization(r.Context(), c.OrgID)
	if err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	sub, err := s.Store.GetSubscriptionWithPlan(r.Context(), c.OrgID)
	if err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	freeNow := s.Store.OnFreeOffer(org, sub, time.Now())
	var freeUntil *time.Time
	if freeNow {
		freeUntil = s.Store.Free.End()
	}
	httpx.JSON(w, http.StatusOK, models.OrgDetail{
		Org: *org, Subscription: sub, Outlets: outlets,
		FreeNow: freeNow, FreeUntil: freeUntil,
		Staff: staff, Invoices: invoices, Events: events,
	}.WithEmptyLists())
}

func (s *Server) handleSaaSCreateOutlet(w http.ResponseWriter, r *http.Request) {
	c, _ := middleware.ClaimsFrom(r.Context())
	var req models.OutletCreate
	if err := httpx.Decode(r, &req); err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	if strings.TrimSpace(req.Name) == "" {
		httpx.ErrorJSON(w, r, httpx.NewError(400, "missing_fields", "outlet name is required"))
		return
	}
	ok, err := s.Store.EntitlementOK(r.Context(), c.OrgID)
	if err != nil || !ok {
		httpx.ErrorJSON(w, r, httpx.NewError(402, "subscription_required", "An active subscription is required"))
		return
	}
	sub, err := s.Store.GetSubscriptionWithPlan(r.Context(), c.OrgID)
	if err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	count, err := s.Store.CountOutlets(r.Context(), c.OrgID)
	if err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	if sub.Plan != nil && count >= sub.Plan.MaxOutlets {
		httpx.ErrorJSON(w, r, httpx.NewError(409, "plan_limit",
			fmt.Sprintf("Plan allows at most %d outlet(s)", sub.Plan.MaxOutlets)))
		return
	}
	out, err := s.Store.CreateOutlet(r.Context(), c.OrgID, models.Outlet{
		Name: req.Name, Address: req.Address, Terminal: req.Terminal,
		GSTIN: req.GSTIN, FSSAI: req.FSSAI, Phone: req.Phone,
	})
	if err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	_ = s.Store.AddOrgEvent(r.Context(), c.OrgID, c.ActorID, "outlet.created", store.MetaJSON(map[string]any{"outlet_id": out.ID}))
	httpx.JSON(w, http.StatusCreated, out)
}

func (s *Server) handleSaaSCreateStaff(w http.ResponseWriter, r *http.Request) {
	c, _ := middleware.ClaimsFrom(r.Context())
	var req models.StaffCreate
	if err := httpx.Decode(r, &req); err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	if len(req.PIN) < 4 || len(req.PIN) > 6 || !allDigits(req.PIN) {
		httpx.ErrorJSON(w, r, httpx.NewError(400, "invalid_pin", "PIN must be 4-6 digits"))
		return
	}
	switch req.Role {
	case "admin", "manager", "cashier", "waiter", "kitchen":
	default:
		httpx.ErrorJSON(w, r, httpx.NewError(400, "invalid_role", "Unknown staff role"))
		return
	}
	if (req.Role == "waiter" || req.Role == "kitchen") && (req.OutletID == nil || *req.OutletID == "") {
		httpx.ErrorJSON(w, r, httpx.NewError(400, "outlet_required", "A waiter or kitchen staff must be assigned to a specific outlet"))
		return
	}
	if req.OutletID != nil {
		o, err := s.Store.GetOutlet(r.Context(), *req.OutletID)
		if err != nil || o.OrgID != c.OrgID {
			httpx.ErrorJSON(w, r, httpx.NewError(400, "invalid_outlet", "Outlet does not belong to this organization"))
			return
		}
	}
	if err := s.enforceStaffLimit(r, c.OrgID); err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	if err := s.ensurePINUnique(r.Context(), c.OrgID, req.PIN, ""); err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	hash, err := s.Auth.HashPIN(req.PIN)
	if err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	st, err := s.Store.CreateStaff(r.Context(), c.OrgID, req, hash)
	if err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	httpx.JSON(w, http.StatusCreated, st)
}

// handleSaaSCancelSubscription sets cancel-at-period-end for the org.
func (s *Server) handleSaaSCancelSubscription(w http.ResponseWriter, r *http.Request) {
	c, _ := middleware.ClaimsFrom(r.Context())
	sub, err := s.Store.GetSubscription(r.Context(), c.OrgID)
	if err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	// Apple subscriptions can only be cancelled by the customer in their
	// Apple ID settings; the renewal-status notification records it here.
	if isAppleSubscription(sub.GatewaySubscriptionID) {
		httpx.ErrorJSON(w, r, httpx.NewError(http.StatusConflict, "manage_in_app_store",
			"This subscription is billed by Apple. Cancel it in your Apple ID subscription settings."))
		return
	}
	next := *sub
	next.CancelAtPeriodEnd = true
	if err := s.Store.UpsertSubscription(r.Context(), &next); err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	// Best-effort gateway cancel at cycle end; the local flag stays
	// authoritative and the webhook records the final state. A silent failure
	// here would let the next renewal reactivate a cancelled org, so audit it.
	if sub.GatewaySubscriptionID != "" {
		if gw := s.razorpayGateway(); gw != nil {
			if st, err := gw.CancelSubscription(r.Context(), sub.GatewaySubscriptionID, true); err == nil {
				_ = s.Store.SetOrgGatewaySubscription(r.Context(), c.OrgID, sub.GatewaySubscriptionID, st)
			} else {
				_ = s.Store.AddOrgEvent(r.Context(), c.OrgID, c.ActorID, "razorpay.cancel_failed",
					store.MetaJSON(map[string]any{"gateway_sub_id": sub.GatewaySubscriptionID, "error": err.Error()}))
			}
		}
	}
	_ = s.Store.AddOrgEvent(r.Context(), c.OrgID, c.ActorID, "sub.cancel_requested", "{}")
	httpx.JSON(w, http.StatusOK, map[string]any{"cancel_at_period_end": true})
}

// ---- helpers ----

// normalizePhone accepts an optional contact number: blank is fine;
// otherwise 7-15 digits, optionally led by '+', with spaces or dashes
// between groups. Returns the number with separators removed.
func normalizePhone(raw string) (string, bool) {
	raw = strings.TrimSpace(raw)
	if raw == "" {
		return "", true
	}
	var b strings.Builder
	for i, c := range raw {
		switch {
		case c >= '0' && c <= '9':
			b.WriteRune(c)
		case c == '+' && i == 0:
			b.WriteRune(c)
		case c == ' ' || c == '-':
		default:
			return "", false
		}
	}
	out := b.String()
	digits := len(strings.TrimPrefix(out, "+"))
	return out, digits >= 7 && digits <= 15
}

func randomPIN() (string, error) {
	const digits = "0123456789"
	b := make([]byte, 4)
	for i := range b {
		n, err := rand.Int(rand.Reader, big.NewInt(10))
		if err != nil {
			return "", err
		}
		b[i] = digits[n.Int64()]
	}
	return string(b), nil
}

func isUniqueViolation(err error) bool {
	msg := err.Error()
	return strings.Contains(msg, "unique") || strings.Contains(msg, "duplicate") ||
		strings.Contains(msg, "23505")
}
