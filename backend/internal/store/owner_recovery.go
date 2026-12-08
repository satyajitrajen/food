package store

import (
	"context"
	"database/sql"

	"foodpos/backend/internal/httpx"
)

// ActiveOrgCode returns the code already in use, without disrupting any
// terminals that depend on it. Legacy organizations may not have a code.
func (s *Store) ActiveOrgCode(ctx context.Context, orgID string) (string, error) {
	var code string
	err := s.DB.QueryRowContext(ctx, `SELECT code FROM org_codes WHERE org_id = ? AND active = 1
		ORDER BY created_at DESC, code DESC LIMIT 1`, orgID).Scan(&code)
	if err == sql.ErrNoRows {
		return "", nil
	}
	return code, err
}

// RecoverOwnerPIN targets only the protected, org-wide POS administrator
// provisioned for the owner. Never guess which account to reset in legacy
// data that has no protected administrator or has more than one.
func (s *Store) RecoverOwnerPIN(ctx context.Context, orgID, newHash string, matchesPIN func(string) bool) (string, error) {
	var ownerID string
	err := s.withTx(ctx, func(tx *sql.Tx) error {
		rows, err := tx.QueryContext(ctx, `SELECT id, pin_hash,
			CASE WHEN is_protected = 1 AND role = 'admin' AND outlet_id IS NULL THEN 1 ELSE 0 END
			FROM staff WHERE org_id = ? AND is_active = 1 ORDER BY id FOR UPDATE`, orgID)
		if err != nil {
			return err
		}
		defer rows.Close()
		var otherHashes []string
		ownerCount := 0
		for rows.Next() {
			var id, hash string
			var isOwner int
			if err := rows.Scan(&id, &hash, &isOwner); err != nil {
				return err
			}
			if isOwner == 1 {
				ownerCount++
				ownerID = id
			} else {
				otherHashes = append(otherHashes, hash)
			}
		}
		if err := rows.Err(); err != nil {
			return err
		}
		if ownerCount != 1 {
			return httpx.NewError(409, "owner_pos_unavailable", "The owner POS profile could not be identified. Contact support.")
		}
		for _, hash := range otherHashes {
			if matchesPIN(hash) {
				return httpx.NewError(409, "pin_taken", "This PIN is already used by another staff member. Choose a different PIN.")
			}
		}
		if _, err := tx.ExecContext(ctx, `UPDATE staff SET pin_hash = ? WHERE id = ? AND org_id = ?`, newHash, ownerID, orgID); err != nil {
			return err
		}
		now := TimeStr(Now())
		if _, err := tx.ExecContext(ctx, `UPDATE auth_refresh SET revoked_at = ?
			WHERE scope = 'staff' AND actor_id = ? AND revoked_at IS NULL`, now, ownerID); err != nil {
			return err
		}
		_, err = tx.ExecContext(ctx, `UPDATE refresh_tokens SET revoked_at = ?
			WHERE staff_id = ? AND revoked_at IS NULL`, now, ownerID)
		return err
	})
	return ownerID, err
}
