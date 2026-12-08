CREATE TABLE order_intents (
    key TEXT PRIMARY KEY,
    applied BOOLEAN NOT NULL,
    result_id TEXT NOT NULL DEFAULT ''
);
