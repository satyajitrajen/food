package store

import (
	"context"
	"database/sql"
	"strings"

	"foodpos/backend/internal/httpx"
	"foodpos/backend/internal/menuimport"
)

type MerchantImportRow struct {
	menuimport.MerchantItem
	Action string `json:"action"`
}

type MerchantImportResult struct {
	Rows    []MerchantImportRow `json:"rows"`
	New     int                 `json:"new"`
	Skipped int                 `json:"skipped"`
}

// MerchantMenuImport is add-only. Never restore deleted items, overwrite a
// live selling price, or replace variants during an owner CSV import.
func (s *Store) MerchantMenuImport(ctx context.Context, orgID, outletID string, items []menuimport.MerchantItem, apply bool) (MerchantImportResult, error) {
	result := MerchantImportResult{Rows: make([]MerchantImportRow, 0, len(items))}
	err := s.withTx(ctx, func(tx *sql.Tx) error {
		var id string
		err := tx.QueryRowContext(ctx, `SELECT id FROM outlets WHERE org_id = ? AND id = ? FOR UPDATE`, orgID, outletID).Scan(&id)
		if err == sql.ErrNoRows {
			return httpx.ErrNotFound
		}
		if err != nil {
			return err
		}

		categoryIDs := make(map[string]string)
		categories, err := tx.QueryContext(ctx, `SELECT id, name FROM menu_categories WHERE outlet_id = ? ORDER BY sort, id`, outletID)
		if err != nil {
			return err
		}
		for categories.Next() {
			var id, name string
			if err := categories.Scan(&id, &name); err != nil {
				categories.Close()
				return err
			}
			k := strings.ToLower(strings.TrimSpace(name))
			if _, seen := categoryIDs[k]; !seen {
				categoryIDs[k] = id
			}
		}
		categories.Close()
		if err := categories.Err(); err != nil {
			return err
		}

		type itemKey struct{ category, name string }
		existing := make(map[itemKey]bool)
		current, err := tx.QueryContext(ctx, `SELECT c.name, m.name FROM menu_items m
			JOIN menu_categories c ON c.id = m.category_id WHERE m.outlet_id = ?`, outletID)
		if err != nil {
			return err
		}
		for current.Next() {
			var category, name string
			if err := current.Scan(&category, &name); err != nil {
				current.Close()
				return err
			}
			existing[itemKey{strings.ToLower(strings.TrimSpace(category)), strings.ToLower(strings.TrimSpace(name))}] = true
		}
		current.Close()
		if err := current.Err(); err != nil {
			return err
		}

		for _, item := range items {
			k := itemKey{strings.ToLower(item.Category), strings.ToLower(item.Name)}
			if existing[k] {
				result.Rows = append(result.Rows, MerchantImportRow{item, "skip"})
				result.Skipped++
				continue
			}
			existing[k] = true
			result.Rows = append(result.Rows, MerchantImportRow{item, "add"})
			result.New++
			if !apply {
				continue
			}
			cat := categoryIDs[k.category]
			if cat == "" {
				cat = NewID("cat")
				if _, err := tx.ExecContext(ctx, `INSERT INTO menu_categories (id, outlet_id, name, sort) VALUES (?, ?, ?, 0)`, cat, outletID, item.Category); err != nil {
					return err
				}
				categoryIDs[k.category] = cat
			}
			if _, err := tx.ExecContext(ctx, `INSERT INTO menu_items
				(id, outlet_id, category_id, name, price_paise, is_veg, is_available)
				VALUES (?, ?, ?, ?, ?, ?, 1)`, NewID("m"), outletID, cat, item.Name, item.PricePaise, b2i(item.Vegetarian)); err != nil {
				return err
			}
		}
		return nil
	})
	return result, err
}
