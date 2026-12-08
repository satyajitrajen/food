CREATE TABLE counter_pickups (
    order_id TEXT PRIMARY KEY REFERENCES orders(id) ON DELETE CASCADE,
    manual_ready_at TEXT,
    collected_at TEXT
);

CREATE TABLE counter_displays (
    token_hash TEXT PRIMARY KEY,
    outlet_id TEXT NOT NULL REFERENCES outlets(id) ON DELETE CASCADE,
    expires_at TEXT NOT NULL
);

CREATE INDEX idx_counter_display_expiry ON counter_displays(expires_at);
CREATE INDEX idx_counter_takeaway_created ON orders(outlet_id, created_at)
    WHERE type = 'takeaway' AND status NOT IN ('cancelled', 'refunded');
CREATE INDEX idx_kots_order ON kots(order_id);
