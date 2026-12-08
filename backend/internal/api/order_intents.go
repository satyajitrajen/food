package api

import (
	"crypto/sha256"
	"encoding/hex"
	"net/http"
	"regexp"
	"strings"

	"foodpos/backend/internal/httpx"
	"foodpos/backend/internal/store"
)

var validOrderIntent = regexp.MustCompile(`^intent-v1-[0-9a-f]{32}$`)

func orderIntentKey(r *http.Request, kind, outletID string) (string, error) {
	raw := r.Header.Get("Idempotency-Key")
	if !validOrderIntent.MatchString(raw) {
		return "", httpx.NewError(400, "invalid_intent", "A valid order intent is required")
	}
	c, ok := claimsFrom(r)
	if !ok {
		return "", httpx.ErrUnauthorized
	}
	sum := sha256.Sum256([]byte(strings.Join([]string{
		c.OrgID, c.ActorID, outletID, pathID(r, "id"), kind, raw,
	}, "\x00")))
	return hex.EncodeToString(sum[:]), nil
}

func (s *Server) withOrderIdempotency(w http.ResponseWriter, r *http.Request, kind string,
	produce func(*http.Request) (int, any, error),
) {
	if !strings.HasSuffix(r.URL.Path, "/submit") {
		// Existing clients and pending legacy outbox entries keep their replay
		// protocol and namespaces.
		s.withIdempotency(w, r, func() (int, any, error) { return produce(r) })
		return
	}
	o, err := s.loadOrderForCaller(r, pathID(r, "id"))
	if err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	key, err := orderIntentKey(r, kind, o.OutletID)
	if err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	code, payload, err := produce(r.WithContext(store.WithOrderIntent(r.Context(), key)))
	if err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	httpx.JSON(w, code, payload)
}

func (s *Server) resolveOrderIntent(kind string) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		o, err := s.loadOrderForCaller(r, pathID(r, "id"))
		if err != nil {
			httpx.ErrorJSON(w, r, err)
			return
		}
		key, err := orderIntentKey(r, kind, o.OutletID)
		if err != nil {
			httpx.ErrorJSON(w, r, err)
			return
		}
		applied, resultID, err := s.Store.ResolveOrderIntent(r.Context(), key)
		if err != nil {
			httpx.ErrorJSON(w, r, err)
			return
		}
		if !applied {
			httpx.JSON(w, http.StatusOK, map[string]any{"status": "not_applied"})
			return
		}
		var data any
		if kind == "kot" {
			data, err = s.Store.GetKOT(r.Context(), resultID)
		} else {
			data, err = s.Store.GetOrder(r.Context(), o.ID)
		}
		if err != nil {
			httpx.ErrorJSON(w, r, err)
			return
		}
		httpx.JSON(w, http.StatusOK, map[string]any{"status": "applied", "data": data})
	}
}
