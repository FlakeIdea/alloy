-- Answers to "Did the game work well?" from Alloy. Only what the player sent, and when it arrived.
CREATE TABLE IF NOT EXISTS reports (
  id         INTEGER PRIMARY KEY AUTOINCREMENT,
  created_at TEXT    NOT NULL,                       -- UTC, ISO 8601
  game       TEXT    NOT NULL,                       -- the game's name in the player's library
  worked     INTEGER NOT NULL CHECK (worked IN (0, 1)),
  review     TEXT                                    -- what went wrong; only when worked = 0
);
CREATE INDEX IF NOT EXISTS reports_by_game ON reports (game COLLATE NOCASE, created_at);
CREATE INDEX IF NOT EXISTS reports_by_date ON reports (created_at);
