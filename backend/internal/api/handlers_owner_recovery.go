package api

import (
	"errors"
	"net/http"

	"foodpos/backend/internal/auth"
	"foodpos/backend/internal/httpx"
	"foodpos/backend/internal/store"
)

const (
	ownerPasswordMaxBytes = 72 // bcrypt's maximum; do not trim credentials.
	ownerPINMinDigits     = 4
	ownerPINMaxDigits     = 6
)

// Require the tenant's active primary owner, not a POS admin, platform
// admin, or an account with the delegated tenant-admin role.
func (s *Server) requirePrimaryOwner(r *http.Request) (*store.AccountWithPassword, error) {
	c, ok := claimsFrom(r)
	if !ok || c.Scope != auth.ScopeOwner {
		return nil, httpx.ErrUnauthorized
	}
	if c.Role != "owner" {
		return nil, httpx.ErrForbidden
	}
	acc, err := s.Store.GetAccount(r.Context(), c.ActorID)
	if errors.Is(err, httpx.ErrNotFound) {
		return nil, httpx.ErrForbidden
	}
	if err != nil {
		return nil, err
	}
	if !acc.IsActive || acc.Role != "owner" || acc.OrgID != c.OrgID {
		return nil, httpx.ErrForbidden
	}
	return acc, nil
}

func (s *Server) handleOwnerPairing(w http.ResponseWriter, r *http.Request) {
	acc, err := s.requirePrimaryOwner(r)
	if err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	code, err := s.Store.ActiveOrgCode(r.Context(), acc.OrgID)
	if err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	w.Header().Set("Cache-Control", "no-store")
	httpx.JSON(w, http.StatusOK, map[string]string{"org_code": code})
}

func (s *Server) handleRecoverOwnerPIN(w http.ResponseWriter, r *http.Request) {
	acc, err := s.requirePrimaryOwner(r)
	if err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	var req struct {
		Password string `json:"password"`
		NewPIN   string `json:"new_pin"`
	}
	if err := httpx.Decode(r, &req); err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	if len(req.Password) == 0 || len(req.Password) > ownerPasswordMaxBytes {
		httpx.ErrorJSON(w, r, httpx.NewError(400, "invalid_password_length", "Enter your current owner account password (up to 72 bytes)"))
		return
	}
	if len(req.NewPIN) < ownerPINMinDigits || len(req.NewPIN) > ownerPINMaxDigits || !allDigits(req.NewPIN) {
		httpx.ErrorJSON(w, r, httpx.NewError(400, "invalid_pin", "PIN must be 4-6 digits"))
		return
	}
	lockKey := "owner-recovery:" + acc.ID
	if err := s.pinLockedErr(w, lockKey); err != nil {
		httpx.ErrorJSON(w, r, httpx.NewError(429, "owner_recovery_locked", "Too many incorrect passwords. Try again later."))
		return
	}
	if !s.Auth.CheckPassword(acc.PasswordHash, req.Password) {
		s.pinLockout().Fail(lockKey)
		httpx.ErrorJSON(w, r, httpx.NewError(403, "invalid_current_password", "The owner account password is incorrect"))
		return
	}
	s.pinLockout().Success(lockKey)
	hash, err := s.Auth.HashPIN(req.NewPIN)
	if err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	staffID, err := s.Store.RecoverOwnerPIN(r.Context(), acc.OrgID, hash, func(hash string) bool {
		return s.Auth.CheckPIN(hash, req.NewPIN)
	})
	if err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	s.pinLockout().Success("login:" + staffID)
	_ = s.Store.AddOrgEvent(r.Context(), acc.OrgID, acc.ID, "owner_pos_pin_reset", "{}")
	w.Header().Set("Cache-Control", "no-store")
	httpx.JSON(w, http.StatusOK, map[string]bool{"reset": true})
}
