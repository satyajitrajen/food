package api

import (
	"crypto/hmac"
	"crypto/sha256"
	"encoding/hex"
	"fmt"
	"net/http"

	"foodpos/backend/internal/httpx"
	"foodpos/backend/internal/menuimport"
	"foodpos/backend/internal/store"
)

func (s *Server) handleMerchantMenuImport(w http.ResponseWriter, r *http.Request) {
	acc, err := s.requirePrimaryOwner(r)
	if err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	var req struct {
		OutletID     string `json:"outlet_id"`
		CSV          string `json:"csv"`
		Apply        bool   `json:"apply"`
		PreviewToken string `json:"preview_token"`
	}
	if err := httpx.Decode(r, &req); err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	if req.OutletID == "" || len(req.OutletID) > 80 {
		httpx.ErrorJSON(w, r, httpx.NewError(400, "invalid_outlet", "Choose an outlet."))
		return
	}
	outlet, err := s.Store.GetOutlet(r.Context(), req.OutletID)
	if err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	if outlet.OrgID != acc.OrgID {
		httpx.ErrorJSON(w, r, httpx.ErrNotFound)
		return
	}
	if req.Apply {
		allowed, err := s.Store.EntitlementOK(r.Context(), acc.OrgID)
		if err != nil {
			httpx.ErrorJSON(w, r, err)
			return
		}
		if !allowed {
			httpx.ErrorJSON(w, r, httpx.NewError(402, "subscription_expired", "Renew the subscription before importing dishes."))
			return
		}
	}
	items, err := menuimport.ParseMerchantCSV(req.CSV)
	if err != nil {
		httpx.ErrorJSON(w, r, httpx.NewError(400, "invalid_menu_csv", err.Error()))
		return
	}
	// Bind apply to the exact file and outlet this owner previewed. Current
	// duplicates are rechecked transactionally at apply time.
	mac := hmac.New(sha256.New, s.Auth.Secret)
	_, _ = fmt.Fprintf(mac, "menu-import-v1\n%q\n%q\n%q\n%s", acc.ID, acc.OrgID, req.OutletID, req.CSV)
	token := hex.EncodeToString(mac.Sum(nil))
	if req.Apply && !hmac.Equal([]byte(req.PreviewToken), []byte(token)) {
		httpx.ErrorJSON(w, r, httpx.NewError(409, "menu_preview_required", "Preview this file for this outlet before importing."))
		return
	}
	result, err := s.Store.MerchantMenuImport(r.Context(), acc.OrgID, req.OutletID, items, req.Apply)
	if err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	if req.Apply && result.New > 0 {
		s.publish(r, "menu.changed", req.OutletID, map[string]string{"resource": "menu"})
	}
	if req.Apply {
		token = ""
	}
	w.Header().Set("Cache-Control", "no-store")
	httpx.JSON(w, http.StatusOK, struct {
		store.MerchantImportResult
		PreviewToken string `json:"preview_token,omitempty"`
	}{result, token})
}
