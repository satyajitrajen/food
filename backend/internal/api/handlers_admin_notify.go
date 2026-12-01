package api

import (
	"context"
	"encoding/json"
	"net/http"
	"strings"
	"time"
	"unicode/utf8"

	"foodpos/backend/internal/httpx"
)

// handleAdminNotify sends a push notification to every device registered to
// one organization (POST /api/v1/admin/orgs/{id}/notify {title, body}).
// The reply says how many devices Firebase accepted; delivery and reading are
// not knowable. Each send is written to the org's audit log.
func (s *Server) handleAdminNotify(w http.ResponseWriter, r *http.Request) {
	orgID := pathID(r, "id")
	var req struct {
		Title string `json:"title"`
		Body  string `json:"body"`
	}
	if err := httpx.Decode(r, &req); err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	req.Title, req.Body = strings.TrimSpace(req.Title), strings.TrimSpace(req.Body)
	if req.Title == "" || req.Body == "" {
		httpx.ErrorJSON(w, r, httpx.NewError(400, "invalid", "Enter a title and a message"))
		return
	}
	if utf8.RuneCountInString(req.Title) > 65 || utf8.RuneCountInString(req.Body) > 240 {
		httpx.ErrorJSON(w, r, httpx.NewError(400, "invalid", "Keep the title under 65 and the message under 240 characters"))
		return
	}
	if s.Notifier == nil || !s.Notifier.Enabled() {
		httpx.ErrorJSON(w, r, httpx.NewError(503, "push_disabled", "Push notifications are not configured on the server"))
		return
	}
	if _, err := s.Store.GetOrganization(r.Context(), orgID); err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	tokens, err := s.Store.ListDeviceTokensByOrg(r.Context(), orgID)
	if err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	if len(tokens) == 0 {
		httpx.ErrorJSON(w, r, httpx.NewError(409, "no_devices", "This organization has no phones registered for notifications"))
		return
	}
	ctx, cancel := context.WithTimeout(r.Context(), 20*time.Second)
	defer cancel()
	sent := s.Notifier.SendToTokens(ctx, tokens, req.Title, req.Body, map[string]string{"type": "admin_message"})
	meta, _ := json.Marshal(map[string]any{"title": req.Title, "body": req.Body, "devices": len(tokens), "accepted": sent, "by": s.adminActor(r)})
	_ = s.Store.Audit(r.Context(), orgID, "", "", "admin.notify", "org", orgID, string(meta))
	httpx.JSON(w, http.StatusOK, map[string]any{"devices": len(tokens), "sent": sent})
}
