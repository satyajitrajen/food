package store

import (
	"context"
	"database/sql"
	"time"

	"foodpos/backend/internal/httpx"
)

// Pickup tokens reuse the stable ORD- number allocated by the outlet's
// transactional order counter. Imported orders have an IMP- prefix.
type CounterTicket struct {
	OrderID   string    `json:"order_id"`
	Token     string    `json:"token"`
	CreatedAt time.Time `json:"created_at"`
	Status    string    `json:"status"`
}

const counterWindow = 24 * time.Hour

// A live KOT with any outstanding work blocks the whole pickup. An item
// outside the completed KOTs (including a cancelled KOT) needs confirmation
// at the counter. This also covers paid express sales with no KOT.
const counterFacts = `SELECT o.id, o.order_number AS token, o.created_at,
		(o.status = 'completed' AND o.paid_at IS NOT NULL) AS paid,
		p.manual_ready_at IS NOT NULL AS manual_ready, p.collected_at IS NOT NULL AS collected,
		EXISTS (SELECT 1 FROM kots k WHERE k.order_id = o.id AND k.status IN ('new', 'preparing')) AS kitchen_wait,
		EXISTS (SELECT 1 FROM kots k WHERE k.order_id = o.id AND k.status = 'ready') AS kitchen_ready,
		EXISTS (SELECT 1 FROM order_items i WHERE i.order_id = o.id AND i.is_cancelled = 0 AND
			NOT EXISTS (SELECT 1 FROM kot_items ki JOIN kots k ON k.id = ki.kot_id
				WHERE k.order_id = o.id AND k.status IN ('ready', 'served') AND ki.order_item_id = i.id)) AS needs_counter
	FROM orders o LEFT JOIN counter_pickups p ON p.order_id = o.id
	WHERE o.outlet_id = ? AND o.created_at >= ? AND o.type = 'takeaway'
		AND o.status NOT IN ('cancelled', 'refunded') AND o.order_number ~ '^ORD-[0-9]+$'
		AND EXISTS (SELECT 1 FROM order_items i WHERE i.order_id = o.id AND i.is_cancelled = 0)`

const counterStatus = `CASE
	WHEN collected THEN 'collected'
	WHEN kitchen_wait THEN 'preparing'
	WHEN NOT paid THEN 'awaiting_payment'
	WHEN manual_ready OR (NOT needs_counter AND kitchen_ready) THEN 'ready'
	WHEN NOT needs_counter THEN 'collected'
	ELSE 'needs_ready'
END`

func (s *Store) ListCounterTickets(ctx context.Context, outletID string, now time.Time) ([]CounterTicket, error) {
	rows, err := s.DB.QueryContext(ctx, `WITH facts AS (`+counterFacts+`),
		tickets AS (SELECT id, token, created_at, `+counterStatus+` AS status FROM facts)
		SELECT id, token, created_at, status FROM tickets WHERE status <> 'collected'
		ORDER BY created_at, id`, outletID, TimeStr(now.Add(-counterWindow)))
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	tickets := []CounterTicket{}
	for rows.Next() {
		var t CounterTicket
		var created string
		if err := rows.Scan(&t.OrderID, &t.Token, &created, &t.Status); err != nil {
			return nil, err
		}
		t.CreatedAt = ParseTime(created)
		tickets = append(tickets, t)
	}
	return tickets, rows.Err()
}

func (s *Store) ListReadyCounterTokens(ctx context.Context, outletID string, now time.Time) ([]string, error) {
	// Select the token only: the customer display must never serialize orders,
	// staff names, or even the actionable fields from the staff queue.
	rows, err := s.DB.QueryContext(ctx, `WITH facts AS (`+counterFacts+`)
		SELECT token FROM facts WHERE (`+counterStatus+`) = 'ready' ORDER BY created_at, id`,
		outletID, TimeStr(now.Add(-counterWindow)))
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	tokens := []string{}
	for rows.Next() {
		var token string
		if err := rows.Scan(&token); err != nil {
			return nil, err
		}
		tokens = append(tokens, token)
	}
	return tokens, rows.Err()
}

// SetCounterTicketStatus locks the same order used by ordinary payment,
// edits, refunds and KOT changes. Retries of a successful action are safe.
// Collect updates the kitchen tickets too, so both workflows agree on handoff.
func (s *Store) SetCounterTicketStatus(ctx context.Context, outletID, orderID, status string, now time.Time) ([]string, error) {
	var served []string
	err := s.withTx(ctx, func(tx *sql.Tx) error {
		var locked string
		err := tx.QueryRowContext(ctx, `SELECT id FROM orders WHERE outlet_id = ? AND id = ? FOR UPDATE`,
			outletID, orderID).Scan(&locked)
		if err == sql.ErrNoRows {
			return httpx.ErrNotFound
		}
		if err != nil {
			return err
		}
		var current string
		err = tx.QueryRowContext(ctx, `WITH facts AS (`+counterFacts+` AND o.id = ?)
			SELECT `+counterStatus+` FROM facts`, outletID, TimeStr(now.Add(-counterWindow)), orderID).Scan(&current)
		if err == sql.ErrNoRows {
			return httpx.ErrNotFound
		}
		if err != nil || current == status {
			return err
		}
		switch {
		case status == "ready" && current == "needs_ready":
			_, err = tx.ExecContext(ctx, `INSERT INTO counter_pickups (order_id, manual_ready_at) VALUES (?, ?)
				ON CONFLICT (order_id) DO UPDATE SET manual_ready_at = EXCLUDED.manual_ready_at`, orderID, TimeStr(now))
			return err
		case status == "collected" && current == "ready":
			if _, err := tx.ExecContext(ctx, `INSERT INTO counter_pickups (order_id, collected_at) VALUES (?, ?)
				ON CONFLICT (order_id) DO UPDATE SET collected_at = EXCLUDED.collected_at`, orderID, TimeStr(now)); err != nil {
				return err
			}
			rows, err := tx.QueryContext(ctx, `UPDATE kots SET status = 'served' WHERE order_id = ?
				AND status = 'ready' RETURNING id`, orderID)
			if err != nil {
				return err
			}
			defer rows.Close()
			for rows.Next() {
				var id string
				if err := rows.Scan(&id); err != nil {
					return err
				}
				served = append(served, id)
			}
			return rows.Err()
		default:
			return httpx.NewError(409, "counter_state_changed", "This pickup is not eligible for that action. Refresh the queue.")
		}
	})
	return served, err
}

func (s *Store) SaveCounterDisplay(ctx context.Context, outletID, hash string, now, expires time.Time) error {
	return s.withTx(ctx, func(tx *sql.Tx) error {
		if _, err := tx.ExecContext(ctx, `DELETE FROM counter_displays WHERE expires_at <= ?`, TimeStr(now)); err != nil {
			return err
		}
		_, err := tx.ExecContext(ctx, `INSERT INTO counter_displays (token_hash, outlet_id, expires_at) VALUES (?, ?, ?)`,
			hash, outletID, TimeStr(expires))
		return err
	})
}

func (s *Store) CounterDisplayOutlet(ctx context.Context, hash string, now time.Time) (string, error) {
	var outlet string
	err := s.DB.QueryRowContext(ctx, `SELECT outlet_id FROM counter_displays WHERE token_hash = ? AND expires_at > ?`,
		hash, TimeStr(now)).Scan(&outlet)
	if err == sql.ErrNoRows {
		return "", httpx.ErrUnauthorized
	}
	return outlet, err
}
