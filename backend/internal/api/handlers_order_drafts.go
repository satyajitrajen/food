package api

import (
	"database/sql"
	"errors"
	"net/http"
	"sort"
	"strings"
	"unicode/utf8"

	"foodpos/backend/internal/httpx"
	"foodpos/backend/internal/models"
	"foodpos/backend/internal/service"
	"foodpos/backend/internal/store"
)

// Keep in sync with lib/core/drafts/order_draft.dart.
const (
	draftMaxLines    = 100
	draftMaxQuantity = 999
	draftMaxItemID   = 128
)

type draftLine struct {
	MenuItemID string `json:"menu_item_id"`
	Quantity   int    `json:"quantity"`
	UnitPaise  *int64 `json:"reviewed_unit_paise"`
}

func (s *Server) handleSubmitOrderDraft(w http.ResponseWriter, r *http.Request) {
	outletID := outletScope(r)
	if outletID == "" {
		httpx.ErrorJSON(w, r, httpx.NewError(400, "missing_outlet", "outlet_id is required"))
		return
	}
	c, ok := claimsFrom(r)
	if !ok {
		httpx.ErrorJSON(w, r, httpx.ErrUnauthorized)
		return
	}
	key, err := orderIntentKey(r, "draft", outletID)
	if err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	var req struct {
		Lines []draftLine `json:"lines"`
	}
	if err := httpx.Decode(r, &req); err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	if len(req.Lines) == 0 || len(req.Lines) > draftMaxLines {
		httpx.ErrorJSON(w, r, httpx.NewError(400, "invalid_draft", "A draft needs 1–100 different items"))
		return
	}
	seen := make(map[string]bool, len(req.Lines))
	for _, line := range req.Lines {
		id := line.MenuItemID
		if id == "" || utf8.RuneCountInString(id) > draftMaxItemID || strings.TrimSpace(id) != id ||
			hasHiddenChars(id, false) || seen[id] || line.Quantity < 1 ||
			line.Quantity > draftMaxQuantity || line.UnitPaise == nil || *line.UnitPaise < 0 {
			httpx.ErrorJSON(w, r, httpx.NewError(400, "invalid_draft_line",
				"Each draft line needs a different menu item, a quantity of 1–999 and a reviewed price"))
			return
		}
		seen[id] = true
	}

	ctx := store.WithOrderIntent(r.Context(), key)
	st, err := s.Store.GetSettings(ctx, outletID)
	if errors.Is(err, httpx.ErrNotFound) {
		defaults := models.DefaultSettings(outletID)
		st = &defaults
	} else if err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	now := store.Now()
	order := &models.Order{
		ID: store.NewID("ord"), OutletID: outletID, Type: "takeaway", Status: "received",
		WaiterID: strPtr(c.ActorID), WaiterName: strPtr(c.Name), GuestCount: 1,
		TaxPercent: st.GSTPercent, IsTaxInclusive: st.IsGSTInclusive, PackagingPaise: st.PackagingPaise,
		CreatedAt: now, UpdatedAt: now,
	}
	// Consistent lock order across counters; keep the reviewed item order in
	// the cart itself.
	ids := make([]string, 0, len(seen))
	for id := range seen {
		ids = append(ids, id)
	}
	sort.Strings(ids)
	err = s.Store.InsertDraftOrder(ctx, order, func(tx *sql.Tx) error {
		for _, id := range ids {
			if err := requireMenuAvailableForSale(ctx, tx, outletID, id); err != nil {
				return err
			}
		}
		for _, line := range req.Lines {
			menu, err := store.MenuItemInTx(ctx, tx, line.MenuItemID)
			if err != nil {
				return err
			}
			if len(menu.Variants) > 0 || len(menu.ModifierGroups) > 0 {
				return httpx.NewError(409, "draft_item_options", menu.Name+" now needs options. Use the regular order screen for it.")
			}
			item, err := buildOrderItem(menu, models.OrderItemAdd{MenuItemID: menu.ID, Quantity: line.Quantity})
			if err != nil {
				return err
			}
			if item.UnitPaise != *line.UnitPaise {
				return httpx.NewError(409, "draft_price_changed", menu.Name+" has a new price. Refresh the menu and review the draft.")
			}
			order.Items = append(order.Items, *item)
		}
		service.ApplyBilling(order)
		return nil
	})
	if err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	s.publish(r, "order.updated", outletID, order)
	httpx.JSON(w, http.StatusCreated, order)
}

// Resolution cannot create a sale. It fences late arrivals even if the
// subscription is now expired, and returns only this actor's scoped result.
func (s *Server) handleResolveOrderDraft(w http.ResponseWriter, r *http.Request) {
	key, err := orderIntentKey(r, "draft", outletScope(r))
	if err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	applied, id, err := s.Store.ResolveOrderIntent(r.Context(), key)
	if err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	if !applied {
		httpx.JSON(w, http.StatusOK, map[string]string{"status": "not_applied"})
		return
	}
	order, err := s.loadOrderForCaller(r, id)
	if err != nil {
		httpx.ErrorJSON(w, r, err)
		return
	}
	httpx.JSON(w, http.StatusOK, map[string]any{"status": "applied", "data": order})
}
