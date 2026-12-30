-- Starter podcasts (FOSSIP_STARTER_PODCASTS). The single row in
-- starter_podcasts records that the question was settled for this library: the
-- podcasts were added, or it already had subscriptions of its own. It is never
-- asked again, so a starter podcast someone removed does not come back.
CREATE TABLE starter_podcasts (
    id INTEGER PRIMARY KEY CHECK (id = 1),
    decided_at TEXT NOT NULL
);

-- Marks a subscription added as a starter podcast: its first refresh puts the
-- newest episode in the inbox instead of archiving the whole feed.
ALTER TABLE feeds ADD COLUMN starter INTEGER NOT NULL DEFAULT 0 CHECK (starter IN (0, 1));
