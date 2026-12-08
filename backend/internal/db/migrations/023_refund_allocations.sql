-- Record the payout and the original tender balance it consumes separately.
-- An explicit cash/UPI override can consume another original tender.
CREATE TABLE IF NOT EXISTS refund_allocations (
    refund_id     TEXT NOT NULL REFERENCES refunds(id) ON DELETE CASCADE,
    source_method TEXT NOT NULL CHECK (source_method IN ('cash', 'upi', 'card', 'credit', 'unknown', 'legacy')),
    method        TEXT NOT NULL CHECK (method IN ('cash', 'upi', 'card', 'credit', 'digital')),
    amount_paise  INTEGER NOT NULL CHECK (amount_paise > 0),
    PRIMARY KEY (refund_id, source_method, method)
);

-- Preserve what was actually booked at the time. Old Original Method
-- refunds of a split without a cash scalar were booked entirely as digital;
-- do not guess a gateway or rewrite historical shift/drawer totals.
INSERT INTO refund_allocations (refund_id, source_method, method, amount_paise)
SELECT r.id, 'legacy',
    CASE
        WHEN o.payment_method = 'credit' THEN
            CASE WHEN r.mode = 'original' THEN 'credit' ELSE 'digital' END
        WHEN r.mode = 'cash' THEN 'cash'
        WHEN r.mode = 'upi' THEN 'upi'
        WHEN r.mode = 'original' AND o.payment_method IN ('cash', 'upi', 'card') THEN o.payment_method
        ELSE 'digital'
    END,
    r.amount_paise
FROM refunds r JOIN orders o ON o.id = r.order_id
WHERE NOT EXISTS (SELECT 1 FROM refund_allocations a WHERE a.refund_id = r.id)
ON CONFLICT DO NOTHING;
