package store

import (
	"context"
	"database/sql"
	"math"
	"net/http"
	"strconv"
	"strings"
	"time"

	"foodpos/backend/internal/httpx"
	"foodpos/backend/internal/models"
)

// ---- Shifts ----

func scanShift(row interface{ Scan(...any) error }) (*models.Shift, error) {
	sh := &models.Shift{}
	var closedAt, openingNotes, counted, closingNotes sql.NullString
	var startedAt string
	var status string
	if err := row.Scan(&sh.ID, &sh.OutletID, &sh.StaffID, &sh.StaffName, &startedAt, &closedAt,
		&sh.OpeningPaise, &openingNotes, &sh.CashSales, &sh.UPIsales, &sh.CardSales,
		&sh.RefundsCash, &sh.RefundsDigital, &sh.Expenses, &sh.CashIn, &sh.CashOut,
		&counted, &closingNotes, &status); err != nil {
		return nil, err
	}
	sh.StartedAt = ParseTime(startedAt)
	if closedAt.Valid {
		t := ParseTime(closedAt.String)
		sh.ClosedAt = &t
	}
	sh.OpeningNotes = nullIfEmpty(openingNotes)
	if counted.Valid {
		v := parsePaise(counted.String)
		sh.CountedPaise = &v
	}
	sh.ClosingNotes = nullIfEmpty(closingNotes)
	sh.Status = status
	return sh, nil
}

func parsePaise(s string) int64 {
	var v int64
	for i := 0; i < len(s); i++ {
		if s[i] < '0' || s[i] > '9' {
			continue
		}
		v = v*10 + int64(s[i]-'0')
	}
	return v
}

const shiftCols = `id, outlet_id, staff_id, staff_name, started_at, closed_at,
		opening_paise, opening_notes, cash_sales, upi_sales, card_sales, refunds_cash, refunds_digital,
		expenses, cash_in, cash_out, counted_paise, closing_notes, status`

func (s *Store) GetCurrentShift(ctx context.Context, outletID string) (*models.Shift, error) {
	row := s.DB.QueryRowContext(ctx, `SELECT `+shiftCols+` FROM shifts WHERE outlet_id = ? AND status = 'open'`, outletID)
	sh, err := scanShift(row)
	if err == sql.ErrNoRows {
		return nil, nil
	}
	return sh, err
}

func (s *Store) GetShift(ctx context.Context, id string) (*models.Shift, error) {
	row := s.DB.QueryRowContext(ctx, `SELECT `+shiftCols+` FROM shifts WHERE id = ?`, id)
	sh, err := scanShift(row)
	if err == sql.ErrNoRows {
		return nil, httpx.ErrNotFound
	}
	return sh, err
}

func (s *Store) ListShifts(ctx context.Context, outletID string, limit int) ([]models.Shift, error) {
	if limit <= 0 || limit > 500 {
		limit = 50
	}
	rows, err := s.DB.QueryContext(ctx, `SELECT `+shiftCols+` FROM shifts WHERE outlet_id = ?
		ORDER BY started_at DESC LIMIT ?`, outletID, limit)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []models.Shift{}
	for rows.Next() {
		sh, err := scanShift(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, *sh)
	}
	return out, rows.Err()
}

func (s *Store) OpenShift(ctx context.Context, outletID, staffID, staffName string, req models.ShiftOpenReq) (*models.Shift, error) {
	id := NewID("sh")
	var opened *models.Shift
	err := s.withTx(ctx, func(tx *sql.Tx) error {
		var err error
		opened, err = scanShift(tx.QueryRowContext(ctx, `INSERT INTO shifts (id, outlet_id, staff_id, staff_name, started_at,
			opening_paise, opening_notes, status) VALUES (?, ?, ?, ?, ?, ?, ?, 'open') RETURNING `+shiftCols,
			id, outletID, staffID, staffName, TimeStr(Now()), req.OpeningPaise, req.Notes))
		if err != nil {
			return err
		}
		return saveDenominations(ctx, tx, id, "open", req.Denominations)
	})
	if err != nil {
		return nil, err
	}
	return opened, nil
}

func saveDenominations(ctx context.Context, tx *sql.Tx, shiftID, kind string, d *models.CashDenominations) error {
	if d == nil {
		return nil
	}
	_, err := tx.ExecContext(ctx, `INSERT INTO shift_denominations (shift_id, kind, d500, d200, d100, d50, d20, d10, coins_paise)
		VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
		ON CONFLICT (shift_id, kind) DO UPDATE SET
			d500 = EXCLUDED.d500, d200 = EXCLUDED.d200, d100 = EXCLUDED.d100,
			d50 = EXCLUDED.d50, d20 = EXCLUDED.d20, d10 = EXCLUDED.d10, coins_paise = EXCLUDED.coins_paise`,
		shiftID, kind, d.D500, d.D200, d.D100, d.D50, d.D20, d.D10, d.CoinsPaise)
	return err
}

// CloseShift never resolves "current" from the outlet: the count belongs to
// the shift on the cashier's form, even if a different shift has since opened.
func (s *Store) CloseShift(ctx context.Context, outletID string, req models.ShiftCloseReq) (*models.Shift, error) {
	var closed *models.Shift
	err := s.withTx(ctx, func(tx *sql.Tx) error {
		var err error
		closed, err = scanShift(tx.QueryRowContext(ctx, `UPDATE shifts SET closed_at = ?, counted_paise = ?, closing_notes = ?, status = 'closed'
			WHERE id = ? AND outlet_id = ? AND status = 'open' RETURNING `+shiftCols,
			TimeStr(Now()), req.CountedPaise, req.Notes, req.ShiftID, outletID))
		if err == sql.ErrNoRows {
			return httpx.NewError(409, "shift_changed", "This shift is no longer open here. Start a new count for the current shift.")
		}
		if err != nil {
			return err
		}
		return saveDenominations(ctx, tx, req.ShiftID, "close", req.Denominations)
	})
	if err != nil {
		return nil, err
	}
	return closed, nil
}

// ---- Cash movements ----

// AddCashMove records a drawer movement on the outlet's OPEN shift. The
// shift row is locked so the cash-out ≤ expected-drawer check and the
// balance update cannot interleave with a concurrent move or payment.
func (s *Store) AddCashMove(ctx context.Context, outletID, staffID, staffName, moveType string, amount int64, reason string, reference *string, at *time.Time) (*models.CashTransaction, error) {
	id := NewID("cx")
	ts := Now()
	if at != nil && !at.IsZero() {
		// Client-supplied ledger timestamp (backdated within the shift);
		// the shift totals always update regardless.
		ts = *at
	}
	var shiftID string
	err := s.withTx(ctx, func(tx *sql.Tx) error {
		sh, err := scanShift(tx.QueryRowContext(ctx, `SELECT `+shiftCols+` FROM shifts
			WHERE outlet_id = ? AND status = 'open' FOR UPDATE`, outletID))
		if err == sql.ErrNoRows {
			return httpx.NewError(409, "no_open_shift", "Open a shift before cash movements")
		}
		if err != nil {
			return err
		}
		shiftID = sh.ID
		if moveType == "cash_out" && amount > sh.ExpectedCash() {
			return httpx.NewError(400, "insufficient_drawer", "Cash out exceeds the expected drawer balance")
		}
		if _, err := tx.ExecContext(ctx, `INSERT INTO cash_transactions (id, shift_id, type, amount, reason, reference, staff_id, staff_name, ts)
			VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)`, id, sh.ID, moveType, amount, reason, reference, staffID, staffName, TimeStr(ts)); err != nil {
			return err
		}
		col := "cash_in"
		if moveType == "cash_out" {
			col = "cash_out"
		}
		_, err = tx.ExecContext(ctx, `UPDATE shifts SET `+col+` = `+col+` + ? WHERE id = ?`, amount, sh.ID)
		return err
	})
	if err != nil {
		return nil, err
	}
	return &models.CashTransaction{
		ID: id, ShiftID: shiftID, Type: moveType, Amount: amount, Reason: reason,
		Reference: reference, StaffID: &staffID, StaffName: &staffName, Ts: &ts,
	}, nil
}

// ---- Expenses ----

const expenseCols = `id, outlet_id, title, category, amount, method, vendor, reference, note, ts, created_by`

// ListExpenses returns expenses dated in [from, to) (nil = unbounded).
func (s *Store) ListExpenses(ctx context.Context, outletID string, from, to *time.Time) ([]models.Expense, error) {
	q := `SELECT ` + expenseCols + ` FROM expenses WHERE outlet_id = ?`
	args := []any{outletID}
	if from != nil {
		q += ` AND ts >= ?`
		args = append(args, TimeStr(*from))
	}
	if to != nil {
		q += ` AND ts < ?`
		args = append(args, TimeStr(*to))
	}
	q += ` ORDER BY ts DESC LIMIT 500`
	rows, err := s.DB.QueryContext(ctx, q, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []models.Expense{}
	for rows.Next() {
		var e models.Expense
		var vendor, reference, note, createdBy sql.NullString
		var ts string
		if err := rows.Scan(&e.ID, &e.OutletID, &e.Title, &e.Category, &e.Amount, &e.Method,
			&vendor, &reference, &note, &ts, &createdBy); err != nil {
			return nil, err
		}
		e.Vendor = nullIfEmpty(vendor)
		e.Reference = nullIfEmpty(reference)
		e.Note = nullIfEmpty(note)
		e.CreatedBy = nullIfEmpty(createdBy)
		e.Ts = ParseTime(ts)
		out = append(out, e)
	}
	return out, rows.Err()
}

// IsCashMethod reports whether an expense/payment method moves drawer cash.
func IsCashMethod(m string) bool { return strings.EqualFold(strings.TrimSpace(m), "cash") }

// CreateExpense records an expense; a cash expense is booked onto the open
// shift's drawer in the same transaction and remembers that shift_id so a
// later delete reverses the right drawer. Returns the booked shift id ("" if
// none).
func (s *Store) CreateExpense(ctx context.Context, outletID string, req models.ExpenseCreate, createdBy *string) (*models.Expense, string, error) {
	if req.Amount <= 0 {
		return nil, "", httpx.ErrInvalidAmount
	}
	id := NewID("exp")
	now := Now()
	var shiftID sql.NullString
	err := s.withTx(ctx, func(tx *sql.Tx) error {
		if IsCashMethod(req.Method) {
			err := tx.QueryRowContext(ctx, `SELECT id FROM shifts WHERE outlet_id = ? AND status = 'open' FOR UPDATE`, outletID).Scan(&shiftID)
			if err != nil && err != sql.ErrNoRows {
				return err
			}
		}
		if _, err := tx.ExecContext(ctx, `INSERT INTO expenses (id, outlet_id, title, category, amount, method, vendor, reference, note, ts, created_by, shift_id)
			VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
			id, outletID, req.Title, req.Category, req.Amount, req.Method, req.Vendor, req.Reference, req.Note, TimeStr(now), createdBy, shiftID); err != nil {
			return err
		}
		if shiftID.Valid {
			_, err := tx.ExecContext(ctx, `UPDATE shifts SET expenses = expenses + ? WHERE id = ?`, req.Amount, shiftID.String)
			return err
		}
		return nil
	})
	if err != nil {
		return nil, "", err
	}
	return &models.Expense{ID: id, OutletID: outletID, Title: req.Title, Category: req.Category,
		Amount: req.Amount, Method: req.Method, Vendor: req.Vendor, Reference: req.Reference,
		Note: req.Note, Ts: now, CreatedBy: createdBy}, shiftID.String, nil
}

func (s *Store) GetExpense(ctx context.Context, id string) (*models.Expense, error) {
	e, _, err := s.getExpense(ctx, s.DB, id, false)
	return e, err
}

func (s *Store) getExpense(ctx context.Context, q Querier, id string, forUpdate bool) (*models.Expense, string, error) {
	e := &models.Expense{}
	var vendor, reference, note, createdBy, shiftID sql.NullString
	var ts string
	query := `SELECT ` + expenseCols + `, shift_id FROM expenses WHERE id = ?`
	if forUpdate {
		query += ` FOR UPDATE`
	}
	err := q.QueryRowContext(ctx, query, id).
		Scan(&e.ID, &e.OutletID, &e.Title, &e.Category, &e.Amount, &e.Method, &vendor, &reference, &note, &ts, &createdBy, &shiftID)
	if err == sql.ErrNoRows {
		return nil, "", httpx.ErrNotFound
	}
	if err != nil {
		return nil, "", err
	}
	if vendor.Valid {
		e.Vendor = &vendor.String
	}
	if reference.Valid {
		e.Reference = &reference.String
	}
	if note.Valid {
		e.Note = &note.String
	}
	if createdBy.Valid {
		e.CreatedBy = &createdBy.String
	}
	e.Ts = ParseTime(ts)
	return e, shiftID.String, nil
}

// DeleteExpense removes an expense and, for a cash expense that hit a
// drawer, reverses it against THAT expense's own shift (not whichever shift
// happens to be open now). Legacy rows without shift_id reverse nothing.
// Returns the reversed shift id ("" if none).
func (s *Store) DeleteExpense(ctx context.Context, id string) (*models.Expense, string, error) {
	var e *models.Expense
	var shiftID string
	err := s.withTx(ctx, func(tx *sql.Tx) error {
		var err error
		e, shiftID, err = s.getExpense(ctx, tx, id, true)
		if err != nil {
			return err
		}
		if _, err := tx.ExecContext(ctx, `DELETE FROM expenses WHERE id = ?`, id); err != nil {
			return err
		}
		if shiftID != "" && IsCashMethod(e.Method) {
			_, err := tx.ExecContext(ctx, `UPDATE shifts SET expenses = GREATEST(0, expenses - ?) WHERE id = ?`, e.Amount, shiftID)
			return err
		}
		return nil
	})
	return e, shiftID, err
}

// SumExpensesBetween sums expenses dated within [from, to). Timestamps are
// fixed-width UTC strings (store.TimeStr), so text comparison is chronological.
func (s *Store) SumExpensesBetween(ctx context.Context, outletID string, from, to time.Time) (int64, error) {
	var sum int64
	err := s.DB.QueryRowContext(ctx, `SELECT COALESCE(SUM(amount),0) FROM expenses WHERE outlet_id = ? AND ts >= ? AND ts < ?`,
		outletID, TimeStr(from), TimeStr(to)).Scan(&sum)
	return sum, err
}

// ExpensesByCategory sums expenses per category within [from, to).
func (s *Store) ExpensesByCategory(ctx context.Context, outletID string, from, to time.Time) (map[string]int64, error) {
	rows, err := s.DB.QueryContext(ctx, `SELECT category, COALESCE(SUM(amount),0) FROM expenses
		WHERE outlet_id = ? AND ts >= ? AND ts < ? GROUP BY category`, outletID, TimeStr(from), TimeStr(to))
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := map[string]int64{}
	for rows.Next() {
		var cat string
		var sum int64
		if err := rows.Scan(&cat, &sum); err != nil {
			return nil, err
		}
		out[cat] = sum
	}
	return out, rows.Err()
}

// ---- Customers ----

func (s *Store) ListCustomers(ctx context.Context, outletID, q string) ([]models.Customer, error) {
	query := `SELECT id, outlet_id, name, phone_norm, email, address, visits, lifetime_spend, outstanding_paise, last_visit
	          FROM customers WHERE outlet_id = ? AND is_deleted = 0`
	args := []any{outletID}
	if q != "" {
		query += ` AND (name LIKE ? OR phone_norm LIKE ?)`
		like := "%" + q + "%"
		args = append(args, like, like)
	}
	query += ` ORDER BY lifetime_spend DESC LIMIT 200`
	rows, err := s.DB.QueryContext(ctx, query, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []models.Customer{}
	for rows.Next() {
		var c models.Customer
		var email, address, lastVisit sql.NullString
		if err := rows.Scan(&c.ID, &c.OutletID, &c.Name, &c.PhoneNorm, &email, &address,
			&c.Visits, &c.LifetimeSpend, &c.Outstanding, &lastVisit); err != nil {
			return nil, err
		}
		c.Email = nullIfEmpty(email)
		c.Address = nullIfEmpty(address)
		if lastVisit.Valid {
			t := ParseTime(lastVisit.String)
			c.LastVisit = &t
		}
		out = append(out, c)
	}
	return out, rows.Err()
}

func (s *Store) CreateCustomer(ctx context.Context, outletID string, req models.CustomerCreate) (*models.Customer, error) {
	norm := NormalizePhone(req.Phone)
	if norm == "" || req.Name == "" {
		return nil, httpx.NewError(400, "invalid_customer", "Name and phone are required")
	}
	id := NewID("c")
	var email, address any
	if req.Email != nil {
		email = *req.Email
	}
	if req.Address != nil {
		address = *req.Address
	}
	// A removed customer with the same phone comes back instead of clashing
	// with the (outlet, phone) unique key.
	err := s.DB.QueryRowContext(ctx, `INSERT INTO customers (id, outlet_id, name, phone_norm, email, address)
		VALUES (?, ?, ?, ?, ?, ?)
		ON CONFLICT (outlet_id, phone_norm) DO UPDATE SET name = EXCLUDED.name, email = EXCLUDED.email,
		  address = EXCLUDED.address, is_deleted = 0
		  WHERE customers.is_deleted = 1
		RETURNING id`, id, outletID, req.Name, norm, email, address).Scan(&id)
	if err == sql.ErrNoRows {
		return nil, httpx.NewError(409, "customer_exists", "A customer with this phone already exists")
	}
	if err != nil {
		return nil, err
	}
	return &models.Customer{ID: id, OutletID: outletID, Name: req.Name, PhoneNorm: norm,
		Email: req.Email, Address: req.Address}, nil
}

// ---- Inventory ----

func (s *Store) ListInventory(ctx context.Context, outletID string, lowOnly bool) ([]models.InventoryItem, error) {
	q := `SELECT id, outlet_id, name, unit, stock, min_stock, cost_paise, batch_no, rack_no, purchased_at FROM inventory_items WHERE outlet_id = ? AND is_deleted = 0`
	if lowOnly {
		q += ` AND stock <= min_stock`
	}
	q += ` ORDER BY name`
	rows, err := s.DB.QueryContext(ctx, q, outletID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []models.InventoryItem{}
	for rows.Next() {
		i, err := scanInventoryItem(rows)
		if err != nil {
			return nil, err
		}
		out = append(out, *i)
	}
	return out, rows.Err()
}

// Shared scan so every inventory read (list, adjust re-select, intake echo)
// carries the provenance columns consistently.
func scanInventoryItem(sc interface{ Scan(...any) error }) (*models.InventoryItem, error) {
	var i models.InventoryItem
	var batch, rack sql.NullString
	var purchased sql.NullString
	if err := sc.Scan(&i.ID, &i.OutletID, &i.Name, &i.Unit, &i.Stock, &i.MinStock, &i.CostPaise,
		&batch, &rack, &purchased); err != nil {
		return nil, err
	}
	i.BatchNo = nullIfEmpty(batch)
	i.RackNo = nullIfEmpty(rack)
	if purchased.Valid && purchased.String != "" {
		t := ParseTime(purchased.String)
		i.PurchasedAt = &t
	}
	return &i, nil
}

func (s *Store) AdjustStock(ctx context.Context, outletID, itemID string, delta float64, reason, staffID, staffName string) (*models.InventoryItem, error) {
	if delta == 0 || math.IsNaN(delta) || math.IsInf(delta, 0) {
		return nil, httpx.NewError(400, "invalid_delta", "Delta must be non-zero")
	}
	var item *models.InventoryItem
	err := s.withTx(ctx, func(tx *sql.Tx) error {
		// Relative update: concurrent adjustments compose instead of
		// overwriting each other (read-modify-write lost updates). A decrease
		// larger than the stock is rejected rather than clamped, so the
		// logged delta always equals the real change (audit trail).
		res, err := tx.ExecContext(ctx, `UPDATE inventory_items SET stock = stock + ? WHERE id = ? AND outlet_id = ? AND is_deleted = 0 AND stock + ? >= 0`,
			delta, itemID, outletID, delta)
		if err != nil {
			return err
		}
		if n, _ := res.RowsAffected(); n == 0 {
			var exists int
			if err := tx.QueryRowContext(ctx, `SELECT COUNT(*) FROM inventory_items WHERE id = ? AND outlet_id = ? AND is_deleted = 0`,
				itemID, outletID).Scan(&exists); err != nil {
				return err
			}
			if exists == 0 {
				return httpx.ErrNotFound
			}
			return httpx.NewError(http.StatusConflict, "insufficient_stock", "Cannot remove more than the available stock")
		}
		if _, err := tx.ExecContext(ctx, `INSERT INTO stock_adjustments (id, item_id, delta, reason, staff_id, staff_name, ts)
			VALUES (?, ?, ?, ?, ?, ?, ?)`, NewID("sa"), itemID, delta, reason, staffID, staffName, TimeStr(Now())); err != nil {
			return err
		}
		item, err = scanInventoryItem(tx.QueryRowContext(ctx,
			`SELECT id, outlet_id, name, unit, stock, min_stock, cost_paise, batch_no, rack_no, purchased_at FROM inventory_items WHERE id = ?`, itemID))
		return err
	})
	return item, err
}

// purchasedStr formats an optional timestamp for TEXT storage ("" = NULL).
func purchasedStr(t *time.Time) string {
	if t == nil {
		return ""
	}
	return TimeStr(*t)
}

func (s *Store) CreateInventoryItem(ctx context.Context, outletID string, item models.InventoryItem) (*models.InventoryItem, error) {
	id := NewID("inv")
	_, err := s.DB.ExecContext(ctx, `INSERT INTO inventory_items (id, outlet_id, name, unit, stock, min_stock, cost_paise, batch_no, rack_no, purchased_at)
		VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`, id, outletID, item.Name, item.Unit, item.Stock, item.MinStock, item.CostPaise,
		item.BatchNo, item.RackNo, purchasedStr(item.PurchasedAt))
	if err != nil {
		return nil, err
	}
	item.ID = id
	return &item, nil
}

// ---- Suppliers & Purchases ----

func (s *Store) ListSuppliers(ctx context.Context, outletID string) ([]map[string]any, error) {
	rows, err := s.DB.QueryContext(ctx, `SELECT id, name, mobile, email, category, outstanding FROM suppliers WHERE outlet_id = ? AND is_deleted = 0`, outletID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []map[string]any{}
	for rows.Next() {
		var id, name, mobile string
		var email, category sql.NullString
		var outstanding int64
		if err := rows.Scan(&id, &name, &mobile, &email, &category, &outstanding); err != nil {
			return nil, err
		}
		out = append(out, map[string]any{"id": id, "name": name, "mobile": mobile,
			"email": nullIfEmpty(email), "category": nullIfEmpty(category), "outstanding_paise": outstanding})
	}
	return out, rows.Err()
}

func (s *Store) ListPurchases(ctx context.Context, outletID string) ([]map[string]any, error) {
	rows, err := s.DB.QueryContext(ctx, `SELECT id, invoice_no, supplier_name, ts, total_paise, status, summary
		FROM purchases WHERE outlet_id = ? ORDER BY ts DESC LIMIT 200`, outletID)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []map[string]any{}
	for rows.Next() {
		var id, invoiceNo, supplierName, ts, status, summary string
		var total int64
		if err := rows.Scan(&id, &invoiceNo, &supplierName, &ts, &total, &status, &summary); err != nil {
			return nil, err
		}
		out = append(out, map[string]any{"id": id, "invoice_no": invoiceNo, "supplier_name": supplierName,
			"ts": ts, "total_paise": total, "status": status, "summary": summary})
	}
	return out, rows.Err()
}

func (s *Store) CreateSupplier(ctx context.Context, outletID string, req models.SupplierCreate) (*models.Supplier, error) {
	if req.Name == "" {
		return nil, httpx.NewError(400, "invalid_supplier", "Supplier name is required")
	}
	id := NewID("sup")
	var email, category any
	if req.Email != nil {
		email = *req.Email
	}
	if req.Category != nil {
		category = *req.Category
	}
	_, err := s.DB.ExecContext(ctx, `INSERT INTO suppliers (id, outlet_id, name, mobile, email, category, outstanding)
		VALUES (?, ?, ?, ?, ?, ?, 0)`, id, outletID, req.Name, req.Mobile, email, category)
	if err != nil {
		return nil, err
	}
	return &models.Supplier{ID: id, OutletID: outletID, Name: req.Name, Mobile: req.Mobile,
		Email: req.Email, Category: req.Category}, nil
}

// CreateSupplierPayment records a direct payout against a supplier's
// outstanding due and reduces the balance atomically. Cash payouts are NOT
// auto-posted to the drawer here — the client records the drawer leg via its
// expense/cash-move flow (single source of truth for shift math).
func (s *Store) CreateSupplierPayment(ctx context.Context, outletID, supplierID string, req models.SupplierPaymentCreate, staffID, staffName string) (*models.SupplierPayment, *models.Supplier, error) {
	if req.Amount <= 0 {
		return nil, nil, httpx.ErrInvalidAmount
	}
	switch req.Method {
	case "cash", "upi", "bank_transfer":
	default:
		return nil, nil, httpx.NewError(400, "invalid_method", "method must be cash, upi or bank_transfer")
	}
	ts := Now()
	if req.At != nil && !req.At.IsZero() {
		ts = *req.At
	}
	id := NewID("spay")
	var name string
	err := s.withTx(ctx, func(tx *sql.Tx) error {
		var outstanding int64
		err := tx.QueryRowContext(ctx, `SELECT name, outstanding FROM suppliers WHERE id = ? AND outlet_id = ? FOR UPDATE`,
			supplierID, outletID).Scan(&name, &outstanding)
		if err == sql.ErrNoRows {
			return httpx.NewError(400, "invalid_supplier", "Supplier not found in this outlet")
		}
		if err != nil {
			return err
		}
		// Balance check + decrement in one statement under the row lock.
		res, err := tx.ExecContext(ctx,
			`UPDATE suppliers SET outstanding = outstanding - ? WHERE id = ? AND outstanding >= ?`, req.Amount, supplierID, req.Amount)
		if err != nil {
			return err
		}
		if n, _ := res.RowsAffected(); n == 0 {
			return httpx.NewError(400, "exceeds_due", "Payment exceeds the outstanding due")
		}
		_, err = tx.ExecContext(ctx,
			`INSERT INTO supplier_payments (id, outlet_id, supplier_id, supplier_name, amount, method, reference, staff_id, staff_name, ts)
			 VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
			id, outletID, supplierID, name, req.Amount, req.Method, req.Reference, staffID, staffName, TimeStr(ts))
		return err
	})
	if err != nil {
		return nil, nil, err
	}
	pay := &models.SupplierPayment{
		ID: id, OutletID: outletID, SupplierID: supplierID, SupplierName: name,
		Amount: req.Amount, Method: req.Method, Reference: req.Reference,
		StaffID: &staffID, StaffName: &staffName, Ts: ts,
	}
	updated, err := s.GetSupplier(ctx, supplierID)
	if err != nil {
		return nil, nil, err
	}
	return pay, updated, nil
}

// ListSupplierPayments returns the payout ledger for a supplier, newest first.
func (s *Store) ListSupplierPayments(ctx context.Context, outletID, supplierID string, limit int) ([]models.SupplierPayment, error) {
	q := `SELECT id, outlet_id, supplier_id, supplier_name, amount, method, reference, staff_id, staff_name, ts
	      FROM supplier_payments WHERE outlet_id = ?`
	args := []any{outletID}
	if supplierID != "" {
		q += ` AND supplier_id = ?`
		args = append(args, supplierID)
	}
	if limit <= 0 {
		limit = 200
	}
	q += ` ORDER BY ts DESC LIMIT ?`
	args = append(args, limit)
	rows, err := s.DB.QueryContext(ctx, q, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []models.SupplierPayment{}
	for rows.Next() {
		var p models.SupplierPayment
		var reference sql.NullString
		var staffID, staffName sql.NullString
		var ts string
		if err := rows.Scan(&p.ID, &p.OutletID, &p.SupplierID, &p.SupplierName, &p.Amount,
			&p.Method, &reference, &staffID, &staffName, &ts); err != nil {
			return nil, err
		}
		p.Reference = nullIfEmpty(reference)
		p.StaffID = nullIfEmpty(staffID)
		p.StaffName = nullIfEmpty(staffName)
		p.Ts = ParseTime(ts)
		out = append(out, p)
	}
	return out, rows.Err()
}

// GetSupplier resolves one supplier row (used after payment for server truth).
func (s *Store) GetSupplier(ctx context.Context, id string) (*models.Supplier, error) {
	var sup models.Supplier
	var email, category sql.NullString
	err := s.DB.QueryRowContext(ctx,
		`SELECT id, outlet_id, name, mobile, email, category, outstanding FROM suppliers WHERE id = ?`, id).
		Scan(&sup.ID, &sup.OutletID, &sup.Name, &sup.Mobile, &email, &category, &sup.Outstanding)
	if err == sql.ErrNoRows {
		return nil, httpx.ErrNotFound
	}
	if err != nil {
		return nil, err
	}
	sup.Email = nullIfEmpty(email)
	sup.Category = nullIfEmpty(category)
	return &sup, nil
}

// ListCashTransactions returns the recent cash-move ledger across all shifts
// of an outlet (manager audit view).
func (s *Store) ListCashTransactions(ctx context.Context, outletID string, limit int) ([]models.CashTransaction, error) {
	if limit <= 0 {
		limit = 200
	}
	rows, err := s.DB.QueryContext(ctx,
		`SELECT cx.id, cx.shift_id, cx.type, cx.amount, cx.reason, cx.reference, cx.staff_id, cx.staff_name, cx.ts
		 FROM cash_transactions cx JOIN shifts sh ON sh.id = cx.shift_id
		 WHERE sh.outlet_id = ? ORDER BY cx.ts DESC LIMIT ?`, outletID, limit)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []models.CashTransaction{}
	for rows.Next() {
		var t models.CashTransaction
		var reference sql.NullString
		var staffID, staffName sql.NullString
		var ts sql.NullString
		if err := rows.Scan(&t.ID, &t.ShiftID, &t.Type, &t.Amount, &t.Reason, &reference, &staffID, &staffName, &ts); err != nil {
			return nil, err
		}
		t.Reference = nullIfEmpty(reference)
		t.StaffID = nullIfEmpty(staffID)
		t.StaffName = nullIfEmpty(staffName)
		if ts.Valid && ts.String != "" {
			parsed := ParseTime(ts.String)
			t.Ts = &parsed
		}
		out = append(out, t)
	}
	return out, rows.Err()
}

// CreatePurchase records a purchase and, for each line with an inventory
// item, posts stock intake through the adjustment log. A `pending` purchase
// increases the supplier's outstanding balance.
func (s *Store) CreatePurchase(ctx context.Context, outletID string, req models.PurchaseCreate, staffID, staffName string) (*models.Purchase, error) {
	if req.InvoiceNo == "" {
		return nil, httpx.NewError(400, "invalid_purchase", "invoice_no is required")
	}
	if req.TotalPaise < 0 {
		return nil, httpx.ErrInvalidAmount
	}
	if req.Status != "paid" && req.Status != "pending" {
		return nil, httpx.NewError(400, "invalid_status", "status must be paid or pending")
	}
	for _, line := range req.Items {
		if !(line.Qty > 0) || math.IsInf(line.Qty, 0) {
			return nil, httpx.NewError(400, "invalid_quantity", "Purchase line quantity must be greater than zero")
		}
		if line.UnitCostPaise < 0 {
			return nil, httpx.ErrInvalidAmount
		}
	}
	supplierName := ""
	supplierID := req.SupplierID
	if supplierID != nil && *supplierID != "" {
		var name string
		err := s.DB.QueryRowContext(ctx, `SELECT name FROM suppliers WHERE id = ? AND outlet_id = ? AND is_deleted = 0`, *supplierID, outletID).Scan(&name)
		if err == sql.ErrNoRows {
			return nil, httpx.NewError(400, "invalid_supplier", "Supplier not found in this outlet")
		}
		if err != nil {
			return nil, err
		}
		supplierName = name
	} else {
		supplierID = nil
	}

	summary := buildPurchaseSummary(req.Items)
	id := NewID("pur")
	ts := Now()
	if req.PurchasedAt != nil && !req.PurchasedAt.IsZero() {
		ts = *req.PurchasedAt
	}

	tx, err := s.DB.BeginTx(ctx, nil)
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback() }()

	if _, err := tx.ExecContext(ctx, `INSERT INTO purchases (id, outlet_id, invoice_no, supplier_id, supplier_name, ts, total_paise, status, summary)
		VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)`,
		id, outletID, req.InvoiceNo, supplierID, supplierName, TimeStr(ts), req.TotalPaise, req.Status, summary); err != nil {
		return nil, err
	}
	for _, line := range req.Items {
		var stock float64
		var name string
		err := tx.QueryRowContext(ctx, `SELECT stock, name FROM inventory_items WHERE id = ? AND outlet_id = ? AND is_deleted = 0`, line.InventoryItemID, outletID).Scan(&stock, &name)
		if err == sql.ErrNoRows {
			return nil, httpx.NewError(400, "invalid_item", "Inventory item not found in this outlet")
		}
		if err != nil {
			return nil, err
		}
		displayName := line.Name
		if displayName == "" {
			displayName = name
		}
		if _, err := tx.ExecContext(ctx, `UPDATE inventory_items SET stock = stock + ?, cost_paise = ? WHERE id = ?`,
			line.Qty, line.UnitCostPaise, line.InventoryItemID); err != nil {
			return nil, err
		}
		if _, err := tx.ExecContext(ctx, `INSERT INTO stock_adjustments (id, item_id, delta, reason, staff_id, staff_name, ts)
			VALUES (?, ?, ?, ?, ?, ?, ?)`,
			NewID("sa"), line.InventoryItemID, line.Qty, "Purchase "+req.InvoiceNo, staffID, staffName, TimeStr(ts)); err != nil {
			return nil, err
		}
	}
	if supplierID != nil && req.Status == "pending" {
		if _, err := tx.ExecContext(ctx, `UPDATE suppliers SET outstanding = outstanding + ? WHERE id = ?`, req.TotalPaise, *supplierID); err != nil {
			return nil, err
		}
	}
	if err := tx.Commit(); err != nil {
		return nil, err
	}
	return &models.Purchase{
		ID: id, OutletID: outletID, InvoiceNo: req.InvoiceNo, SupplierID: supplierID,
		SupplierName: supplierName, Ts: ts, TotalPaise: req.TotalPaise,
		Status: req.Status, Summary: summary, Items: req.Items,
	}, nil
}

// PatchPurchaseStatus is the pending→paid settlement: it reduces the
// supplier's outstanding balance by the purchase total.
func (s *Store) PatchPurchaseStatus(ctx context.Context, purchaseID, newStatus string) (*models.Purchase, error) {
	p, err := s.getPurchaseRow(ctx, purchaseID)
	if err != nil {
		return nil, err
	}
	if p.Status == newStatus {
		return p, nil
	}
	if p.Status == "paid" && newStatus == "pending" {
		return nil, httpx.NewError(409, "invalid_state", "A paid purchase cannot go back to pending")
	}
	tx, err := s.DB.BeginTx(ctx, nil)
	if err != nil {
		return nil, err
	}
	defer func() { _ = tx.Rollback() }()
	res, err := tx.ExecContext(ctx, `UPDATE purchases SET status = ? WHERE id = ? AND status = ?`, newStatus, purchaseID, p.Status)
	if err != nil {
		return nil, err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		return nil, httpx.ErrConflict
	}
	if p.SupplierID != nil {
		if newStatus == "paid" {
			if _, err := tx.ExecContext(ctx, `UPDATE suppliers SET outstanding = GREATEST(0, outstanding - ?) WHERE id = ?`, p.TotalPaise, *p.SupplierID); err != nil {
				return nil, err
			}
		} else if _, err := tx.ExecContext(ctx, `UPDATE suppliers SET outstanding = outstanding + ? WHERE id = ?`, p.TotalPaise, *p.SupplierID); err != nil {
			return nil, err
		}
	}
	if err := tx.Commit(); err != nil {
		return nil, err
	}
	p.Status = newStatus
	return p, nil
}

func (s *Store) GetPurchase(ctx context.Context, id string) (*models.Purchase, error) {
	return s.getPurchaseRow(ctx, id)
}

func (s *Store) getPurchaseRow(ctx context.Context, id string) (*models.Purchase, error) {
	var p models.Purchase
	var supplierID, ts string
	var supplierName, status, summary string
	err := s.DB.QueryRowContext(ctx, `SELECT id, outlet_id, invoice_no, supplier_id, supplier_name, ts, total_paise, status, summary
		FROM purchases WHERE id = ?`, id).
		Scan(&p.ID, &p.OutletID, &p.InvoiceNo, &supplierID, &supplierName, &ts, &p.TotalPaise, &status, &summary)
	if err == sql.ErrNoRows {
		return nil, httpx.ErrNotFound
	}
	if err != nil {
		return nil, err
	}
	if supplierID != "" {
		p.SupplierID = &supplierID
	}
	p.SupplierName = supplierName
	p.Status = status
	p.Summary = summary
	p.Ts = ParseTime(ts)
	return &p, nil
}

func buildPurchaseSummary(items []models.PurchaseLine) string {
	if len(items) == 0 {
		return ""
	}
	parts := make([]string, 0, len(items))
	for _, it := range items {
		name := it.Name
		if name == "" {
			name = it.InventoryItemID
		}
		parts = append(parts, strconv.FormatFloat(it.Qty, 'f', -1, 64)+" x "+name)
	}
	return strings.Join(parts, ", ")
}

// ---- Stock adjustment log ----

func (s *Store) ListStockAdjustments(ctx context.Context, outletID, itemID string, limit int) ([]models.StockAdjustmentEntry, error) {
	q := `SELECT sa.id, sa.item_id, i.name, sa.delta, sa.reason, sa.staff_id, sa.staff_name, sa.ts
	      FROM stock_adjustments sa JOIN inventory_items i ON i.id = sa.item_id
	      WHERE i.outlet_id = ?`
	args := []any{outletID}
	if itemID != "" {
		q += ` AND sa.item_id = ?`
		args = append(args, itemID)
	}
	if limit <= 0 {
		limit = 100
	}
	q += ` ORDER BY sa.ts DESC LIMIT ?`
	args = append(args, limit)
	rows, err := s.DB.QueryContext(ctx, q, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []models.StockAdjustmentEntry{}
	for rows.Next() {
		var e models.StockAdjustmentEntry
		var staffID, staffName sql.NullString
		var ts string
		if err := rows.Scan(&e.ID, &e.ItemID, &e.ItemName, &e.Delta, &e.Reason, &staffID, &staffName, &ts); err != nil {
			return nil, err
		}
		if staffID.Valid {
			e.StaffID = &staffID.String
		}
		if staffName.Valid {
			e.StaffName = &staffName.String
		}
		e.Ts = ParseTime(ts)
		out = append(out, e)
	}
	return out, rows.Err()
}

// ---- Customer credit (FR-C1) ----

// BookCustomerCredit records a credit sale (outstanding up) or settlement
// (outstanding down) and appends the audit log row.
func (s *Store) BookCustomerCredit(ctx context.Context, outletID, customerID, kind string, amount int64, reason, staffID, staffName string) (*models.Customer, error) {
	if amount <= 0 {
		return nil, httpx.ErrInvalidAmount
	}
	if kind != "sale" && kind != "settlement" {
		return nil, httpx.NewError(400, "invalid_type", "kind must be sale or settlement")
	}
	if reason == "" {
		return nil, httpx.NewError(400, "missing_reason", "A reason is required for credit movements")
	}
	if err := s.withTx(ctx, func(tx *sql.Tx) error {
		return bookCreditTx(ctx, tx, outletID, customerID, kind, amount, reason, staffID, staffName)
	}); err != nil {
		return nil, err
	}
	return s.GetCustomerByID(ctx, outletID, customerID)
}

// bookCreditTx moves a customer's outstanding balance relatively (sale +,
// settlement −) with the overdraw check in the same statement, and appends
// the audit row — so concurrent bookings compose instead of overwriting.
func bookCreditTx(ctx context.Context, tx *sql.Tx, outletID, customerID, kind string, amount int64, reason, staffID, staffName string) error {
	delta := amount
	if kind == "settlement" {
		delta = -amount
	}
	res, err := tx.ExecContext(ctx, `UPDATE customers SET outstanding_paise = outstanding_paise + ?
		WHERE id = ? AND outlet_id = ? AND outstanding_paise + ? >= 0`, delta, customerID, outletID, delta)
	if err != nil {
		return err
	}
	if n, _ := res.RowsAffected(); n == 0 {
		var exists int
		if err := tx.QueryRowContext(ctx, `SELECT COUNT(*) FROM customers WHERE id = ? AND outlet_id = ? AND is_deleted = 0`, customerID, outletID).
			Scan(&exists); err != nil {
			return err
		}
		if exists == 0 {
			return httpx.ErrNotFound
		}
		return httpx.NewError(400, "settlement_exceeds_outstanding",
			"Settlement exceeds the customer's outstanding balance")
	}
	_, err = tx.ExecContext(ctx, `INSERT INTO customer_credit_log (id, outlet_id, customer_id, kind, amount_paise, reason, staff_id, staff_name, ts)
		VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)`, NewID("ccl"), outletID, customerID, kind, amount, reason, staffID, staffName, TimeStr(Now()))
	return err
}

func (s *Store) GetCustomerByID(ctx context.Context, outletID, id string) (*models.Customer, error) {
	var c models.Customer
	var email, address, lastVisit sql.NullString
	err := s.DB.QueryRowContext(ctx, `SELECT id, outlet_id, name, phone_norm, email, address, visits, lifetime_spend, outstanding_paise, last_visit
		FROM customers WHERE id = ? AND outlet_id = ?`, id, outletID).
		Scan(&c.ID, &c.OutletID, &c.Name, &c.PhoneNorm, &email, &address, &c.Visits, &c.LifetimeSpend, &c.Outstanding, &lastVisit)
	if err == sql.ErrNoRows {
		return nil, httpx.ErrNotFound
	}
	if err != nil {
		return nil, err
	}
	c.Email = nullIfEmpty(email)
	c.Address = nullIfEmpty(address)
	if lastVisit.Valid {
		t := ParseTime(lastVisit.String)
		c.LastVisit = &t
	}
	return &c, nil
}

func (s *Store) ListCustomerCreditLog(ctx context.Context, outletID, customerID string, limit int) ([]models.CustomerCreditEntry, error) {
	if limit <= 0 {
		limit = 100
	}
	rows, err := s.DB.QueryContext(ctx, `SELECT id, outlet_id, customer_id, kind, amount_paise, reason, staff_id, staff_name, ts
		FROM customer_credit_log WHERE outlet_id = ? AND customer_id = ? ORDER BY ts DESC LIMIT ?`, outletID, customerID, limit)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []models.CustomerCreditEntry{}
	for rows.Next() {
		var e models.CustomerCreditEntry
		var staffID, staffName sql.NullString
		var ts string
		if err := rows.Scan(&e.ID, &e.OutletID, &e.CustomerID, &e.Kind, &e.Amount, &e.Reason, &staffID, &staffName, &ts); err != nil {
			return nil, err
		}
		if staffID.Valid {
			e.StaffID = &staffID.String
		}
		if staffName.Valid {
			e.StaffName = &staffName.String
		}
		e.Ts = ParseTime(ts)
		out = append(out, e)
	}
	return out, rows.Err()
}
