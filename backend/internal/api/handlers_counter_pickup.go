package api

import (
	_ "embed"
	"encoding/hex"
	"net/http"
	"strings"
	"time"

	"foodpos/backend/internal/auth"
	"foodpos/backend/internal/httpx"
	"foodpos/backend/internal/store"
)

func (s *Server) handleCounterTickets(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "no-store")
	now := store.Now()
	tickets, err := s.Store.ListCounterTickets(r.Context(), outletScope(r), now)
	if err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	httpx.JSON(w, http.StatusOK, map[string]any{"tickets": tickets, "server_time": now})
}

func (s *Server) handleSetCounterTicket(w http.ResponseWriter, r *http.Request) {
	var body struct {
		Status string `json:"status"`
	}
	if err := httpx.Decode(r, &body); err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	if body.Status != "ready" && body.Status != "collected" {
		httpx.ErrorJSON(w, r, httpx.NewError(400, "bad_pickup_status", "Choose ready or collected"))
		return
	}
	outlet := outletScope(r)
	served, err := s.Store.SetCounterTicketStatus(r.Context(), outlet, pathID(r, "id"), body.Status, store.Now())
	if err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	for _, id := range served {
		if kot, err := s.Store.GetKOT(r.Context(), id); err == nil {
			s.publish(r, "kot.updated", outlet, kot)
		}
	}
	w.WriteHeader(http.StatusNoContent)
}

const counterDisplayTTL = 12 * time.Hour

func (s *Server) handleCreateCounterDisplay(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "no-store")
	now := store.Now()
	expires := now.Add(counterDisplayTTL)
	token, hash := auth.NewRefreshToken()
	if err := s.Store.SaveCounterDisplay(r.Context(), outletScope(r), hash, now, expires); err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	// Fragments never travel in HTTP requests or access logs. The standalone
	// page presents this dedicated read-only capability in a request header.
	httpx.JSON(w, http.StatusCreated, map[string]any{"path": "/pickup#" + token, "expires_at": expires})
}

func (s *Server) handleCounterDisplayState(w http.ResponseWriter, r *http.Request) {
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("Referrer-Policy", "no-referrer")
	token := strings.TrimPrefix(r.Header.Get("Authorization"), "Bearer ")
	if len(token) != 64 || token == r.Header.Get("Authorization") {
		httpx.ErrorJSON(w, r, httpx.ErrUnauthorized)
		return
	}
	if _, err := hex.DecodeString(token); err != nil {
		httpx.ErrorJSON(w, r, httpx.ErrUnauthorized)
		return
	}
	now := store.Now()
	outlet, err := s.Store.CounterDisplayOutlet(r.Context(), auth.HashToken(token), now)
	if err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	tokens, err := s.Store.ListReadyCounterTokens(r.Context(), outlet, now)
	if err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	httpx.JSON(w, http.StatusOK, map[string]any{"tokens": tokens})
}

//go:embed counter_display.html
var counterDisplayHTML []byte

//go:embed counter_display.js
var counterDisplayJS []byte

func (s *Server) handleCounterDisplayPage(w http.ResponseWriter, _ *http.Request) {
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	w.Header().Set("Referrer-Policy", "no-referrer")
	w.Header().Set("X-Content-Type-Options", "nosniff")
	w.Header().Set("Content-Security-Policy", "default-src 'none'; script-src 'self'; style-src 'unsafe-inline'; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'")
	_, _ = w.Write(counterDisplayHTML)
}

func (s *Server) handleCounterDisplayScript(w http.ResponseWriter, _ *http.Request) {
	w.Header().Set("Content-Type", "text/javascript; charset=utf-8")
	w.Header().Set("Cache-Control", "no-cache")
	w.Header().Set("X-Content-Type-Options", "nosniff")
	_, _ = w.Write(counterDisplayJS)
}
