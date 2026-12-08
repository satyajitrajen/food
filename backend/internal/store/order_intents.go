package store

import (
	"context"
	"database/sql"

	"foodpos/backend/internal/httpx"
)

type orderIntentContextKey struct{}

type orderIntent struct {
	key      string
	resultID string
}

// WithOrderIntent binds a recoverable, authenticated intent to the order
// mutation's database transaction. Other writes keep their existing behavior.
func WithOrderIntent(ctx context.Context, key string) context.Context {
	return context.WithValue(ctx, orderIntentContextKey{}, &orderIntent{key: key})
}

// setOrderIntentResult records the ticket created by FireKOT. Money recovery
// uses the authorized order itself; whether this intent ran is still decided
// by its own atomic record, never inferred from the order totals/status.
func setOrderIntentResult(ctx context.Context, resultID string) {
	if intent, ok := ctx.Value(orderIntentContextKey{}).(*orderIntent); ok {
		intent.resultID = resultID
	}
}

var errOrderIntentResolved = httpx.NewError(409, "intent_resolved", "This change was already resolved; check its status")

func reserveOrderIntent(ctx context.Context, tx *sql.Tx, key string) error {
	res, err := tx.ExecContext(ctx, `INSERT INTO order_intents (key, applied)
		VALUES (?, TRUE) ON CONFLICT (key) DO NOTHING`, key)
	if err != nil {
		return err
	}
	n, err := res.RowsAffected()
	if err != nil {
		return err
	}
	if n != 1 {
		return errOrderIntentResolved
	}
	return nil
}

// ResolveOrderIntent fences a possibly delayed request. A committed mutation
// wins, even if its HTTP response was lost. Otherwise we write a tombstone so
// a late arrival with that key can never apply after we report "not applied".
func (s *Store) ResolveOrderIntent(ctx context.Context, key string) (bool, string, error) {
	if _, err := s.DB.ExecContext(ctx, `INSERT INTO order_intents (key, applied)
		VALUES (?, FALSE) ON CONFLICT (key) DO NOTHING`, key); err != nil {
		return false, "", err
	}
	var applied bool
	var resultID string
	err := s.DB.QueryRowContext(ctx, `SELECT applied, result_id FROM order_intents WHERE key = ?`, key).
		Scan(&applied, &resultID)
	return applied, resultID, err
}
