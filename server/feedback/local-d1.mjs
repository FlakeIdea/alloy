// A stand-in for Cloudflare D1 on top of Node's built-in SQLite, for the tests and the local server. Only what
// worker.js uses: prepare(sql).bind(...values).run() / .all().
import { DatabaseSync } from "node:sqlite";
import { readFileSync } from "node:fs";

export function localD1(file = ":memory:") {
  const db = new DatabaseSync(file);
  db.exec(readFileSync(new URL("./schema.sql", import.meta.url), "utf8"));
  return {
    sqlite: db,
    prepare(sql) {
      let values = [];
      const statement = {
        bind(...v) { values = v; return statement; },
        async run() { const r = db.prepare(sql).run(...values); return { success: true, meta: { changes: Number(r.changes), last_row_id: Number(r.lastInsertRowid) } }; },
        async all() { return { success: true, results: db.prepare(sql).all(...values).map((row) => ({ ...row })) }; },
      };
      return statement;
    },
  };
}
