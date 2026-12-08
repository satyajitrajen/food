package store

import (
	"context"
	"database/sql"
	"time"

	"foodpos/backend/internal/httpx"
	"foodpos/backend/internal/models"
)

// DailyClose reads the outlet and every reporting ledger in a single
// repeatable-read snapshot. day is a calendar date, or empty for outlet today.
func (s *Store) DailyClose(ctx context.Context, orgID, outletID, day string) (*models.DailyClose, error) {
	tx, err := s.DB.BeginTx(ctx, &sql.TxOptions{Isolation: sql.LevelRepeatableRead, ReadOnly: true})
	if err != nil {
		return nil, err
	}
	defer tx.Rollback()

	rep := &models.DailyClose{
		OutletID:        outletID,
		RefundsByMethod: map[string]int64{},
		Cash:            models.DailyCloseCash{ClosedShifts: []models.DailyCloseShift{}},
		CurrentOpenBills: []models.DailyCloseBill{},
	}
	err = tx.QueryRowContext(ctx, `SELECT name, timezone, transaction_timestamp()
		FROM outlets WHERE id = ? AND org_id = ?`, outletID, orgID).
		Scan(&rep.OutletName, &rep.Timezone, &rep.CapturedAt)
	if err == sql.ErrNoRows {
		return nil, httpx.ErrNotFound
	}
	if err != nil {
		return nil, err
	}
	loc, err := time.LoadLocation(rep.Timezone)
	if err != nil || rep.Timezone == "" || rep.Timezone == "Local" {
		loc = time.UTC
	}
	rep.Timezone = loc.String()
	rep.CapturedAt = rep.CapturedAt.In(loc)
	rep.OutletToday = rep.CapturedAt.Format(time.DateOnly)
	if day == "" {
		day = rep.OutletToday
	}
	date, err := time.Parse(time.DateOnly, day)
	if err != nil || date.Year() < 1 || date.Format(time.DateOnly) != day || day > rep.OutletToday {
		return nil, httpx.NewError(400, "invalid_date", "Choose a business date in YYYY-MM-DD format, no later than outlet today")
	}
	rep.BusinessDate = day
	start := time.Date(date.Year(), date.Month(), date.Day(), 0, 0, 0, 0, loc)
	next := date.AddDate(0, 0, 1)
	end := time.Date(next.Year(), next.Month(), next.Day(), 0, 0, 0, 0, loc)
	args := windowArgs(outletID, start, end)

	if err := tx.QueryRowContext(ctx,
		`SELECT COALESCE(SUM(o.grand_total_paise),0), COUNT(*) FROM orders o WHERE `+allPaidWindow,
		args...).Scan(&rep.GrossSalesPaise, &rep.PaidOrderCount); err != nil {
		return nil, err
	}
	if err := fillDailyCloseRefunds(ctx, tx, rep, args); err != nil {
		return nil, err
	}
	rep.NetSalesPaise = rep.GrossSalesPaise - rep.RefundsPaise
	if err := fillDailyCloseCash(ctx, tx, rep, loc, args); err != nil {
		return nil, err
	}
	if err := fillDailyCloseOpenBills(ctx, tx, rep); err != nil {
		return nil, err
	}
	if err := tx.Commit(); err != nil {
		return nil, err
	}
	return rep, nil
}

func fillDailyCloseRefunds(ctx context.Context, tx *sql.Tx, rep *models.DailyClose, args []any) error {
	// Match migration 023 for refunds without allocations: the historical
	// booking used the explicit override or scalar method; an ambiguous
	// original-method split is digital, not an invented cash/UPI/card leg.
	// Inconsistent partial or over-allocated data is kept reconcilable without
	// guessing: report the unaccounted portion (or entire over-allocated
	// refund) as unknown. Each refund always contributes its ledger amount.
	rows, err := tx.QueryContext(ctx, `
		WITH daily_refunds AS (
			SELECT r.id, r.amount_paise, r.mode, o.payment_method
			FROM refunds r JOIN orders o ON o.id = r.order_id AND o.outlet_id = r.outlet_id
			WHERE r.outlet_id = ? AND r.ts >= ? AND r.ts < ?
		), allocated AS (
			SELECT a.refund_id, a.method, a.amount_paise,
				SUM(a.amount_paise) OVER (PARTITION BY a.refund_id) AS allocated_paise
			FROM refund_allocations a JOIN daily_refunds r ON r.id = a.refund_id
		), allocation_totals AS (
			SELECT DISTINCT refund_id, allocated_paise FROM allocated
		), payouts AS (
			SELECT a.method, a.amount_paise FROM allocated a
			JOIN daily_refunds r ON r.id = a.refund_id WHERE a.allocated_paise <= r.amount_paise
			UNION ALL
			SELECT CASE
				WHEN a.allocated_paise IS NOT NULL THEN 'unknown'
				WHEN r.payment_method = 'credit' THEN CASE WHEN r.mode = 'original' THEN 'credit' ELSE 'digital' END
				WHEN r.mode IN ('cash', 'upi') THEN r.mode
				WHEN r.mode = 'original' AND r.payment_method IN ('cash', 'upi', 'card') THEN r.payment_method
				ELSE 'digital'
			END, r.amount_paise - CASE WHEN a.allocated_paise < r.amount_paise THEN a.allocated_paise ELSE 0 END
			FROM daily_refunds r LEFT JOIN allocation_totals a ON a.refund_id = r.id
			WHERE a.allocated_paise IS DISTINCT FROM r.amount_paise
		)
		SELECT method, SUM(amount_paise) FROM payouts GROUP BY method`, args...)
	if err != nil {
		return err
	}
	defer rows.Close()
	for rows.Next() {
		var method string
		var amount int64
		if err := rows.Scan(&method, &amount); err != nil {
			return err
		}
		rep.RefundsByMethod[method] = amount
		rep.RefundsPaise += amount
	}
	return rows.Err()
}

func fillDailyCloseCash(ctx context.Context, tx *sql.Tx, rep *models.DailyClose, loc *time.Location, args []any) error {
	// A count belongs to when the shift closed, even if it opened on an
	// earlier business day. Never add an open drawer to historical close cash.
	rows, err := tx.QueryContext(ctx, `SELECT `+shiftCols+` FROM shifts WHERE outlet_id = ? AND (
		(status = 'closed' AND closed_at >= ? AND closed_at < ?)
		OR (status = 'open' AND ?))
		ORDER BY closed_at, id`, append(args, rep.BusinessDate == rep.OutletToday)...)
	if err != nil {
		return err
	}
	defer rows.Close()
	var expected, counted int64
	for rows.Next() {
		sh, err := scanShift(rows)
		if err != nil {
			return err
		}
		row := models.DailyCloseShift{ID: sh.ID, ExpectedPaise: sh.ExpectedCash()}
		if sh.Status == "open" {
			rep.Cash.CurrentShift = &row
			continue
		}
		if sh.ClosedAt != nil {
			closedAt := sh.ClosedAt.In(loc)
			row.ClosedAt = &closedAt
		}
		if sh.CountedPaise != nil {
			row.CountedPaise = sh.CountedPaise
			variance := *sh.CountedPaise - row.ExpectedPaise
			row.VariancePaise = &variance
			expected += row.ExpectedPaise
			counted += *sh.CountedPaise
			rep.Cash.CountedShiftCount++
		}
		rep.Cash.ClosedShifts = append(rep.Cash.ClosedShifts, row)
	}
	if rep.Cash.CountedShiftCount > 0 {
		variance := counted - expected
		rep.Cash.ExpectedPaise = &expected
		rep.Cash.CountedPaise = &counted
		rep.Cash.VariancePaise = &variance
	}
	return rows.Err()
}

func fillDailyCloseOpenBills(ctx context.Context, tx *sql.Tx, rep *models.DailyClose) error {
	// Order items and totals are mutable and have no end-of-day version.
	// Return only what is open now, regardless of which day was selected.
	rows, err := tx.QueryContext(ctx, `SELECT id, order_number, type, status, COALESCE(table_number, ''), grand_total_paise
		FROM orders WHERE outlet_id = ? AND status IN ('received','preparing','ready','served','billing')
		ORDER BY created_at, id`, rep.OutletID)
	if err != nil {
		return err
	}
	defer rows.Close()
	for rows.Next() {
		var bill models.DailyCloseBill
		if err := rows.Scan(&bill.ID, &bill.Number, &bill.Type, &bill.Status, &bill.TableNumber, &bill.TotalPaise); err != nil {
			return err
		}
		rep.OpenBillTotalPaise += bill.TotalPaise
		rep.CurrentOpenBills = append(rep.CurrentOpenBills, bill)
	}
	return rows.Err()
}
