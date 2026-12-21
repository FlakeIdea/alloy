// Alloy game reports: a Cloudflare Worker in front of a D1 database (see README.md).
//
//   POST   /api/feedback               Alloy sends {game, worked, review?}. Open to everyone; stores only those fields
//                                      and the time. No IP address, no User-Agent, nothing else.
//   GET    /api/feedback/admin         The page for reading reports. Password needed: the browser asks for it.
//   GET    /api/feedback/reports       Reports, newest first. ?game= (part of the name), ?worked=0|1, ?before=<id>,
//                                      ?limit= (up to 1000). Token needed.
//   GET    /api/feedback/summary       Per game: how many said yes and no, and the latest report. Token needed.
//   DELETE /api/feedback/reports/<id>  Removes one report (spam). Token needed.
//   POST   /api/feedback/usage         Alloy's daily count: {firstToday, firstThisWeek, firstThisMonth, firstEver,
//                                      version}. Open to everyone. Only adds one to totals for today (UTC); no id, no
//                                      IP address, nothing that tells Macs apart is stored.
//   GET    /api/feedback/usage         The totals: active today, this week, this month, Macs counted, downloads.
//                                      Token needed.
//   POST   /api/feedback/diagnostics   A diagnostic report the person chose to send from Alloy's Diagnostics:
//                                      {game, alloyVersion, note, body}. Stored, and emailed to SUPPORT_TO when the
//                                      Worker has an Email Routing binding SUPPORT_EMAIL. Open to everyone.
//                                      With "advanced": true (Settings > Send advanced diagnostics) the body may be
//                                      longer; the email then carries only its start and the admin page the rest.
//   GET    /api/feedback/diagnostics   Reports sent, newest first (without the body). ?before=<id>, ?limit= (up to
//                                      1000); "next" is the id to pass as before for the next page. Token needed.
//   POST   /api/feedback/diagnostics/export    Many reports with their bodies and conversations at once: {ids}.
//                                             Answers as many as fit in about 8 MB and lists the others in "rest",
//                                             to ask for again. Token needed.
//   POST   /api/feedback/diagnostics/messages  The same reply to many reports: {ids, body, skipAnswered?}. {game}
//                                             and {version} in the text become each report's own. Token needed.
//   POST   /api/feedback/privacy/redact       Removes personal details from stored reports, a batch at a time:
//                                             {table: "diagnostics"|"reports", after: <id>}. Answers {scanned,
//                                             changed, next, done}; pass next as after until done. Never deletes
//                                             a row; running it again changes nothing. Token needed.
//   GET    /api/feedback/diagnostics/<id>     One report with its body. Token needed.
//   DELETE /api/feedback/diagnostics/<id>     Removes one, with its conversation. Token needed.
//   POST   /api/feedback/diagnostics/<id>/messages  A reply from Flake: {body}. Token needed. Only for reports sent
//                                             with a reply key (Alloy 2.1 and later).
//   POST   /api/feedback/replies             Alloy asks for the conversations it started: {threads: [{id, key}]}.
//                                             Open to everyone; each one needs the key Alloy made when it sent
//                                             the report, which only that Mac has. The server keeps a SHA-256
//                                             hash of the key, never the key, and nothing about who sent it.
//   POST   /api/feedback/replies/send        The player answers: {id, key, body}. Same key.
//   GET    /api/feedback/notices             The notice board on flake.co.in: the published notices, pinned first,
//                                             then newest first. Open to everyone; it is what the site shows.
//   GET    /api/feedback/notices/all         Every notice, drafts too, for the admin page. Token needed.
//   POST   /api/feedback/notices             A new notice: {title, body, tag?, pinned?, published?}. Token needed.
//   PUT    /api/feedback/notices/<id>        Changes one (the same fields). Token needed.
//   DELETE /api/feedback/notices/<id>        Removes one. Token needed.
//   POST   /api/feedback/supporters          "Tell me when donations open" on flake.co.in/donate/: {email}. Open to
//                                             everyone. Stores the address and the time, nothing else, and sends
//                                             no email. A repeat answers like a first time.
//   GET    /api/feedback/supporters          The addresses, newest first, with a total. Token needed.
//   GET    /api/feedback/supporters/export   The addresses as a text file, one on each line. Token needed.
//   DELETE /api/feedback/supporters          Removes one: {email}. Token needed.
//   POST   /api/feedback/chats               A message to Flake written under Messages in Alloy, not tied to a
//                                             report: {key, body, alloyVersion?, game?}. Open to everyone. Works
//                                             like a report's conversation: Alloy makes the key and keeps it, the
//                                             server keeps its hash. Asked about with /replies, {kind: "chat"}.
//   GET    /api/feedback/chats               Those conversations, newest activity first. Token needed.
//   GET    /api/feedback/chats/<id>          One, with its messages. Token needed.
//   POST   /api/feedback/chats/<id>/messages A reply from Flake: {body, card?}. Token needed.
//   DELETE /api/feedback/chats/<id>          Removes one, with its messages. Token needed.
//   GET    /api/feedback/inbox               Every conversation with a message in it, reports' and chats', newest
//                                             activity first. Token needed.
//   GET    /api/feedback/settings            What the admin page can set: the newest Alloy version and the automatic
//   PUT    /api/feedback/settings            reply to reports from older ones. Token needed.
//   POST   /api/feedback/notices/views       flake.co.in says which notices a visitor was shown: {ids}. Open to
//                                             everyone. Adds one to each notice's count; nothing else is stored.
//
// A message from Flake can carry a "card": a small JSON object Alloy shows as a box with a button (show a setting,
// switch engine, use recommended settings, send diagnostics, update). The card only describes what is offered:
// nothing changes on the player's Mac until they click it there. Its text ("body") says the same in words, for an
// Alloy too old to draw cards.
//
// What Alloy sends (the POSTs above marked open) and reading the published notices need no sign-in. Everything else
// needs the Worker secret ADMIN_TOKEN. A browser sends it as the password of a
// standard sign-in prompt (HTTP Basic, any user name); scripts can send "Authorization: Bearer <token>". Without it,
// the page and the reports answer 401 and show nothing.

export const MAX_GAME = 200;
export const MAX_REVIEW = 2000;
const MAX_BODY = 8192;
export const MAX_DIAGNOSTICS = 450_000;
// A report sent with "advanced": true. D1 keeps at most 2 MB in a row, so its body is also held to a number of bytes.
export const MAX_ADVANCED_DIAGNOSTICS = 1_500_000;
export const MAX_ADVANCED_BYTES = 1_800_000;
export const ADVANCED_EMAIL_CHARS = 60_000;   // how much of an advanced report goes in its email
const MAX_ADVANCED_REQUEST = 2_500_000;       // the whole request: the body with its JSON escapes, and the rest
export const USAGE_KINDS = { firstToday: "day", firstThisWeek: "week", firstThisMonth: "month", firstEver: "first" };
const MIN_TOKEN = 24;
const REALM = 'Basic realm="Alloy game reports", charset="UTF-8"';

export default {
  async fetch(request, env) {
    try {
      return await route(request, env);
    } catch (error) {
      console.error(error && error.stack ? error.stack : String(error));
      return json({ error: "server error" }, 500);
    }
  },
};

async function route(request, env) {
  const url = new URL(request.url);
  const path = url.pathname.replace(/\/+$/, "");
  const method = request.method;

  if (path === "/api/feedback") {
    if (method !== "POST") return json({ error: "use POST" }, 405, { Allow: "POST" });
    return submit(request, env);
  }
  if (path === "/api/feedback/admin") {
    if (method !== "GET" && method !== "HEAD") return json({ error: "use GET" }, 405, { Allow: "GET" });
    return authorized(request, env, adminPage);
  }
  if (path === "/api/feedback/reports" && method === "GET") return authorized(request, env, () => listReports(url, env));
  if (path === "/api/feedback/summary" && method === "GET") return authorized(request, env, () => summary(url, env));
  if (path === "/api/feedback/usage") {
    if (method === "POST") return countUse(request, env);
    if (method === "GET") return authorized(request, env, () => usageTotals(env));
    return json({ error: "use POST" }, 405, { Allow: "POST, GET" });
  }
  if (path === "/api/feedback/diagnostics") {
    if (method === "POST") return receiveDiagnostics(request, env);
    if (method === "GET") return authorized(request, env, () => listDiagnostics(url, env));
    return json({ error: "use POST" }, 405, { Allow: "POST, GET" });
  }
  if (path === "/api/feedback/diagnostics/export") {
    if (method !== "POST") return json({ error: "use POST" }, 405, { Allow: "POST" });
    return authorized(request, env, () => exportDiagnostics(request, env));
  }
  if (path === "/api/feedback/privacy/redact") {
    if (method !== "POST") return json({ error: "use POST" }, 405, { Allow: "POST" });
    return authorized(request, env, () => redactStored(request, env));
  }
  if (path === "/api/feedback/diagnostics/messages") {
    if (method !== "POST") return json({ error: "use POST" }, 405, { Allow: "POST" });
    return authorized(request, env, () => messageMany(request, env));
  }
  if (path === "/api/feedback/replies") {
    if (method !== "POST") return json({ error: "use POST" }, 405, { Allow: "POST" });
    return checkReplies(request, env);
  }
  if (path === "/api/feedback/replies/send") {
    if (method !== "POST") return json({ error: "use POST" }, 405, { Allow: "POST" });
    return playerMessage(request, env);
  }
  if (path === "/api/feedback/notices") {
    if (method === "GET" || method === "HEAD") return publicNotices(env);
    if (method === "POST") return authorized(request, env, () => createNotice(request, env));
    return json({ error: "use GET" }, 405, { Allow: "GET, POST" });
  }
  if (path === "/api/feedback/notices/all" && method === "GET") return authorized(request, env, () => allNotices(env));
  if (path === "/api/feedback/notices/views") {
    if (method !== "POST") return json({ error: "use POST" }, 405, { Allow: "POST" });
    return countViews(request, env);
  }
  if (path === "/api/feedback/chats") {
    if (method === "POST") return startChat(request, env);
    if (method === "GET") return authorized(request, env, () => listChats(url, env));
    return json({ error: "use POST" }, 405, { Allow: "POST, GET" });
  }
  if (path === "/api/feedback/inbox" && method === "GET") return authorized(request, env, () => inbox(url, env));
  if (path === "/api/feedback/settings") {
    if (method === "GET") return authorized(request, env, async () => json({ settings: await readSettings(env) }));
    if (method === "PUT") return authorized(request, env, () => changeSettings(request, env));
    return json({ error: "use GET" }, 405, { Allow: "GET, PUT" });
  }
  const chatReply = path.match(/^\/api\/feedback\/chats\/(\d{1,15})\/messages$/);
  if (chatReply && method === "POST") return authorized(request, env, () => flakeMessage(Number(chatReply[1]), request, env, "chat"));
  const chat = path.match(/^\/api\/feedback\/chats\/(\d{1,15})$/);
  if (chat && method === "GET") return authorized(request, env, () => oneChat(Number(chat[1]), env));
  if (chat && method === "DELETE") return authorized(request, env, () => removeChat(Number(chat[1]), env));
  if (path === "/api/feedback/supporters") {
    if (method === "POST") return signUp(request, env);
    if (method === "GET") return authorized(request, env, () => listSupporters(env));
    if (method === "DELETE") return authorized(request, env, () => removeSupporter(request, env));
    return json({ error: "use POST" }, 405, { Allow: "POST, GET, DELETE" });
  }
  if (path === "/api/feedback/supporters/export") {
    if (method !== "GET") return json({ error: "use GET" }, 405, { Allow: "GET" });
    return authorized(request, env, () => exportSupporters(env));
  }
  const notice = path.match(/^\/api\/feedback\/notices\/(\d{1,15})$/);
  if (notice && method === "PUT") return authorized(request, env, () => changeNotice(Number(notice[1]), request, env));
  if (notice && method === "DELETE") return authorized(request, env, () => removeNotice(Number(notice[1]), env));
  const reply = path.match(/^\/api\/feedback\/diagnostics\/(\d{1,15})\/messages$/);
  if (reply && method === "POST") return authorized(request, env, () => flakeMessage(Number(reply[1]), request, env, "report"));
  const diag = path.match(/^\/api\/feedback\/diagnostics\/(\d{1,15})$/);
  if (diag && method === "GET") return authorized(request, env, () => oneDiagnostics(Number(diag[1]), env));
  if (diag && method === "DELETE") return authorized(request, env, () => removeDiagnostics(Number(diag[1]), env));
  const one = path.match(/^\/api\/feedback\/reports\/(\d{1,15})$/);
  if (one && method === "DELETE") return authorized(request, env, () => removeReport(Number(one[1]), env));
  if (one && method === "PUT") return authorized(request, env, () => changeReport(Number(one[1]), request, env));
  return json({ error: "not found" }, 404);
}

// MARK: Reports from Alloy

export function validate(body) {
  if (!body || typeof body !== "object" || Array.isArray(body)) return { error: "expected a JSON object" };
  const game = typeof body.game === "string" ? clean(body.game) : "";
  if (!game) return { error: "game is required" };
  if (game.length > MAX_GAME) return { error: `game is longer than ${MAX_GAME} characters` };
  if (typeof body.worked !== "boolean") return { error: "worked must be true or false" };
  let review = null;
  if (body.review !== undefined && body.review !== null) {
    if (typeof body.review !== "string") return { error: "review must be text" };
    review = clean(body.review, true) || null;
    if (review && review.length > MAX_REVIEW) return { error: `review is longer than ${MAX_REVIEW} characters` };
  }
  if (body.worked) review = null; // A review is only kept when the game didn't work well.
  return { report: { game, worked: body.worked, review } };
}

/** Trims, and removes control characters (keeping line breaks in reviews). Length counts characters, not bytes. */
function clean(text, keepLines = false) {
  const stripped = keepLines
    ? text.replace(/\r\n?/g, "\n").replace(/[\u0000-\u0009\u000B-\u001F\u007F]/g, "")
    : text.replace(/[\u0000-\u001F\u007F]/g, " ");
  return stripped.trim();
}

async function submit(request, env) {
  if (!(request.headers.get("Content-Type") || "").toLowerCase().startsWith("application/json")) {
    return json({ error: "send JSON" }, 415);
  }
  const length = Number(request.headers.get("Content-Length") || 0);
  if (length > MAX_BODY) return json({ error: "too large" }, 413);
  const text = await request.text();
  if (text.length > MAX_BODY) return json({ error: "too large" }, 413);
  let body;
  try { body = JSON.parse(text); } catch { return json({ error: "not valid JSON" }, 400); }
  const { report, error } = validate(body);
  if (error) return json({ error }, 400);
  report.review = redact(report.review);   // whichever Alloy sent it (see "Privacy" above)
  if ((await countIntake(env, { answers: 1 })).answers > DAILY_LIMITS.answers) return json({ error: FULL }, 429);
  const created = new Date().toISOString();
  // Alloy 3.0.3 and later say which Alloy and which engine the answer is about, so the admin page can tell an old
  // problem from one that is still there. Earlier ones send neither, and are stored with both empty.
  await chatTables(env);
  // Alloy 3.1 and later also say who sent it (`SENT_BY`). Only then is the newer column used, so an older Alloy's
  // answer is stored by the statement it always was.
  const sentBy = sentByText(body.sentBy);
  const said = sentBy && await ensureColumn(env, ...REPORT_SENT_COLUMN);
  const result = await env.DB.prepare(
    `INSERT INTO reports (created_at, game, worked, review, alloy_version, engine${said ? ", sent_by" : ""}) ` +
    `VALUES (?1, ?2, ?3, ?4, ?5, ?6${said ? ", ?7" : ""})`)
    .bind(created, report.game, report.worked ? 1 : 0, report.review, versionText(body.alloyVersion), versionText(body.engine),
          ...(said ? [sentBy] : []))
    .run();
  // Alloy 3.0.3 and later send a reply key with a "no", so Flake can answer it under Messages. As with diagnostics,
  // only its hash is kept. Without a key the answer is stored exactly as it always was.
  const key = !report.worked && typeof body.replyKey === "string" && REPLY_KEY.test(body.replyKey) ? body.replyKey : null;
  const answer = result.meta && result.meta.last_row_id;
  if (!key || !answer) return json({ ok: true }, 201);
  const chat = await env.DB.prepare(
    "INSERT INTO chats (key_hash, created_at, kind, game, alloy_version, answer_id) VALUES (?1, ?2, 'answer', ?3, ?4, ?5)")
    .bind(await sha256(key), created, report.game, versionText(body.alloyVersion), answer).run();
  return json({ ok: true, chat: chat.meta && chat.meta.last_row_id }, 201);
}

// MARK: Daily limits

// These addresses are open to anyone, so each day has a budget. Past it, nothing more is stored or emailed until the
// next day (UTC). The numbers are far above real use: a busy day is about 100 reports of 7 KB each.
export const DAILY_LIMITS = { reports: 2000, bytes: 80_000_000, emails: 200, answers: 5000, versions: 30, signups: 500 };
const FULL = "Flake has received too much today. Please try again tomorrow, or email support@flake.co.in.";
const INTAKE_TABLE = `CREATE TABLE IF NOT EXISTS intake (day TEXT PRIMARY KEY, reports INTEGER NOT NULL DEFAULT 0,
  bytes INTEGER NOT NULL DEFAULT 0, emails INTEGER NOT NULL DEFAULT 0, answers INTEGER NOT NULL DEFAULT 0,
  signups INTEGER NOT NULL DEFAULT 0)`;
const intakeTables = new WeakSet();

// A column added after a table went live. CREATE TABLE IF NOT EXISTS leaves a table that is already there as it is,
// so the column is added the first time it is needed: no database step when a new Worker goes live, and an older
// Worker put back afterwards still works, since it names the columns it writes. Answers whether the column is there.
const columnsKnown = new WeakMap();
async function ensureColumn(env, table, column, definition) {
  let known = columnsKnown.get(env.DB);
  if (!known) columnsKnown.set(env.DB, known = new Set());
  if (known.has(table + "." + column)) return true;
  const there = async () => {
    try { await env.DB.prepare(`SELECT ${column} FROM ${table} LIMIT 1`).all(); return true; } catch { return false; }
  };
  let found = await there();
  if (!found) {
    try {
      await env.DB.prepare(`ALTER TABLE ${table} ADD COLUMN ${column} ${definition}`).run();
      found = true;
    } catch (e) {
      found = await there();   // another request may have added it in between
      if (!found) console.error(`could not add ${table}.${column}: ` + (e && e.message));
    }
  }
  if (found) known.add(table + "." + column);
  return found;
}

/** Adds to today's totals and returns them. Totals only: nothing about who sent what. One query. */
async function countIntake(env, add) {
  if (!intakeTables.has(env.DB)) {
    await env.DB.prepare(INTAKE_TABLE).run();
    intakeTables.add(env.DB);
  }
  const { results } = await env.DB.prepare(
    `INSERT INTO intake (day, reports, bytes, emails, answers) VALUES (?1, ?2, ?3, ?4, ?5)
     ON CONFLICT (day) DO UPDATE SET reports = reports + ?2, bytes = bytes + ?3, emails = emails + ?4, answers = answers + ?5
     RETURNING reports, bytes, emails, answers`)
    .bind(new Date().toISOString().slice(0, 10), add.reports || 0, add.bytes || 0, add.emails || 0, add.answers || 0).all();
  return results[0];
}

/** Adds one to today's sign-ups and returns the day's total. Kept apart from countIntake, so that the statement
 *  behind every report and answer is the same one whether or not this column exists yet. */
async function countSignup(env) {
  if (!intakeTables.has(env.DB)) {
    await env.DB.prepare(INTAKE_TABLE).run();
    intakeTables.add(env.DB);
  }
  if (!(await ensureColumn(env, "intake", "signups", "INTEGER NOT NULL DEFAULT 0"))) throw new Error("intake has no signups column");
  const { results } = await env.DB.prepare(
    `INSERT INTO intake (day, signups) VALUES (?1, 1)
     ON CONFLICT (day) DO UPDATE SET signups = signups + 1 RETURNING signups`)
    .bind(new Date().toISOString().slice(0, 10)).all();
  return results[0].signups;
}

// MARK: Daily count

/** Reads a JSON body of at most `limit` characters, or answers why not. With `most` (larger than `limit`), a body up
 *  to that long is read too and `long` says it is past `limit`: the caller decides whether what it says allows that. */
async function readJSON(request, limit, most = limit) {
  if (!(request.headers.get("Content-Type") || "").toLowerCase().startsWith("application/json")) {
    return { response: json({ error: "send JSON" }, 415) };
  }
  if (Number(request.headers.get("Content-Length") || 0) > most) return { response: json({ error: "too large" }, 413) };
  const text = await request.text();
  if (text.length > most) return { response: json({ error: "too large" }, 413) };
  const long = text.length > limit;
  try {
    const body = JSON.parse(text);
    if (!body || typeof body !== "object" || Array.isArray(body)) return { response: json({ error: long ? "too large" : "expected a JSON object" }, long ? 413 : 400) };
    return { body, long };
  } catch { return { response: json({ error: long ? "too large" : "not valid JSON" }, long ? 413 : 400) }; }
}

export function validateUsage(body) {
  const kinds = [];
  for (const [field, kind] of Object.entries(USAGE_KINDS)) {
    if (typeof body[field] !== "boolean") return { error: `${field} must be true or false` };
    if (body[field]) kinds.push(kind);
  }
  const version = typeof body.version === "string" ? body.version.trim() : "";
  if (!/^[0-9A-Za-z.\- ()]{1,20}$/.test(version)) return { error: "version is not a version" };
  if (!kinds.includes("day")) return { error: "only a first count of the day is counted" };
  return { kinds, version };
}

export const OTHER_VERSION = "other";

async function countUse(request, env) {
  const { body, response } = await readJSON(request, 512);
  if (response) return response;
  const { kinds, version, error } = validateUsage(body);
  if (error) return json({ error }, 400);
  const day = new Date().toISOString().slice(0, 10);
  // Anyone can send any version name, and each new one is a new row: past a day's allowance they share one row.
  const seen = (await env.DB.prepare(
    "SELECT COUNT(DISTINCT version) AS versions, COALESCE(MAX(version = ?2), 0) AS known FROM usage WHERE day = ?1")
    .bind(day, version).all()).results[0];
  const counted = seen.known || seen.versions < DAILY_LIMITS.versions ? version : OTHER_VERSION;
  for (const kind of kinds) {
    await env.DB.prepare(
      `INSERT INTO usage (day, kind, version, count) VALUES (?1, ?2, ?3, 1)
       ON CONFLICT (day, kind, version) DO UPDATE SET count = count + 1`).bind(day, kind, counted).run();
  }
  return json({ ok: true }, 201);
}

/** Monday of this ISO week and the first of this month, UTC, as YYYY-MM-DD. */
export function periodStarts(now = new Date()) {
  const today = new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), now.getUTCDate()));
  const monday = new Date(today.getTime() - ((today.getUTCDay() + 6) % 7) * 86_400_000);
  const month = new Date(Date.UTC(now.getUTCFullYear(), now.getUTCMonth(), 1));
  return { today: today.toISOString().slice(0, 10), week: monday.toISOString().slice(0, 10), month: month.toISOString().slice(0, 10) };
}

async function usageTotals(env, now = new Date()) {
  const p = periodStarts(now);
  const sum = async (kind, from) => {
    const { results } = await env.DB.prepare("SELECT COALESCE(SUM(count), 0) AS n FROM usage WHERE kind = ?1 AND day >= ?2")
      .bind(kind, from).all();
    return Number(results[0].n);
  };
  const daily = (await env.DB.prepare(
    "SELECT day, SUM(count) AS n FROM usage WHERE kind = 'day' AND day >= ?1 GROUP BY day ORDER BY day")
    .bind(new Date(now.getTime() - 29 * 86_400_000).toISOString().slice(0, 10)).all()).results;
  const versions = (await env.DB.prepare(
    "SELECT version, SUM(count) AS n FROM usage WHERE kind = 'month' AND day >= ?1 GROUP BY version ORDER BY n DESC")
    .bind(p.month).all()).results;
  return json({
    today: await sum("day", p.today), week: await sum("week", p.week), month: await sum("month", p.month),
    macs: await sum("first", "0000-00-00"), daily, versions, downloads: await downloads(env),
  });
}

/** Downloads counted elsewhere: the game engine on GitHub (every Mac that set Alloy up downloads it once per engine
 *  update) and, when GOATCOUNTER_SITE and GOATCOUNTER_TOKEN are set, clicks on the website's download buttons. */
async function downloads(env) {
  const out = { engine: null, website: null };
  const fetcher = env.fetch || fetch;
  try {
    const repo = env.ENGINE_REPO || "FlakeIdea/alloy-engine";
    // Without a token GitHub allows 60 requests an hour per IP address, and Workers share addresses, so the count
    // often comes back refused. GITHUB_TOKEN (any token; public data needs no permissions) lifts that to 5,000.
    const headers = { "User-Agent": "alloy-feedback", Accept: "application/vnd.github+json" };
    if (env.GITHUB_TOKEN) headers.Authorization = "Bearer " + env.GITHUB_TOKEN;
    const response = await fetcher(`https://api.github.com/repos/${repo}/releases?per_page=100`,
      { headers, cf: { cacheTtl: 900, cacheEverything: true } });
    if (response.ok) {
      let total = 0;
      for (const release of await response.json()) {
        for (const asset of release.assets || []) if (/\.tar\.xz$/.test(asset.name)) total += asset.download_count || 0;
      }
      out.engine = total;
    }
  } catch {}
  if (env.GOATCOUNTER_SITE && env.GOATCOUNTER_TOKEN) {
    try {
      const response = await fetcher(`https://${env.GOATCOUNTER_SITE}.goatcounter.com/api/v0/stats/hits?start=2020-01-01&limit=100`,
        { headers: { Authorization: "Bearer " + env.GOATCOUNTER_TOKEN, "Content-Type": "application/json" } });
      if (response.ok) {
        const body = await response.json();
        out.website = (body.hits || []).filter((h) => /download/i.test(h.path || ""))
          .reduce((n, h) => n + Number(h.count ?? h.count_unique ?? 0), 0);
      }
    } catch {}
  }
  return out;
}

// MARK: Privacy: what the server removes from every report
//
// Alloy 3.1 removes personal details on the Mac before it sends anything (LogRedactor in AlloyCore). Older Alloys
// removed less: an Unreal crash log could still carry the computer's name, the machine and sign-in IDs Unreal writes,
// an external drive's name (often its owner's), an Epic sign-in. So the server does the same again on every text it
// stores, whichever Alloy sent it, and the admin page can run it over what is already stored. The patterns follow
// LogRedactor's; the server can't know a Mac's name or account, so it goes by the labels logs put before them and by
// the names macOS gives Macs ("Sams-MacBook-Pro"). Running it twice changes nothing more: each replacement is
// something the patterns don't match again. It never touches a game's name (stored apart, in `game`).

// The home folder in a Mac path ("/" Users "/name/..." becomes "~/..."), not the shared one.
const HOME_PATH = /(?<![A-Za-z0-9_.:~\\\/-])\/Users\/(?!Shared(?:[\/\s"'<>|]|$))[^\/\\\s"'<>|:*?]+/g;
// The same folder in Wine's form ("C:\users\name", "Z:\Users\name"), or a Mac path after a prefix ("file:///...").
// Wine's own folders (Public, the CrossOver and Proton users) aren't anyone's name.
const USER_FOLDER = /(\busers[\/\\]+)(?!(?:public|shared|default|crossover|steamuser)(?:[\/\\]|$))([^\/\\\s"'<>|:*?]+)(?=[\/\\]|$)/gi;
// An external drive's name: "/Volumes/Name/..." and Wine's "Z:\Volumes\Name\...".
const VOLUME = /((?<![A-Za-z0-9._-])[\/\\]+Volumes[\/\\]+)[^\/\\\r\n\t"'<>|,;)\]}]+/gi;
// Passwords, tokens, keys and session IDs written as "name: value" or "name=value" ("AUTH_PASSWORD=", "api_key:").
// It starts at the word itself (what comes before it in the name stays as it is), which is much faster on a long log.
const SECRET = /((?:password|passwd|pwd|token|secret|api[_-]?key|auth[_-]?code|session[_-]?id)[A-Za-z0-9_-]{0,40}"?)([ \t]*[=:][ \t]*)("[^"\n]*"|\S+)/gi;
const BEARER = /\b(Bearer)([ \t]+)\S+/gi;
// Sign-in tokens that stand alone: Epic's ("eg1~...") and any JSON Web Token.
const BARE_TOKEN = /\beg1~[A-Za-z0-9._~+\/=-]+|\beyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}(?:\.[A-Za-z0-9_-]+)?/g;
// Sign-in, account, machine and crash-upload IDs ("LoginId:", "MachineId=", "EpicAccountId", "-epicuserid=",
// "CrashGUID="). A graphics card's short "DeviceId: 0x1234" isn't one: an ID is 12 characters or more.
const IDENTITY = /\b((?:(?:login|machine|device|account|user|epic[_-]?account|epic[_-]?user|hardware|install(?:ation)?)[ _-]?id|crash[ _-]?guid)"?)([ \t]*[=:][ \t]*"?)([0-9A-Za-z_{}-]{12,})/gi;
// The same in an Unreal crash context file (CrashContext.runtime-xml): <LoginId>...</LoginId> and so on.
const CRASH_XML = /<(ComputerName|MachineName|UserName|LoginId|EpicAccountId|MachineId|CrashGUID|UserEmail)>([^<]+)<\/\1>/gi;
// The computer's and the user's name where a log labels them ("LogInit: Computer: ...", "Computer: ...",
// "ComputerName=", "MachineName=", "UserName=", "-epicusername=").
const LABELLED_NAME = /((?:\bLogInit: (?:Computer|User)|\bComputer(?=[ \t]*:)|\bcomputer[ _-]?name|\bmachine[ _-]?name|\bhost[ _-]?name|\buser[ _-]?name|-epicusername)"?)([ \t]*[=:][ \t]*)("[^"\n]*"|[^\s&,;\])<]+)/gi;
// Unreal's crash folders are named after the crash's upload ID ("UECC-Windows-<32 hex digits>_0000").
const CRASH_FOLDER = /\b(UE[45]?CC-[A-Za-z]+-)[0-9A-Fa-f]{32}(?![0-9A-Fa-f])/g;
// Wine's list of sound devices is named after the devices, which can be a display's or a headset's hardware ID.
const SOUND_DEVICE = /(winecoreaudio\.drv\\+devices\\+\d+,)[^\]\n]+/gi;
// Steamworks games print who is signed in.
const RUNNING_USER = /(\buser running is[ \t]+)[^\n]+/gi;
// The names macOS gives a Mac, as host names ("Sams-MacBook-Pro.local", Wine's "SAMS-MACBOOK-PR") and as
// computer names ("Sam's MacBook Air"). A model alone ("MacBook Pro", "MacBookPro18,3") stays.
const MAC_HOST = /(?<![A-Za-z0-9_.-])[A-Za-z0-9][A-Za-z0-9-]*?-(?:(?:MacBook|Mac-?mini|Mac-?Studio|Mac-?Pro|iMac|MBP|MBA)(?:-[A-Za-z0-9]+)*(?:\.local)?|Mac(?:-\d+)?\.local)(?![A-Za-z0-9_-])/gi;
const MAC_NAME = /\b[A-Z][A-Za-z.-]{0,30}['\u2019]s (?:MacBook(?: (?:Pro|Air))?|Mac mini|Mac Studio|Mac Pro|iMac(?: Pro)?)(?: \(\d+\))?/g;
// E-mail addresses, except Flake's own, and not image names like "icon@2x.png".
const EMAIL = /\b[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}\b/g;
const FILE_ENDINGS = new Set(["png", "jpg", "jpeg", "gif", "bmp", "tga", "dds", "ktx", "webp", "pak", "dll", "exe", "json", "xml",
  "txt", "log", "ini", "cfg", "plist", "dylib", "so", "lua", "bin", "dat", "metal", "mtl", "wav", "ogg", "mp4", "bik"]);
// SteamID64 values identify an account.
const STEAM_ID = /\b7656119\d{10}\b/g;

const keepQuotes = (value) => (value.startsWith('"') ? '"<redacted>"' : "<redacted>");

/** `text` without home folders, drive names, computer and user names, account, machine and crash IDs, e-mail
 *  addresses, passwords and tokens. Anything else is left exactly as it was; null and "" stay as they are. */
export function redact(text) {
  if (typeof text !== "string" || !text) return text;
  let out = text.replace(HOME_PATH, "~")
    .replace(USER_FOLDER, (m, folder, name) => (name.startsWith("<") ? m : folder + "<user>"))
    .replace(VOLUME, (m, prefix) => (m.slice(prefix.length).startsWith("<") ? m : prefix + "<drive>"));
  out = out.replace(SECRET, (m, key, between, value) => key + between + keepQuotes(value))
    .replace(BEARER, "$1$2<redacted>")
    .replace(BARE_TOKEN, "<redacted>")
    .replace(IDENTITY, "$1$2<redacted>")
    .replace(CRASH_XML, "<$1><redacted></$1>")
    .replace(LABELLED_NAME, (m, key, between, value) => key + between + keepQuotes(value))
    .replace(CRASH_FOLDER, "$1<crash>")
    .replace(SOUND_DEVICE, "$1<device>")
    .replace(RUNNING_USER, "$1<redacted>")
    .replace(STEAM_ID, "<steamid>");
  // The slower patterns only run when the text has what they look for.
  if (/-(?:i?mac|mbp|mba)/i.test(out)) out = out.replace(MAC_HOST, "<computer>");
  if (/['\u2019]s (?:i?Mac)/.test(out)) out = out.replace(MAC_NAME, "<computer>");
  if (out.includes("@")) {
    out = out.replace(EMAIL, (m) => {
      const domain = m.slice(m.indexOf("@") + 1).toLowerCase();
      if (domain === "flake.co.in" || /^\d+x\./.test(domain) || FILE_ENDINGS.has(domain.slice(domain.lastIndexOf(".") + 1))) return m;
      return "<email>";
    });
  }
  return out;
}

// The stored texts `redact` runs over, by table. A game's name is not one of them.
export const REDACTED_COLUMNS = { diagnostics: ["note", "body"], reports: ["review"] };
// One request of the admin page's clean-up reads at most this many rows and this much text, and writes at most this
// many rows, which keeps it inside a Worker's CPU time and D1's queries per request. It always takes at least one row.
export const REDACT_BATCH = { rows: 200, chars: 1_000_000, writes: 25 };

/** The admin page's "Remove personal details from stored reports": the next batch of `table` after id `after`. Only
 *  rows whose text changes are written, and nothing is ever deleted. Answers how many rows were read and changed,
 *  and the id to continue after ({done: true} at the end). */
async function redactStored(request, env) {
  const { body, response } = await readJSON(request, 1000);
  if (response) return response;
  const columns = REDACTED_COLUMNS[body.table];
  if (!columns) return json({ error: "table must be diagnostics or reports" }, 400);
  const after = Number.isInteger(body.after) && body.after > 0 ? body.after : 0;
  const size = columns.map((c) => `COALESCE(length(${c}), 0)`).join(" + ");
  const listed = (await env.DB.prepare(`SELECT id, ${size} AS size FROM ${body.table} WHERE id > ?1 ORDER BY id LIMIT ?2`)
    .bind(after, REDACT_BATCH.rows).all()).results;
  const ids = [];
  let chars = 0;
  for (const row of listed) {
    if (ids.length && chars + row.size > REDACT_BATCH.chars) break;
    ids.push(row.id); chars += row.size;
  }
  let scanned = 0, changed = 0, next = after;
  if (ids.length) {
    const rows = (await env.DB.prepare(
      `SELECT id, ${columns.join(", ")} FROM ${body.table} WHERE id IN (SELECT value FROM json_each(?1)) ORDER BY id`)
      .bind(JSON.stringify(ids)).all()).results;
    for (const row of rows) {
      const update = columns.filter((c) => typeof row[c] === "string" && redact(row[c]) !== row[c]);
      if (update.length) {
        await env.DB.prepare(`UPDATE ${body.table} SET ${update.map((c, i) => `${c} = ?${i + 1}`).join(", ")} WHERE id = ?${update.length + 1}`)
          .bind(...update.map((c) => redact(row[c])), row.id).run();
        changed++;
      }
      scanned++; next = row.id;
      if (changed >= REDACT_BATCH.writes) break;
    }
  }
  const done = listed.length < REDACT_BATCH.rows && scanned === listed.length;
  return json({ table: body.table, scanned, changed, next, done });
}

// MARK: Diagnostics sent from Alloy

export function validateDiagnostics(body) {
  const text = (v, max) => (typeof v === "string" ? v.replace(/[\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F]/g, "").trim() : "").slice(0, max);
  const advanced = body.advanced === true;
  const report = { game: text(body.game, MAX_GAME), alloyVersion: text(body.alloyVersion, 40), note: text(body.note, 4000),
                   body: text(body.body, advanced ? MAX_ADVANCED_DIAGNOSTICS : MAX_DIAGNOSTICS), advanced };
  if (!report.game) return { error: "game is required" };
  if (!report.body) return { error: "body is required" };
  return { report };
}

const ADVANCED_COLUMN = ["diagnostics", "advanced", "INTEGER NOT NULL DEFAULT 0"];

// MARK: Who sent it
//
// Alloy 3.1 and later say whether an answer or a diagnostics report was sent by Alloy itself ("automatic") or by the
// player ("player"), in `sentBy`. It is kept in a `sent_by` column, added to `reports` and `diagnostics` the first time
// it is needed (no database step). Rows from an older Alloy keep NULL there, and the admin page works it out from the
// words Alloy itself wrote, which have always been these and which no player types:
// - diagnostics Alloy sends by itself begin "Sent automatically: " (the player said a game ran badly, with "Send
//   diagnostics when games run badly" on; since 3.0), "Sent by itself after a checked test run" (3.0.2) or "Sent after
//   the first run with the change Flake suggested" (agreed to on a card). Every other report was sent with a click:
//   Send to Alloy in Diagnostics, Alloy's suggestion after failed starts, the D3DMetal switch, Flake's request.
// - the only answer Alloy writes by itself is the follow-up note "[Follow-up] ..." (the player used a suggestion);
//   every other answer is the player's to "Did the game work well?".
export const SENT_BY = ["automatic", "player"];
const sentByText = (value) => (SENT_BY.includes(value) ? value : null);
const REPORT_SENT_COLUMN = ["reports", "sent_by", "TEXT"];
const DIAGNOSTICS_SENT_COLUMN = ["diagnostics", "sent_by", "TEXT"];
const AUTOMATIC_NOTES = ["Sent automatically: ", "Sent by itself after a checked test run",
                         "Sent after the first run with the change Flake suggested"];
// A plain prefix test, not LIKE: Cloudflare's database refuses a LIKE pattern longer than 50 bytes ("LIKE or GLOB
// pattern too complex"), and Alloy writes these words exactly, so no case folding is needed.
const startsWith = (column, prefix) => `substr(${column}, 1, ${prefix.length}) = '${prefix.replace(/'/g, "''")}'`;
/** SQL for who sent a row: the stored answer, else worked out as above. `stored` is the column, or NULL before it exists. */
const sentBySQL = (stored, automatic) =>
  `(CASE WHEN ${stored} IN ('automatic', 'player') THEN ${stored} WHEN ${automatic} THEN 'automatic' ELSE 'player' END)`;
const diagnosticsSent = (has) => sentBySQL(has ? "d.sent_by" : "NULL", AUTOMATIC_NOTES.map((p) => startsWith("d.note", p)).join(" OR "));
const reportSent = (has) => sentBySQL(has ? "sent_by" : "NULL", startsWith("review", "[Follow-up] "));

async function receiveDiagnostics(request, env) {
  const { body, long, response } = await readJSON(request, MAX_DIAGNOSTICS + 10_000, MAX_ADVANCED_REQUEST);
  if (response) return response;
  if (long && body.advanced !== true) return json({ error: "too large" }, 413);
  const { report, error } = validateDiagnostics(body);
  if (error) return json({ error }, 400);
  if (report.advanced && new TextEncoder().encode(report.body).length > MAX_ADVANCED_BYTES) return json({ error: "too large" }, 413);
  // Personal details an older Alloy left in are removed before the report is stored or emailed (see "Privacy" above).
  report.note = redact(report.note);
  report.body = redact(report.body);
  const today = await countIntake(env, { reports: 1, bytes: report.body.length + report.note.length, emails: env.SUPPORT_EMAIL ? 1 : 0 });
  if (today.reports > DAILY_LIMITS.reports || today.bytes > DAILY_LIMITS.bytes) return json({ error: FULL }, 429);
  const key = typeof body.replyKey === "string" && REPLY_KEY.test(body.replyKey) ? body.replyKey : null;
  const created = new Date().toISOString();
  // Only an advanced report needs the newer column, so an ordinary one is stored by the statement it always was.
  const flagged = report.advanced && await ensureColumn(env, ...ADVANCED_COLUMN);
  // The same for who sent it (Alloy 3.1 and later).
  const sentBy = sentByText(body.sentBy);
  const said = sentBy && await ensureColumn(env, ...DIAGNOSTICS_SENT_COLUMN);
  const result = await env.DB.prepare(
    `INSERT INTO diagnostics (created_at, game, alloy_version, note, body, emailed${flagged ? ", advanced" : ""}${said ? ", sent_by" : ""}) ` +
    `VALUES (?1, ?2, ?3, ?4, ?5, 0${flagged ? ", 1" : ""}${said ? ", ?6" : ""})`)
    .bind(created, report.game, report.alloyVersion, report.note, report.body, ...(said ? [sentBy] : [])).run();
  let id = result.meta && result.meta.last_row_id;
  if (!id) id = (await env.DB.prepare("SELECT MAX(id) AS id FROM diagnostics").all()).results[0].id;
  if (key) {
    await env.DB.prepare("INSERT INTO threads (diagnostic_id, key_hash, created_at) VALUES (?1, ?2, ?3)")
      .bind(id, await sha256(key), created).run();
  }
  // Sent from inside a conversation (Flake asked for it there, or it follows a change Flake suggested): the report
  // is noted in that conversation, so Flake sees it where the talk is. Only with that conversation's key.
  let message = null;
  const into = body.thread && typeof body.thread === "object" ? body.thread : null;
  if (into && await keyOpens(env, into.id, into.key, into.kind === "chat" ? "chat" : "report")) {
    message = await storeMessage(env, into.kind === "chat" ? "chat" : "report", into.id, "player",
                                 `Sent diagnostics for ${report.game}.`, JSON.stringify({ type: "report", report: id }));
  } else if (key) {
    try { await autoReply(env, id, report); } catch (e) { console.error("automatic reply failed: " + (e && e.message)); }
  }
  let emailed = false;
  // Past the day's emails the report is still stored, and still listed on the admin page.
  if (env.SUPPORT_EMAIL && today.emails <= DAILY_LIMITS.emails) {
    try {
      await sendEmail(env, report, created, today.emails === DAILY_LIMITS.emails);
      emailed = true;
      await env.DB.prepare("UPDATE diagnostics SET emailed = 1 WHERE id = ?1").bind(id).run();
    } catch (e) { console.error("email failed: " + (e && e.message)); }
  }
  return json({ ok: true, id, emailed, replies: Boolean(key), ...(report.advanced ? { advanced: true } : {}),
                ...(message ? { message } : {}) }, 201);
}

/** A plain-text email with the report attached, sent through Cloudflare Email Routing (`send_email` binding). */
export function emailText(report, created, from, to, lastToday = false) {
  const b64 = (s) => {
    const bytes = new TextEncoder().encode(s);
    let binary = "";
    for (let i = 0; i < bytes.length; i += 0x8000) binary += String.fromCharCode(...bytes.subarray(i, i + 0x8000));
    return btoa(binary);
  };
  const wrap = (s) => s.replace(/.{1,76}/g, (line) => line + "\r\n");
  const subject = `Alloy ${report.advanced ? "advanced " : ""}diagnostics: ${report.game} (Alloy ${report.alloyVersion || "?"})`.replace(/[\r\n]/g, " ");
  const boundary = "alloy-" + crypto.randomUUID();
  // An advanced report can be 1.5 MB, so its email carries the start of it and the admin page has all of it.
  let attached = report.body;
  if (report.advanced && attached.length > ADVANCED_EMAIL_CHARS) {
    const cut = /[\uD800-\uDBFF]/.test(attached[ADVANCED_EMAIL_CHARS - 1]) ? ADVANCED_EMAIL_CHARS - 1 : ADVANCED_EMAIL_CHARS;
    attached = attached.slice(0, cut);
  }
  const whole = attached.length === report.body.length;
  const intro = `Sent from Alloy's Diagnostics at ${created}.\n\nGame: ${report.game}\nAlloy: ${report.alloyVersion}\n\n`
    + (report.note ? `What happened, in their words:\n${report.note}\n\n` : "")
    + (report.advanced ? "This is an advanced diagnostics report.\n" : "")
    + (whole ? "The full report is attached.\n"
      : `It is ${report.body.length} characters long. The first ${attached.length} are attached; the full report is on the admin page.\n`)
    + (lastToday ? `\nThis is email number ${DAILY_LIMITS.emails} today, the most this service sends in a day. `
      + "Reports that arrive later today are stored without an email: see the admin page.\n" : "");
  const name = report.game.replace(/[^A-Za-z0-9 ._-]/g, "").slice(0, 60).trim() || "game";
  return [
    `From: Alloy diagnostics <${from}>`, `To: ${to}`, `Subject: =?UTF-8?B?${b64(subject)}?=`,
    `Date: ${new Date(created).toUTCString()}`, `Message-ID: <${crypto.randomUUID()}@${from.split("@")[1]}>`,
    "MIME-Version: 1.0", `Content-Type: multipart/mixed; boundary="${boundary}"`, "",
    `--${boundary}`, "Content-Type: text/plain; charset=utf-8", "Content-Transfer-Encoding: base64", "", wrap(b64(intro)),
    `--${boundary}`, `Content-Type: text/markdown; charset=utf-8; name="Alloy report - ${name}.md"`,
    `Content-Disposition: attachment; filename="Alloy report - ${name}.md"`, "Content-Transfer-Encoding: base64", "",
    wrap(b64(attached)), `--${boundary}--`, "",
  ].join("\r\n");
}

async function sendEmail(env, report, created, lastToday = false) {
  const from = env.SUPPORT_FROM || "alloy@flake.co.in";
  const to = env.SUPPORT_TO || "support@flake.co.in";
  const EmailMessage = env.EmailMessage || (await import("cloudflare:email")).EmailMessage;
  await env.SUPPORT_EMAIL.send(new EmailMessage(from, to, emailText(report, created, from, to, lastToday)));
}

/** Newest first, a page at a time: `next` is the id to pass as ?before= for the following page, or null at the end. */
async function listDiagnostics(url, env) {
  await chatTables(env);
  const before = Number(url.searchParams.get("before"));
  const limit = Math.min(Math.max(Math.floor(Number(url.searchParams.get("limit"))) || 500, 1), 1000);
  const advanced = (await ensureColumn(env, ...ADVANCED_COLUMN)) ? "d.advanced" : "0";
  const said = await ensureColumn(env, ...DIAGNOSTICS_SENT_COLUMN);
  const { results } = await env.DB.prepare(
    `SELECT d.id, d.created_at, d.game, d.alloy_version, d.note, d.emailed, length(d.body) AS size, ${advanced} AS advanced, ` +
    `${diagnosticsSent(said)} AS sent_by, (${said ? "d.sent_by" : "NULL"} IS NULL) AS sent_by_inferred, ` +
    "(t.diagnostic_id IS NOT NULL) AS can_reply, " +
    "(SELECT COUNT(*) FROM messages m WHERE m.diagnostic_id = d.id) AS message_count, " +
    "(SELECT COUNT(*) FROM messages m WHERE m.diagnostic_id = d.id AND m.sender = 'flake' AND m.auto = 0) AS flake_count, " +
    "(SELECT m.sender FROM messages m WHERE m.diagnostic_id = d.id ORDER BY m.id DESC LIMIT 1) AS last_from " +
    "FROM diagnostics d LEFT JOIN threads t ON t.diagnostic_id = d.id WHERE d.id < ?1 ORDER BY d.id DESC LIMIT " + limit)
    .bind(Number.isInteger(before) && before > 0 ? before : Number.MAX_SAFE_INTEGER).all();
  return json({ diagnostics: results.map((d) => ({ ...d, advanced: Boolean(d.advanced), can_reply: Boolean(d.can_reply),
                                                   sent_by_inferred: Boolean(d.sent_by_inferred) })),
                next: results.length === limit ? results[results.length - 1].id : null });
}

// MARK: Many reports at once
//
// The admin page downloads and answers reports in bulk. Cloudflare's free plan allows about 50 database queries for
// one request, and the rate limit in front of this Worker allows 20 requests a minute, so neither of these may cost
// a query or a request per report: the ids travel as one JSON list and SQLite's json_each() unpacks it.

export const MAX_IDS = 1000;
const EXPORT_BUDGET = 8_000_000;   // characters of report text in one answer

/** A list of 1 to MAX_IDS different report numbers, or null. */
function idList(value) {
  if (!Array.isArray(value)) return null;
  const ids = [...new Set(value.filter((n) => Number.isInteger(n) && n > 0))];
  return ids.length > 0 && ids.length <= MAX_IDS && ids.length === new Set(value).size ? ids : null;
}

async function exportDiagnostics(request, env) {
  const { body, response } = await readJSON(request, 20_000);
  if (response) return response;
  const ids = idList(body.ids);
  if (!ids) return json({ error: `ids must be 1 to ${MAX_IDS} report numbers` }, 400);
  const sizes = new Map((await env.DB.prepare(
    "SELECT id, length(body) + length(COALESCE(note, '')) AS size FROM diagnostics WHERE id IN (SELECT value FROM json_each(?1))")
    .bind(JSON.stringify(ids)).all()).results.map((r) => [r.id, Number(r.size)]));
  // In the order asked for, until the answer is full. The first always goes in, however large it is.
  const budget = Number(env.EXPORT_BUDGET) || EXPORT_BUDGET;
  const take = [], rest = [], missing = [];
  let total = 0;
  for (const id of ids) {
    if (!sizes.has(id)) { missing.push(id); continue; }
    if (rest.length || (take.length && total + sizes.get(id) > budget)) { rest.push(id); continue; }
    take.push(id);
    total += sizes.get(id);
  }
  if (!take.length) return json({ reports: [], rest, missing });
  const list = JSON.stringify(take);
  const advanced = (await ensureColumn(env, ...ADVANCED_COLUMN)) ? "d.advanced" : "0";
  const found = (await env.DB.prepare(
    `SELECT d.id, d.created_at, d.game, d.alloy_version, d.note, d.body, ${advanced} AS advanced, (t.diagnostic_id IS NOT NULL) AS can_reply ` +
    "FROM diagnostics d LEFT JOIN threads t ON t.diagnostic_id = d.id WHERE d.id IN (SELECT value FROM json_each(?1))")
    .bind(list).all()).results;
  await chatTables(env);
  const messages = (await env.DB.prepare(
    "SELECT id, diagnostic_id, sender, body, card, auto, created_at FROM messages " +
    "WHERE diagnostic_id IN (SELECT value FROM json_each(?1)) ORDER BY id").bind(list).all()).results;
  const byId = new Map(found.map((d) => [d.id, { ...d, advanced: Boolean(d.advanced), can_reply: Boolean(d.can_reply), messages: [] }]));
  for (const m of messages) {
    const report = byId.get(m.diagnostic_id);
    if (report) report.messages.push(messageOut(m));
  }
  return json({ reports: take.map((id) => byId.get(id)).filter(Boolean), rest, missing });
}

/** One reply to many reports, in a single statement. A report without a reply key (Alloy before 2.1) gets none, and
 *  neither does a conversation that already holds exactly this text from Flake, so sending twice does no harm. */
async function messageMany(request, env) {
  const { body, response } = await readJSON(request, MAX_MESSAGE * 6 + 30_000);
  if (response) return response;
  const ids = idList(body.ids);
  if (!ids) return json({ error: `ids must be 1 to ${MAX_IDS} report numbers` }, 400);
  const text = cleanMessage(body.body);
  if (!text) return json({ error: "write a message first" }, 400);
  const { card, error } = validateCard(body.card, "flake");
  if (error) return json({ error }, 400);
  await chatTables(env);
  const filled = `substr(replace(replace(?2, '{version}', d.alloy_version), '{game}', d.game), 1, ${MAX_MESSAGE})`;
  const { results } = await env.DB.prepare(
    "INSERT INTO messages (diagnostic_id, sender, body, created_at, card) " +
    `SELECT d.id, 'flake', ${filled}, ?3, ?4 FROM diagnostics d JOIN threads t ON t.diagnostic_id = d.id ` +
    "WHERE d.id IN (SELECT value FROM json_each(?1)) " +
    `AND NOT EXISTS (SELECT 1 FROM messages m WHERE m.diagnostic_id = d.id AND m.sender = 'flake' AND m.body = ${filled}) ` +
    (body.skipAnswered === true
      ? "AND NOT EXISTS (SELECT 1 FROM messages m WHERE m.diagnostic_id = d.id AND m.sender = 'flake' AND m.auto = 0) " : "") +
    "RETURNING diagnostic_id").bind(JSON.stringify(ids), text, new Date().toISOString(), card).all();
  const sent = results.map((r) => r.diagnostic_id);
  return json({ ok: true, sent, skipped: ids.length - sent.length }, 201);
}

async function oneDiagnostics(id, env) {
  const { results } = await env.DB.prepare("SELECT * FROM diagnostics WHERE id = ?1").bind(id).all();
  if (!results.length) return json({ error: "no such report" }, 404);
  const thread = await env.DB.prepare("SELECT diagnostic_id FROM threads WHERE diagnostic_id = ?1").bind(id).all();
  return json({ ...results[0], advanced: Boolean(results[0].advanced), can_reply: thread.results.length > 0,
                messages: await conversation(env, id) });
}

async function removeDiagnostics(id, env) {
  const result = await env.DB.prepare("DELETE FROM diagnostics WHERE id = ?1").bind(id).run();
  if (!(result.meta && result.meta.changes)) return json({ error: "no such report" }, 404);
  await env.DB.prepare("DELETE FROM messages WHERE diagnostic_id = ?1").bind(id).run();
  await env.DB.prepare("DELETE FROM threads WHERE diagnostic_id = ?1").bind(id).run();
  return json({ ok: true });
}

// MARK: Replies
//
// A conversation belongs to one diagnostic report. When Alloy sends a report it makes a random key (32 bytes) and
// keeps it on the Mac; the server stores only its SHA-256 hash. Alloy asks for replies with the report's id and the
// key, so only the Mac that sent the report can read them, and the server never learns who that is.

export const MAX_MESSAGE = 4000;
export const MAX_CARD = 3000;       // characters of a card's JSON
const REPLY_KEY = /^[A-Za-z0-9_-]{32,64}$/;
export const MAX_PLAYER_MESSAGES = 120;   // per conversation, so one key can't fill the database
const MAX_THREADS_PER_CHECK = 50;

// The two kinds of conversation: one that belongs to a diagnostic report ("report": tables threads and messages,
// as since Alloy 2.1) and one that doesn't ("chat": a message written under Messages, or the conversation behind a
// "no" to "Did the game work well?"). Both work the same way and differ only in where they are stored.
const STORES = {
  report: { threads: "threads", id: "diagnostic_id", messages: "messages", of: "diagnostic_id" },
  chat: { threads: "chats", id: "id", messages: "chat_messages", of: "chat_id" },
};
const CHAT_TABLES = [
  `CREATE TABLE IF NOT EXISTS chats (id INTEGER PRIMARY KEY AUTOINCREMENT, key_hash TEXT NOT NULL, created_at TEXT NOT NULL,
    kind TEXT NOT NULL DEFAULT 'direct' CHECK (kind IN ('direct', 'answer')), game TEXT NOT NULL DEFAULT '',
    alloy_version TEXT NOT NULL DEFAULT '', answer_id INTEGER)`,
  `CREATE TABLE IF NOT EXISTS chat_messages (id INTEGER PRIMARY KEY AUTOINCREMENT, chat_id INTEGER NOT NULL,
    sender TEXT NOT NULL CHECK (sender IN ('flake', 'player')), body TEXT NOT NULL, created_at TEXT NOT NULL,
    card TEXT, auto INTEGER NOT NULL DEFAULT 0)`,
  "CREATE INDEX IF NOT EXISTS chat_messages_by_chat ON chat_messages (chat_id, id)",
  "CREATE INDEX IF NOT EXISTS chats_by_answer ON chats (answer_id)",
  "CREATE TABLE IF NOT EXISTS settings (name TEXT PRIMARY KEY, value TEXT NOT NULL)",
];
const chatTablesMade = new WeakSet();

/** The newer tables and columns are made the first time they are needed, so putting this Worker live needs no
 *  database step, and the Worker before it still works on the same database. */
async function chatTables(env) {
  if (chatTablesMade.has(env.DB)) return;
  for (const sql of CHAT_TABLES) await env.DB.prepare(sql).run();
  await ensureColumn(env, "messages", "card", "TEXT");
  await ensureColumn(env, "messages", "auto", "INTEGER NOT NULL DEFAULT 0");
  await ensureColumn(env, "reports", "alloy_version", "TEXT NOT NULL DEFAULT ''");
  await ensureColumn(env, "reports", "engine", "TEXT NOT NULL DEFAULT ''");
  chatTablesMade.add(env.DB);
}

async function sha256(text) {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text));
  return [...new Uint8Array(digest)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

function cleanMessage(value) {
  return typeof value === "string"
    ? value.replace(/[\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F]/g, "").trim().slice(0, MAX_MESSAGE) : "";
}

/** A version as Alloy writes it ("3.0.2", "3.0.2 (344)"), or "". */
function versionText(value) {
  const text = typeof value === "string" ? value.trim() : "";
  return /^[0-9A-Za-z.\- ()]{1,40}$/.test(text) ? text : "";
}

// What a card may be. Flake's cards offer something; Alloy decides what each one does and shows the player exactly
// what would change, so the server only checks the shape. A player's Alloy sends "event" (a card was used or undone).
export const FLAKE_CARDS = ["setting", "engine", "settings", "diagnostics", "update"];
export const PLAYER_CARDS = ["event"];

/** The card as the text to store, or null when there is none. */
export function validateCard(value, from) {
  if (value === undefined || value === null) return { card: null };
  if (typeof value !== "object" || Array.isArray(value)) return { error: "card must be an object" };
  if (!(from === "flake" ? FLAKE_CARDS : PLAYER_CARDS).includes(value.type)) return { error: "no such kind of card" };
  const text = JSON.stringify(value).replace(/[\u0000-\u001F\u007F]/g, "");
  if (text.length > MAX_CARD) return { error: `card is longer than ${MAX_CARD} characters` };
  return { card: text };
}

function messageOut(m) {
  let card = null;
  if (m.card) { try { card = JSON.parse(m.card); } catch { card = null; } }
  return { id: m.id, from: m.sender, body: m.body, createdAt: m.created_at, ...(card ? { card } : {}), ...(m.auto ? { auto: true } : {}) };
}

async function conversation(env, id, kind = "report") {
  await chatTables(env);
  const store = STORES[kind];
  const { results } = await env.DB.prepare(
    `SELECT id, sender, body, card, auto, created_at FROM ${store.messages} WHERE ${store.of} = ?1 ORDER BY id`).bind(id).all();
  return results.map(messageOut);
}

/** True when `key` is the one Alloy made for conversation `id`. */
async function keyOpens(env, id, key, kind = "report") {
  if (!Number.isInteger(id) || id < 1 || typeof key !== "string" || !REPLY_KEY.test(key)) return false;
  if (kind === "chat") await chatTables(env);
  const store = STORES[kind];
  const { results } = await env.DB.prepare(`SELECT key_hash FROM ${store.threads} WHERE ${store.id} = ?1`).bind(id).all();
  return results.length > 0 && results[0].key_hash === await sha256(key);
}

/** Alloy asks about its conversations. Two queries for each kind however many are asked about: Alloy asks every few
 *  minutes while it is open, so this is the address used most. */
async function checkReplies(request, env) {
  const { body, response } = await readJSON(request, 20_000);
  if (response) return response;
  if (!Array.isArray(body.threads)) return json({ error: "threads is required" }, 400);
  const asked = body.threads.slice(0, MAX_THREADS_PER_CHECK).filter((t) => t && Number.isInteger(t.id));
  const threads = [], closed = [], closedChats = [];
  for (const kind of ["report", "chat"]) {
    const mine = asked.filter((t) => (t.kind === "chat") === (kind === "chat"));
    if (!mine.length) continue;
    await chatTables(env);
    const store = STORES[kind];
    const ids = JSON.stringify([...new Set(mine.map((t) => t.id))]);
    const hashes = new Map((await env.DB.prepare(
      `SELECT ${store.id} AS id, key_hash FROM ${store.threads} WHERE ${store.id} IN (SELECT value FROM json_each(?1))`)
      .bind(ids).all()).results.map((r) => [r.id, r.key_hash]));
    const open = [];
    for (const t of mine) {
      const fits = typeof t.key === "string" && REPLY_KEY.test(t.key) && hashes.has(t.id) && hashes.get(t.id) === await sha256(t.key);
      if (fits) open.push(t.id);
      else (kind === "chat" ? closedChats : closed).push(t.id);   // deleted, or not this key: Alloy stops asking
    }
    if (!open.length) continue;
    const rows = (await env.DB.prepare(
      `SELECT id, ${store.of} AS thread, sender, body, card, auto, created_at FROM ${store.messages} ` +
      `WHERE ${store.of} IN (SELECT value FROM json_each(?1)) ORDER BY id`).bind(JSON.stringify(open)).all()).results;
    const byThread = new Map(open.map((id) => [id, []]));
    for (const m of rows) byThread.get(m.thread).push(messageOut(m));
    for (const id of open) threads.push({ id, ...(kind === "chat" ? { kind } : {}), messages: byThread.get(id) });
  }
  return json({ threads, closed, ...(closedChats.length ? { closedChats } : {}) });
}

async function playerMessage(request, env) {
  const { body, response } = await readJSON(request, MAX_MESSAGE * 6 + MAX_CARD + 1000);
  if (response) return response;
  const kind = body.kind === "chat" ? "chat" : "report";
  if (!(await keyOpens(env, body.id, body.key, kind))) return json({ error: "no such conversation" }, 404);
  const text = cleanMessage(body.body);
  if (!text) return json({ error: "body is required" }, 400);
  const { card, error } = validateCard(body.card, "player");
  if (error) return json({ error }, 400);
  await chatTables(env);
  const store = STORES[kind];
  const { results } = await env.DB.prepare(
    `SELECT COUNT(*) AS n FROM ${store.messages} WHERE ${store.of} = ?1 AND sender = 'player'`).bind(body.id).all();
  if (results[0].n >= MAX_PLAYER_MESSAGES) return json({ error: "this conversation is full; email support instead" }, 429);
  return json({ ok: true, message: await storeMessage(env, kind, body.id, "player", text, card) }, 201);
}

async function flakeMessage(id, request, env, kind) {
  const { body, response } = await readJSON(request, MAX_MESSAGE * 6 + MAX_CARD + 1000);
  if (response) return response;
  const text = cleanMessage(body.body);
  if (!text) return json({ error: "write a reply first" }, 400);
  const { card, error } = validateCard(body.card, "flake");
  if (error) return json({ error }, 400);
  await chatTables(env);
  const store = STORES[kind];
  const { results } = await env.DB.prepare(`SELECT ${store.id} FROM ${store.threads} WHERE ${store.id} = ?1`).bind(id).all();
  if (!results.length) {
    return json(kind === "chat" ? { error: "no such conversation" }
      : { error: "This report came from an Alloy without replies (before 2.1), so it can't be answered in Alloy." }, kind === "chat" ? 404 : 409);
  }
  return json({ ok: true, message: await storeMessage(env, kind, id, "flake", text, card) }, 201);
}

async function storeMessage(env, kind, id, sender, text, card = null, auto = false) {
  await chatTables(env);
  const store = STORES[kind];
  const created = new Date().toISOString();
  const result = await env.DB.prepare(
    `INSERT INTO ${store.messages} (${store.of}, sender, body, created_at, card, auto) VALUES (?1, ?2, ?3, ?4, ?5, ?6)`)
    .bind(id, sender, text, created, card, auto ? 1 : 0).run();
  return messageOut({ id: result.meta && result.meta.last_row_id, sender, body: text, created_at: created, card, auto: auto ? 1 : 0 });
}

// MARK: Messages to Flake that belong to no report

/** A new conversation, opened by the player's first message. */
async function startChat(request, env) {
  const { body, response } = await readJSON(request, MAX_MESSAGE * 6 + 2000);
  if (response) return response;
  if (typeof body.key !== "string" || !REPLY_KEY.test(body.key)) return json({ error: "key is required" }, 400);
  const text = cleanMessage(body.body);
  if (!text) return json({ error: "body is required" }, 400);
  const game = typeof body.game === "string" ? clean(body.game).slice(0, MAX_GAME) : "";
  if ((await countIntake(env, { answers: 1 })).answers > DAILY_LIMITS.answers) return json({ error: FULL }, 429);
  await chatTables(env);
  const created = new Date().toISOString();
  const result = await env.DB.prepare(
    "INSERT INTO chats (key_hash, created_at, kind, game, alloy_version) VALUES (?1, ?2, 'direct', ?3, ?4)")
    .bind(await sha256(body.key), created, game, versionText(body.alloyVersion)).run();
  const id = result.meta && result.meta.last_row_id;
  return json({ ok: true, id, message: await storeMessage(env, "chat", id, "player", text) }, 201);
}

const LAST = (store, column) => `(SELECT m.${column} FROM ${store.messages} m WHERE m.${store.of} = c.id ORDER BY m.id DESC LIMIT 1)`;

/** Conversations that belong to no report. ?answers=1 adds those behind a "no" that nobody has written in yet. */
async function listChats(url, env) {
  await chatTables(env);
  const store = STORES.chat;
  const all = url.searchParams.get("answers") === "1";
  const { results } = await env.DB.prepare(
    "SELECT c.id, c.kind, c.game, c.alloy_version, c.created_at, c.answer_id, r.review, " +
    "(SELECT COUNT(*) FROM chat_messages m WHERE m.chat_id = c.id) AS message_count, " +
    `${LAST(store, "sender")} AS last_from, ${LAST(store, "body")} AS last_body, ${LAST(store, "created_at")} AS last_at ` +
    "FROM chats c LEFT JOIN reports r ON r.id = c.answer_id " +
    (all ? "" : "WHERE c.kind = 'direct' OR EXISTS (SELECT 1 FROM chat_messages m WHERE m.chat_id = c.id) ") +
    "ORDER BY COALESCE(last_at, c.created_at) DESC LIMIT 1000").all();
  return json({ chats: results });
}

async function oneChat(id, env) {
  await chatTables(env);
  const { results } = await env.DB.prepare(
    "SELECT c.id, c.kind, c.game, c.alloy_version, c.created_at, c.answer_id, r.review, r.created_at AS answered_at " +
    "FROM chats c LEFT JOIN reports r ON r.id = c.answer_id WHERE c.id = ?1").bind(id).all();
  if (!results.length) return json({ error: "no such conversation" }, 404);
  return json({ ...results[0], messages: await conversation(env, id, "chat") });
}

async function removeChat(id, env) {
  await chatTables(env);
  const result = await env.DB.prepare("DELETE FROM chats WHERE id = ?1").bind(id).run();
  if (!(result.meta && result.meta.changes)) return json({ error: "no such conversation" }, 404);
  await env.DB.prepare("DELETE FROM chat_messages WHERE chat_id = ?1").bind(id).run();
  return json({ ok: true });
}

/** Every conversation with at least one message, of both kinds, newest activity first: the admin page's inbox. */
async function inbox(url, env) {
  await chatTables(env);
  const limit = Math.min(Math.max(Math.floor(Number(url.searchParams.get("limit"))) || 300, 1), 1000);
  const last = (column) => `(SELECT m.${column} FROM messages m WHERE m.diagnostic_id = c.diagnostic_id ORDER BY m.id DESC LIMIT 1)`;
  const reports = (await env.DB.prepare(
    "SELECT 'report' AS kind, c.diagnostic_id AS id, d.game, d.alloy_version, d.created_at, d.note AS said, " +
    "(SELECT COUNT(*) FROM messages m WHERE m.diagnostic_id = c.diagnostic_id) AS message_count, " +
    `${last("sender")} AS last_from, ${last("body")} AS last_body, ${last("created_at")} AS last_at, ${last("auto")} AS last_auto ` +
    "FROM threads c JOIN diagnostics d ON d.id = c.diagnostic_id " +
    "WHERE EXISTS (SELECT 1 FROM messages m WHERE m.diagnostic_id = c.diagnostic_id) ORDER BY last_at DESC LIMIT " + limit).all()).results;
  const store = STORES.chat;
  const chats = (await env.DB.prepare(
    "SELECT c.kind, c.id, c.game, c.alloy_version, c.created_at, r.review AS said, " +
    "(SELECT COUNT(*) FROM chat_messages m WHERE m.chat_id = c.id) AS message_count, " +
    `${LAST(store, "sender")} AS last_from, ${LAST(store, "body")} AS last_body, ${LAST(store, "created_at")} AS last_at, ${LAST(store, "auto")} AS last_auto ` +
    "FROM chats c LEFT JOIN reports r ON r.id = c.answer_id " +
    "WHERE EXISTS (SELECT 1 FROM chat_messages m WHERE m.chat_id = c.id) ORDER BY last_at DESC LIMIT " + limit).all()).results;
  const all = [...reports, ...chats].sort((a, b) => (a.last_at < b.last_at ? 1 : a.last_at > b.last_at ? -1 : 0)).slice(0, limit);
  return json({ conversations: all.map((c) => ({ ...c, last_auto: Boolean(c.last_auto), waiting: c.last_from === "player" })) });
}

// MARK: Settings, and the automatic reply to a report from an older Alloy
//
// Flake fixes a lot with each release, and many reports come from the release before. When the admin page says which
// version is the newest and turns the automatic reply on, a report from an older one is answered at once: it may
// already be fixed, here is the update. The reply carries an "update" card, which Alloy 3.0.3 and later show as a
// button; an older Alloy shows the text, which says where to update.

export const DEFAULT_AUTO_REPLY =
  "Thanks for the report. You sent it from Alloy {version}, and the newest is {latest}. We get many reports and fix a lot " +
  "with each release, so this may already be fixed. Please update Alloy (the Alloy menu, Check for Updates, or " +
  "flake.co.in) and try {game} again. If it still happens there, send diagnostics once more and we'll look into it.";
const SETTINGS = { latestVersion: "", autoReply: false, autoReplyText: "" };

async function readSettings(env) {
  await chatTables(env);
  const { results } = await env.DB.prepare("SELECT name, value FROM settings").all();
  const stored = Object.fromEntries(results.map((r) => [r.name, r.value]));
  return { latestVersion: stored.latestVersion || "", autoReply: stored.autoReply === "1",
           autoReplyText: stored.autoReplyText || "", defaultAutoReplyText: DEFAULT_AUTO_REPLY };
}

async function changeSettings(request, env) {
  const { body, response } = await readJSON(request, MAX_MESSAGE * 6 + 1000);
  if (response) return response;
  const next = {};
  if (body.latestVersion !== undefined) {
    const version = typeof body.latestVersion === "string" ? body.latestVersion.trim() : null;
    if (version === null || (version && !versionNumbers(version))) return json({ error: "the newest version must look like 3.0.3" }, 400);
    next.latestVersion = version.slice(0, 20);
  }
  if (body.autoReply !== undefined) {
    if (typeof body.autoReply !== "boolean") return json({ error: "autoReply must be true or false" }, 400);
    next.autoReply = body.autoReply ? "1" : "0";
  }
  if (body.autoReplyText !== undefined) {
    if (typeof body.autoReplyText !== "string") return json({ error: "the reply must be text" }, 400);
    next.autoReplyText = cleanMessage(body.autoReplyText);
  }
  await chatTables(env);
  for (const name of Object.keys(SETTINGS)) {
    if (next[name] === undefined) continue;
    await env.DB.prepare("INSERT INTO settings (name, value) VALUES (?1, ?2) ON CONFLICT (name) DO UPDATE SET value = ?2")
      .bind(name, next[name]).run();
  }
  return json({ ok: true, settings: await readSettings(env) });
}

/** [3, 0, 2] from "3.0.2" or "3.0.2 (344)"; null when the text holds no version. */
export function versionNumbers(text) {
  const found = /(\d{1,4}(?:\.\d{1,4}){0,3})/.exec(typeof text === "string" ? text : "");
  return found ? found[1].split(".").map(Number) : null;
}

/** True when version `a` is older than `b`. False when either can't be read: no guessing. */
export function olderVersion(a, b) {
  const x = versionNumbers(a), y = versionNumbers(b);
  if (!x || !y) return false;
  for (let i = 0; i < Math.max(x.length, y.length); i++) {
    if ((x[i] || 0) !== (y[i] || 0)) return (x[i] || 0) < (y[i] || 0);
  }
  return false;
}

async function autoReply(env, id, report) {
  const settings = await readSettings(env);
  if (!settings.autoReply || !olderVersion(report.alloyVersion, settings.latestVersion)) return null;
  const text = (settings.autoReplyText || DEFAULT_AUTO_REPLY)
    .replaceAll("{version}", report.alloyVersion).replaceAll("{latest}", settings.latestVersion).replaceAll("{game}", report.game)
    .slice(0, MAX_MESSAGE);
  return storeMessage(env, "report", id, "flake", text, JSON.stringify({ type: "update", version: settings.latestVersion }), true);
}

// MARK: Notice board
//
// Short notices Flake writes on the admin page; flake.co.in shows the published ones. They are plain text, and the
// site puts them on the page as text (never as HTML), so nothing written here can run in a visitor's browser.
// Nothing about who reads the board is stored.

export const MAX_NOTICE_TITLE = 120;
export const MAX_NOTICE_TEXT = 30000; // room for a release's whole list of fixes (3.0.2's is about 20,000)
export const MAX_NOTICE_TAG = 24;
export const MAX_NOTICES = 300;
const NOTICES_SHOWN = 100;
const NOTICES_TABLE = `CREATE TABLE IF NOT EXISTS notices (id INTEGER PRIMARY KEY AUTOINCREMENT, title TEXT NOT NULL,
  body TEXT NOT NULL, tag TEXT NOT NULL DEFAULT '', pinned INTEGER NOT NULL DEFAULT 0 CHECK (pinned IN (0, 1)),
  published INTEGER NOT NULL DEFAULT 1 CHECK (published IN (0, 1)), created INTEGER NOT NULL, updated INTEGER NOT NULL)`;
const noticeTables = new WeakSet();

/** The table is made the first time it is needed, so putting this Worker live needs no database step. */
async function noticesTable(env) {
  if (noticeTables.has(env.DB)) return;
  await env.DB.prepare(NOTICES_TABLE).run();
  noticeTables.add(env.DB);
}

export function validateNotice(body) {
  if (!body || typeof body !== "object" || Array.isArray(body)) return { error: "expected a JSON object" };
  const title = typeof body.title === "string" ? clean(body.title) : "";
  if (!title) return { error: "a notice needs a title" };
  if (title.length > MAX_NOTICE_TITLE) return { error: `the title is longer than ${MAX_NOTICE_TITLE} characters` };
  const text = typeof body.body === "string" ? clean(body.body, true).replace(/\n{3,}/g, "\n\n") : "";
  if (!text) return { error: "a notice needs some text" };
  if (text.length > MAX_NOTICE_TEXT) return { error: `the text is longer than ${MAX_NOTICE_TEXT} characters` };
  if (body.tag != null && typeof body.tag !== "string") return { error: "the label must be text" };
  const tag = body.tag ? clean(body.tag) : "";
  if (tag.length > MAX_NOTICE_TAG) return { error: `the label is longer than ${MAX_NOTICE_TAG} characters` };
  for (const field of ["pinned", "published"]) {
    if (body[field] != null && typeof body[field] !== "boolean") return { error: `${field} must be true or false` };
  }
  return { notice: { title, body: text, tag, pinned: body.pinned === true, published: body.published !== false } };
}

const noticeOut = (row) => ({ ...row, pinned: row.pinned === 1, published: row.published === 1 });

async function publicNotices(env) {
  await noticesTable(env);
  const views = (await ensureColumn(env, ...VIEWS_COLUMN)) ? "views" : "0 AS views";
  const { results } = await env.DB.prepare(
    `SELECT id, title, body, tag, pinned, created, updated, ${views} FROM notices WHERE published = 1
      ORDER BY pinned DESC, created DESC, id DESC LIMIT ${NOTICES_SHOWN}`).all();
  // A minute in the browser and at Cloudflare: the board is read by every visitor, and a notice may take that long.
  return json({ notices: results.map((row) => ({ ...row, pinned: row.pinned === 1 })) }, 200,
              { "Cache-Control": "public, max-age=60" });
}

async function allNotices(env) {
  await noticesTable(env);
  const views = (await ensureColumn(env, ...VIEWS_COLUMN)) ? "views" : "0 AS views";
  const { results } = await env.DB.prepare(
    `SELECT id, title, body, tag, pinned, published, created, updated, ${views} FROM notices ORDER BY created DESC, id DESC`).all();
  return json({ notices: results.map(noticeOut) });
}

// How many times each notice was shown. The site sends the numbers of the notices it has just put on the page, once
// for each visit to the board, and the count goes up by one. That is all: no address, no cookie, nothing that tells
// one visitor from another, so the same person reading twice counts twice. A day takes only so many.
const VIEWS_COLUMN = ["notices", "views", "INTEGER NOT NULL DEFAULT 0"];
export const DAILY_VIEWS = 300_000;

async function countViews(request, env) {
  const { body, response } = await readJSON(request, 4000);
  if (response) return response;
  const ids = Array.isArray(body.ids) ? [...new Set(body.ids.filter((n) => Number.isInteger(n) && n > 0))].slice(0, NOTICES_SHOWN) : [];
  if (!ids.length) return json({ error: "ids is required" }, 400);
  await noticesTable(env);
  if (!(await ensureColumn(env, ...VIEWS_COLUMN))) return json({ ok: true, counted: 0 });
  if (!(await ensureColumn(env, "intake", "views", "INTEGER NOT NULL DEFAULT 0"))) {
    await countIntake(env, {});   // makes the day's table, then the column
    if (!(await ensureColumn(env, "intake", "views", "INTEGER NOT NULL DEFAULT 0"))) return json({ ok: true, counted: 0 });
  }
  const today = (await env.DB.prepare(
    `INSERT INTO intake (day, views) VALUES (?1, ?2) ON CONFLICT (day) DO UPDATE SET views = views + ?2 RETURNING views`)
    .bind(new Date().toISOString().slice(0, 10), ids.length).all()).results[0].views;
  if (today > DAILY_VIEWS) return json({ ok: true, counted: 0 });
  const result = await env.DB.prepare(
    "UPDATE notices SET views = views + 1 WHERE published = 1 AND id IN (SELECT value FROM json_each(?1))").bind(JSON.stringify(ids)).run();
  return json({ ok: true, counted: (result.meta && result.meta.changes) || 0 });
}

async function createNotice(request, env) {
  const { body, response } = await readJSON(request, MAX_NOTICE_TEXT * 4 + 2048);
  if (response) return response;
  const { notice, error } = validateNotice(body);
  if (error) return json({ error }, 400);
  await noticesTable(env);
  const count = await env.DB.prepare("SELECT COUNT(*) AS n FROM notices").all();
  if (count.results[0].n >= MAX_NOTICES) return json({ error: `the board holds ${MAX_NOTICES} notices: remove an old one first` }, 409);
  const now = Date.now();
  const result = await env.DB.prepare(
    "INSERT INTO notices (title, body, tag, pinned, published, created, updated) VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?6)")
    .bind(notice.title, notice.body, notice.tag, notice.pinned ? 1 : 0, notice.published ? 1 : 0, now).run();
  return json({ ok: true, notice: { id: result.meta && result.meta.last_row_id, ...notice, created: now, updated: now } }, 201);
}

async function changeNotice(id, request, env) {
  const { body, response } = await readJSON(request, MAX_NOTICE_TEXT * 4 + 2048);
  if (response) return response;
  const { notice, error } = validateNotice(body);
  if (error) return json({ error }, 400);
  await noticesTable(env);
  const { results } = await env.DB.prepare("SELECT published, created FROM notices WHERE id = ?1").bind(id).all();
  if (!results.length) return json({ error: "no such notice" }, 404);
  const now = Date.now();
  // A draft gets its date on the day it goes up, not the day it was started.
  const created = results[0].published === 0 && notice.published ? now : results[0].created;
  await env.DB.prepare(
    "UPDATE notices SET title = ?1, body = ?2, tag = ?3, pinned = ?4, published = ?5, created = ?6, updated = ?7 WHERE id = ?8")
    .bind(notice.title, notice.body, notice.tag, notice.pinned ? 1 : 0, notice.published ? 1 : 0, created, now, id).run();
  return json({ ok: true, notice: { id, ...notice, created, updated: now } });
}

async function removeNotice(id, env) {
  await noticesTable(env);
  const result = await env.DB.prepare("DELETE FROM notices WHERE id = ?1").bind(id).run();
  return (result.meta && result.meta.changes) ? json({ ok: true }) : json({ error: "no such notice" }, 404);
}

// MARK: People to tell when donations open
//
// flake.co.in/donate/ says donations open soon and offers to say when. Someone who asks leaves an email address;
// the address and the time are all that is kept. Nothing is sent from here: Flake writes to them once, by hand, with
// the list from the admin page. Whether an address is already on the list is never said to the person asking.

export const MAX_EMAIL = 254;
const SUPPORTERS_TABLE = "CREATE TABLE IF NOT EXISTS supporters (email TEXT PRIMARY KEY, created TEXT NOT NULL)";
const supporterTables = new WeakSet();

async function supportersTable(env) {
  if (supporterTables.has(env.DB)) return;
  await env.DB.prepare(SUPPORTERS_TABLE).run();
  supporterTables.add(env.DB);
}

/** The address trimmed and in lower case, or null when it isn't one: one @ with something before it, a domain with a
 *  dot and no empty part, and no spaces, control characters or characters that separate addresses in a list. */
export function validEmail(value) {
  if (typeof value !== "string") return null;
  const email = value.trim().toLowerCase();
  if (!email || email.length > MAX_EMAIL) return null;
  if (/[\s\u0000-\u001F\u007F-\u009F\u200B-\u200F\u2028-\u202F\u2060\uFEFF,;:<>()\[\]\\"]/.test(email)) return null;
  const parts = email.split("@");
  if (parts.length !== 2 || !parts[0] || parts[0].length > 64) return null;
  const labels = parts[1].split(".");
  if (labels.length < 2 || labels.some((label) => !label || label.startsWith("-") || label.endsWith("-"))) return null;
  return email;
}

async function signUp(request, env) {
  const { body, response } = await readJSON(request, 1024);
  if (response) return response;
  const email = validEmail(body.email);
  if (!email) return json({ error: "that doesn't look like an email address" }, 400);
  if ((await countSignup(env)) > DAILY_LIMITS.signups) return json({ error: FULL }, 429);
  await supportersTable(env);
  // An address already on the list keeps its first date, and gets the same answer as a new one.
  await env.DB.prepare("INSERT INTO supporters (email, created) VALUES (?1, ?2) ON CONFLICT (email) DO NOTHING")
    .bind(email, new Date().toISOString()).run();
  return json({ ok: true }, 201);
}

async function listSupporters(env) {
  await supportersTable(env);
  const { results } = await env.DB.prepare("SELECT email, created FROM supporters ORDER BY created DESC, email").all();
  return json({ total: results.length, supporters: results });
}

async function exportSupporters(env) {
  await supportersTable(env);
  const { results } = await env.DB.prepare("SELECT email FROM supporters ORDER BY created DESC, email").all();
  return new Response(results.map((row) => row.email + "\n").join(""), {
    headers: { "Content-Type": "text/plain; charset=utf-8", "Cache-Control": "no-store", "X-Content-Type-Options": "nosniff",
               "X-Robots-Tag": "noindex, nofollow",
               "Content-Disposition": `attachment; filename="alloy-supporters-${new Date().toISOString().slice(0, 10)}.txt"` },
  });
}

async function removeSupporter(request, env) {
  const { body, response } = await readJSON(request, 1024);
  if (response) return response;
  const email = typeof body.email === "string" ? body.email.trim().toLowerCase() : "";
  if (!email) return json({ error: "email is required" }, 400);
  await supportersTable(env);
  const result = await env.DB.prepare("DELETE FROM supporters WHERE email = ?1").bind(email).run();
  return (result.meta && result.meta.changes) ? json({ ok: true }) : json({ error: "no such address" }, 404);
}

// MARK: Reading reports

async function authorized(request, env, then) {
  const expected = env.ADMIN_TOKEN || "";
  if (expected.length < MIN_TOKEN) return json({ error: `ADMIN_TOKEN is not set up (${MIN_TOKEN} characters or more)` }, 503);
  const given = suppliedToken(request.headers.get("Authorization") || "");
  if (!(await sameText(given, expected))) {
    return new Response("Sign in to see Alloy game reports.\n", {
      status: 401,
      headers: { "WWW-Authenticate": REALM, "Content-Type": "text/plain; charset=utf-8", "Cache-Control": "no-store",
                 "X-Robots-Tag": "noindex, nofollow" },
    });
  }
  return then();
}

/** The token from "Bearer <token>", or the password from "Basic base64(user:password)". */
export function suppliedToken(header) {
  if (header.startsWith("Bearer ")) return header.slice(7).trim();
  if (!header.startsWith("Basic ")) return "";
  try {
    const decoded = new TextDecoder().decode(Uint8Array.from(atob(header.slice(6).trim()), (c) => c.charCodeAt(0)));
    const colon = decoded.indexOf(":");
    return colon < 0 ? "" : decoded.slice(colon + 1);
  } catch {
    return "";
  }
}

/** Compares in constant time (by hashing both, so length doesn't leak either). */
async function sameText(a, b) {
  const encoder = new TextEncoder();
  const [x, y] = await Promise.all([a, b].map((s) => crypto.subtle.digest("SHA-256", encoder.encode(s))));
  const p = new Uint8Array(x), q = new Uint8Array(y);
  let difference = 0;
  for (let i = 0; i < p.length; i++) difference |= p[i] ^ q[i];
  return difference === 0;
}

/** The filters of the Game reports page, shared by the list and the by-game summary: game, answer, Alloy version,
 *  engine, a first day, and "with a review". `version=none` and `engine=none` mean answers that came without one
 *  (Alloy before 3.0.3). */
// Answers from before Alloy 3.0.3 don't say which Alloy sent them. flake (18 Dec): everything sent before
// 17 Dec 2026 8:25 PM IST (14:55 UTC) came from 3.0.1, everything after from 3.0.2. Worked out when read; the
// stored rows stay as they were.
const VERSION_3_0_2_FROM = "2026-12-17T14:55";
const REPORT_VERSION = `(CASE WHEN alloy_version <> '' THEN alloy_version WHEN created_at < '${VERSION_3_0_2_FROM}' ` +
  "THEN '3.0.1' ELSE '3.0.2' END)";

function reportFilters(url, sent = reportSent(false)) {
  const where = [], values = [];
  const add = (sql, value) => { values.push(value); where.push(sql.replace("?", "?" + values.length)); };
  const game = (url.searchParams.get("game") || "").trim();
  if (game) add("instr(lower(game), lower(?)) > 0", game);
  const worked = url.searchParams.get("worked");
  if (worked === "0" || worked === "1") add("worked = ?", Number(worked));
  for (const [name, column] of [["version", REPORT_VERSION], ["engine", "engine"]]) {
    const value = url.searchParams.get(name);
    if (value === "none") where.push(`${column} = ''`);
    else if (value && versionText(value)) add(`${column} = ?`, versionText(value));
  }
  const since = url.searchParams.get("since") || "";
  if (/^\d{4}-\d{2}-\d{2}$/.test(since)) add("created_at >= ?", since);
  if (url.searchParams.get("review") === "1") where.push("review IS NOT NULL AND review <> ''");
  // Who sent it: "automatic" (Alloy by itself) or "player" (Alloy 3.1 and later say; older rows are worked out).
  const by = sentByText(url.searchParams.get("sent"));
  if (by) add(`${sent} = ?`, by);
  return { where, values };
}

async function listReports(url, env) {
  const said = await ensureColumn(env, ...REPORT_SENT_COLUMN);
  const { where, values } = reportFilters(url, reportSent(said));
  const before = Number(url.searchParams.get("before"));
  if (Number.isInteger(before) && before > 0) { values.push(before); where.push(`id < ?${values.length}`); }
  const limit = Math.min(Math.max(Number(url.searchParams.get("limit")) || 200, 1), 1000);
  await chatTables(env);
  const fixed = (await ensureColumn(env, "reports", "fixed_at", "TEXT")) ? "fixed_at" : "NULL AS fixed_at";
  // chat: the conversation behind a "no" from Alloy 3.0.3 or later, so the admin page can answer it.
  const sql = `SELECT id, created_at, game, worked, review, ${REPORT_VERSION} AS alloy_version, engine, ${fixed}, `
    + `${reportSent(said)} AS sent_by, (${said ? "sent_by" : "NULL"} IS NULL) AS sent_by_inferred, `
    + "(SELECT c.id FROM chats c WHERE c.answer_id = reports.id LIMIT 1) AS chat, "
    + "(SELECT COUNT(*) FROM chat_messages m JOIN chats c ON c.id = m.chat_id WHERE c.answer_id = reports.id) AS message_count FROM reports"
    + (where.length ? " WHERE " + where.join(" AND ") : "") + ` ORDER BY id DESC LIMIT ${limit}`;
  const { results } = await env.DB.prepare(sql).bind(...values).all();
  const reports = results.map((r) => ({ ...r, worked: r.worked === 1, sent_by_inferred: Boolean(r.sent_by_inferred) }));
  return json({ reports, next: reports.length === limit ? reports[reports.length - 1].id : null });
}

async function summary(url, env) {
  await chatTables(env);
  const sent = reportSent(await ensureColumn(env, ...REPORT_SENT_COLUMN));
  const { where, values } = reportFilters(url, sent);
  const { results } = await env.DB.prepare(
    `SELECT game, SUM(worked) AS yes, COUNT(*) - SUM(worked) AS no, MAX(created_at) AS latest
       FROM reports${where.length ? " WHERE " + where.join(" AND ") : ""}
       GROUP BY game COLLATE NOCASE ORDER BY no DESC, latest DESC LIMIT 2000`).bind(...values).all();
  // Every version and engine there is an answer for, whatever is filtered, for the page's two menus.
  const list = async (column) => (await env.DB.prepare(
    `SELECT ${column} AS value, COUNT(*) AS count FROM reports GROUP BY value ORDER BY count DESC LIMIT 100`).all()).results;
  return json({ games: results, versions: await list(REPORT_VERSION), engines: await list("engine"), sent: await list(sent) });
}

/** flake marks a "didn't work" answer as working once the player says an update fixed it ({worked: true}), or puts it
 *  back ({worked: false}). The player's own answer is kept: `fixed_at` says when it was changed, so the page can show
 *  "Worked after an update" and the numbers count it as working. Only answers that came in as "didn't work" change. */
async function changeReport(id, request, env) {
  let body;
  try { body = await request.json(); } catch { return json({ error: "send JSON" }, 400); }
  if (!body || typeof body.worked !== "boolean") return json({ error: "worked must be true or false" }, 400);
  if (!(await ensureColumn(env, "reports", "fixed_at", "TEXT"))) return json({ error: "could not change reports" }, 500);
  const { results: [row] } = await env.DB.prepare("SELECT worked, fixed_at FROM reports WHERE id = ?1").bind(id).all();
  if (!row) return json({ error: "no such report" }, 404);
  if (row.worked === 1 && !row.fixed_at) return json({ error: "this answer already said it worked" }, 409);
  const fixedAt = body.worked ? new Date().toISOString() : null;
  await env.DB.prepare("UPDATE reports SET worked = ?1, fixed_at = ?2 WHERE id = ?3").bind(body.worked ? 1 : 0, fixedAt, id).run();
  return json({ ok: true, worked: body.worked, fixed_at: fixedAt });
}

async function removeReport(id, env) {
  const result = await env.DB.prepare("DELETE FROM reports WHERE id = ?1").bind(id).run();
  if (!(result.meta && result.meta.changes)) return json({ error: "no such report" }, 404);
  await chatTables(env);
  await env.DB.prepare("DELETE FROM chat_messages WHERE chat_id IN (SELECT id FROM chats WHERE answer_id = ?1)").bind(id).run();
  await env.DB.prepare("DELETE FROM chats WHERE answer_id = ?1").bind(id).run();
  return json({ ok: true });
}

// MARK: Responses

function json(value, status = 200, headers = {}) {
  return new Response(JSON.stringify(value), {
    status,
    headers: { "Content-Type": "application/json; charset=utf-8", "Cache-Control": "no-store",
               "X-Content-Type-Options": "nosniff", ...headers },
  });
}

function adminPage() {
  return new Response(ADMIN_HTML, {
    headers: {
      "Content-Type": "text/html; charset=utf-8",
      "Cache-Control": "no-store",
      "X-Robots-Tag": "noindex, nofollow",
      "X-Frame-Options": "DENY",
      "Referrer-Policy": "no-referrer",
      "Content-Security-Policy":
        "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; connect-src 'self'; font-src 'self'; img-src data:; " +
        "base-uri 'none'; form-action 'none'; frame-ancestors 'none'",
    },
  });
}

// ADMIN_HTML:begin (made from admin.html by embed-admin.mjs; edit that file, not this block)
const ADMIN_HTML = `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="robots" content="noindex">
<title>Alloy admin</title>
<style>
  /* flake.co.in's look: black and near-white, one cool blue accent, Geist type, white pills, small mono tags and
     the site's film grain. A light scheme for daytime, as on the site. No animations. */
  @font-face { font-family: "Geist"; src: url("/assets/fonts/geist.woff2") format("woff2"); font-weight: 100 900; font-display: swap; }
  @font-face { font-family: "Geist Mono"; src: url("/assets/fonts/geist-mono.woff2") format("woff2"); font-weight: 100 900; font-display: swap; }
  :root { --bg: #000; --fg: #fff; --accent: #2997ff; --eyebrow: #7ab8ff; --yes: #30d158; --no: #ff6961; --wait: #ffb340;
          --sans: "Geist", ui-sans-serif, system-ui, -apple-system, "Segoe UI", Roboto, sans-serif;
          --mono: "Geist Mono", ui-monospace, SFMono-Regular, Menlo, monospace; color-scheme: dark; }
  @media (prefers-color-scheme: light) {
    :root { --bg: #f5f5f7; --fg: #1d1d1f; --accent: #0066cc; --eyebrow: #0066cc; --yes: #1a7f37; --no: #c9372c; --wait: #a15c00; color-scheme: light; }
  }
  :root { --text: var(--fg); --muted: color-mix(in srgb, var(--fg) 64%, var(--bg)); --line: color-mix(in srgb, var(--fg) 13%, var(--bg));
          --line-2: color-mix(in srgb, var(--fg) 24%, var(--bg)); --card: color-mix(in srgb, var(--fg) 3.5%, var(--bg));
          --solid: color-mix(in srgb, var(--fg) 6%, var(--bg)); --chip: color-mix(in srgb, var(--fg) 8%, var(--bg));
          --pick: color-mix(in srgb, var(--accent) 16%, var(--bg)); --btn: var(--fg); --btn-text: var(--bg); --shadow: none; }
  * { box-sizing: border-box; }
  html { background: var(--bg); }
  body { margin: 0; min-height: 100vh; color: var(--text); background: var(--bg); font: 15px/1.5 var(--sans); letter-spacing: -.005em;
         -webkit-font-smoothing: antialiased; -moz-osx-font-smoothing: grayscale; }
  body::after { content: ""; position: fixed; inset: 0; z-index: 90; pointer-events: none; opacity: .045;
                background-image: url("data:image/svg+xml,%3Csvg xmlns='http://www.w3.org/2000/svg' width='180' height='180'%3E%3Cfilter id='n'%3E%3CfeTurbulence type='fractalNoise' baseFrequency='.8' numOctaves='3' stitchTiles='stitch'/%3E%3C/filter%3E%3Crect width='100%25' height='100%25' filter='url(%23n)'/%3E%3C/svg%3E"); }
  ::selection { background: var(--fg); color: var(--bg); }
  .top { position: sticky; top: 0; z-index: 5; background: color-mix(in srgb, var(--bg) 72%, transparent); border-bottom: 1px solid var(--line);
         -webkit-backdrop-filter: saturate(1.5) blur(22px); backdrop-filter: saturate(1.5) blur(22px); }
  .top .bar, main { max-width: 1320px; margin: 0 auto; padding: 0 20px; }
  .top .bar { display: flex; align-items: center; gap: 16px; flex-wrap: wrap; padding-top: 12px; padding-bottom: 12px; }
  main { padding-top: 22px; padding-bottom: 72px; }
  h1 { margin: 0; display: flex; align-items: center; gap: 12px; font-weight: 600; font-size: 14px; letter-spacing: .34em; text-transform: uppercase; }
  h1 .mark { width: auto; height: 26px; fill: currentColor; }
  h1 small { color: var(--muted); font: 500 11px/1 var(--mono); letter-spacing: .14em; padding: 5px 9px; border: 1px solid var(--line-2); border-radius: 99px; }
  h2 { font-size: 26px; font-weight: 600; margin: 40px 0 14px; letter-spacing: -.035em; line-height: 1.05; }
  p.lead { color: var(--muted); margin: 0 0 16px; max-width: 78ch; }
  .tabs { display: flex; gap: 2px; flex-wrap: wrap; }
  .tabs button { background: none; color: var(--muted); padding: 0 14px; height: 36px; border-radius: 99px; font-weight: 500; box-shadow: none; font-size: 14.5px; white-space: nowrap; }
  .tabs button:hover { color: var(--text); background: var(--chip); filter: none; }
  .tabs button[aria-selected=true] { background: var(--btn); color: var(--btn-text); }
  .count { display: inline-block; min-width: 18px; margin-left: 6px; padding: 0 5px; border-radius: 99px; background: var(--no); color: #fff; font-size: 11px; font-weight: 700; line-height: 18px; text-align: center; vertical-align: 1px; }
  .grow { flex: 1 1 0; }
  .card { background: var(--card); border: 1px solid var(--line); border-radius: 22px; padding: 20px; }
  .row { display: flex; gap: 10px; flex-wrap: wrap; align-items: center; }
  input, select, button, textarea { font: inherit; color: inherit; }
  input, select, textarea { background: var(--card); border: 1px solid var(--line-2); border-radius: 12px; padding: 9px 13px; min-width: 0; }
  input:focus, select:focus, textarea:focus { outline: none; border-color: var(--fg); }
  input::placeholder, textarea::placeholder { color: var(--muted); opacity: .8; }
  select { padding-right: 28px; }
  input[type=search] { flex: 1 1 240px; border-radius: 99px; padding-left: 16px; }
  input[type=checkbox] { width: 16px; height: 16px; padding: 0; accent-color: var(--accent); vertical-align: -2px; }
  button { background: var(--btn); color: var(--btn-text); border: 0; border-radius: 99px; padding: 9px 18px; cursor: pointer; font-weight: 500; letter-spacing: -.01em; }
  button:hover:not(:disabled) { filter: brightness(.9); }
  button:disabled { opacity: .4; cursor: default; }
  button.plain { background: transparent; color: var(--text); box-shadow: inset 0 0 0 1px var(--line-2); font-weight: 500; }
  button.plain:hover:not(:disabled) { filter: none; box-shadow: inset 0 0 0 1px var(--fg); }
  button.link { background: none; color: var(--muted); padding: 2px 6px; font-weight: 500; }
  button.link:hover, button.danger { color: var(--no); }
  button.sure { background: var(--no); color: #fff; }
  :focus-visible { outline: 2px solid var(--fg); outline-offset: 3px; }
  .stats { display: grid; grid-template-columns: repeat(auto-fit, minmax(160px, 1fr)); gap: 12px; margin: 4px 0 16px; }
  .stat { text-align: left; color: var(--text); padding: 18px 20px; border-radius: 22px; font-weight: 400; }
  .stat b { display: block; font-size: 40px; font-weight: 600; letter-spacing: -.05em; font-variant-numeric: tabular-nums; line-height: 1.1; }
  .stat span { color: var(--muted); font-size: 13px; }
  .stat span[data-why]:not([data-why=""])::after { content: attr(data-why); display: block; margin-top: 4px; font-size: 12px; opacity: .8; }
  button.stat { cursor: pointer; background: var(--card); box-shadow: var(--shadow); }
  button.stat:hover:not(:disabled) { filter: none; border-color: color-mix(in srgb, var(--text) 30%, transparent); }
  button.stat.on { border-color: var(--accent); box-shadow: 0 0 0 1px var(--accent), var(--shadow); }
  .actions { position: sticky; top: var(--top, 56px); z-index: 4; display: flex; gap: 10px; flex-wrap: wrap; align-items: center; margin: 14px 0 12px; padding: 10px 16px;
             background: color-mix(in srgb, var(--solid) 82%, transparent); -webkit-backdrop-filter: blur(18px); backdrop-filter: blur(18px); }
  @media (max-width: 700px) { .top { position: static; } .actions { top: 0; } }
  .check { display: inline-flex; gap: 8px; align-items: center; cursor: pointer; }
  table { width: 100%; border-collapse: collapse; }
  th, td { text-align: left; padding: 11px 10px; border-bottom: 1px solid var(--line); vertical-align: top; }
  tbody tr:last-child td { border-bottom: 0; }
  tbody tr:hover td { background: color-mix(in srgb, var(--text) 3.5%, transparent); }
  th { color: var(--muted); font: 500 10.5px/1.4 var(--mono); text-transform: uppercase; letter-spacing: .12em; }
  tr.on td, tbody tr.on:hover td { background: var(--pick); }
  td.pick, th.pick { width: 30px; padding-right: 0; }
  td.num { font-variant-numeric: tabular-nums; white-space: nowrap; }
  td.when { color: var(--muted); white-space: nowrap; font: 12.5px/1.6 var(--mono); }
  td.review { white-space: pre-wrap; overflow-wrap: anywhere; min-width: 200px; }
  td.clamp > div { display: -webkit-box; -webkit-line-clamp: 3; -webkit-box-orient: vertical; overflow: hidden; }
  .tag { display: inline-flex; align-items: center; height: 22px; border-radius: 99px; padding: 0 9px; font: 500 10.5px/1 var(--mono); letter-spacing: .1em; text-transform: uppercase; white-space: nowrap; }
  .tag.yes, .tag.answered { color: var(--yes); background: color-mix(in srgb, var(--yes) 15%, transparent); }
  .tag.no { color: var(--no); background: color-mix(in srgb, var(--no) 15%, transparent); }
  .tag.waiting { color: var(--wait); background: color-mix(in srgb, var(--wait) 17%, transparent); }
  .tag.new, .tag.adv { color: var(--accent); background: color-mix(in srgb, var(--accent) 15%, transparent); }
  .gamebtn + .tag { margin-left: 8px; }
  .tag.noreply, .tag.player { color: var(--muted); background: var(--chip); }
  .tag.auto { color: var(--text); background: none; box-shadow: inset 0 0 0 1px var(--line-2); }
  .gamebtn { background: none; color: var(--accent); padding: 0; text-align: left; border-radius: 4px; font-weight: 600; }
  .scroll { overflow-x: auto; padding: 4px 10px; }
  .muted { color: var(--muted); }
  .small { font-size: 13px; }
  .error { color: var(--no); margin: 0 0 12px; }
  .error:empty { display: none; }
  [hidden] { display: none !important; }
  .bars { display: flex; align-items: flex-end; gap: 3px; height: 110px; margin-top: 12px; }
  .bars div { flex: 1; background: linear-gradient(var(--accent), color-mix(in srgb, var(--accent) 45%, transparent)); border-radius: 4px 4px 0 0; min-height: 2px; }
  .axis { display: flex; justify-content: space-between; color: var(--muted); font-size: 12px; margin-top: 6px; }
  dialog { max-width: min(980px, 94vw); width: 100%; border: 1px solid var(--line); border-radius: 22px; background: color-mix(in srgb, var(--bg) 94%, var(--fg)); color: var(--text); padding: 0; box-shadow: 0 30px 80px -24px rgba(0, 0, 0, .55); }
  dialog::backdrop { background: rgba(0, 0, 0, .55); -webkit-backdrop-filter: blur(6px); backdrop-filter: blur(6px); }
  dialog header { display: flex; justify-content: space-between; align-items: center; padding: 14px 18px; border-bottom: 1px solid var(--line); gap: 12px; }
  dialog .body { padding: 16px 18px; display: grid; gap: 12px; }
  .thread { padding: 14px 18px; border-top: 1px solid var(--line); display: grid; gap: 8px; }
  .msg { padding: 9px 13px; border-radius: 18px; max-width: 78%; white-space: pre-wrap; overflow-wrap: anywhere; }
  .msg small { display: block; color: var(--muted); font-size: 11px; margin-bottom: 2px; }
  .msg.flake { justify-self: end; background: var(--accent); color: #fff; border-bottom-right-radius: 6px; }
  .msg.flake small { color: rgba(255, 255, 255, .75); }
  .msg.player { justify-self: start; background: var(--chip); border-bottom-left-radius: 6px; }
  .msg.auto { outline: 1px dashed color-mix(in srgb, var(--accent) 50%, transparent); }
  .event { justify-self: center; color: var(--muted); font-size: 12px; background: var(--chip); border-radius: 99px; padding: 3px 12px; }
  .box { justify-self: end; max-width: 78%; width: 340px; border: 1px solid var(--line); border-radius: 16px; padding: 12px 14px; background: var(--card); display: grid; gap: 4px; }
  .box b { font-size: 14px; }
  .box span { color: var(--muted); font-size: 13px; white-space: pre-wrap; overflow-wrap: anywhere; }
  .box em { justify-self: start; font-style: normal; font-size: 11px; font-weight: 650; color: var(--accent); background: color-mix(in srgb, var(--accent) 15%, transparent); border-radius: 99px; padding: 2px 9px; margin-top: 2px; }
  textarea { width: 100%; min-height: 90px; resize: vertical; border-radius: 14px; }
  #mText { min-height: 170px; }
  .preview { background: var(--chip); border: 1px solid var(--line); border-radius: 12px; padding: 10px 12px; white-space: pre-wrap; overflow-wrap: anywhere; max-height: 180px; overflow: auto; }
  .nb { display: grid; grid-template-columns: minmax(0, 1fr) minmax(0, 1fr); gap: 14px; align-items: start; }
  @media (max-width: 860px) { .nb { grid-template-columns: 1fr; } }
  .nb .card { display: grid; gap: 12px; }
  label.field { display: grid; gap: 4px; font-size: 13px; color: var(--muted); }
  label.field input, label.field textarea, label.field select { font-size: 15px; color: var(--text); width: 100%; }
  #nText { min-height: 220px; }
  .nb .error { margin: 0; }
  .nprev { background: #000; color: #f5f5f7; border-radius: 16px; padding: 22px; display: grid; gap: 12px; justify-items: start; overflow-wrap: anywhere; }
  .nprev .ntop { display: flex; flex-wrap: wrap; gap: 8px 10px; align-items: center; width: 100%; font: 500 11px/1 ui-monospace, Menlo, monospace; letter-spacing: .08em; text-transform: uppercase; color: #a1a1a6; }
  .nprev .ntop .chip { border: 1px solid #424245; border-radius: 99px; padding: 5px 9px; }
  .nprev .ntop .pin { color: #6cb6ff; }
  .nprev .ntop time { margin-left: auto; }
  .nprev h3 { margin: 0; font-size: 24px; line-height: 1.1; letter-spacing: -.03em; }
  .nprev .nbody { display: grid; gap: .8em; color: #a1a1a6; }
  .nprev .nbody p, .nprev .nbody ul { margin: 0; }
  .nprev .nbody ul { padding-left: 1.15em; display: grid; gap: .35em; }
  .nprev .nbody strong { color: #f5f5f7; }
  .nprev .nbody a { color: #2997ff; }
  td.nact { white-space: nowrap; text-align: right; }
  dialog pre { margin: 0; padding: 16px 18px; max-height: 40vh; overflow: auto; white-space: pre-wrap; overflow-wrap: anywhere; font: 12px/1.5 ui-monospace, Menlo, monospace; }
  /* Messages: conversations on the left, the open one on the right. */
  .inbox { display: grid; grid-template-columns: 350px minmax(0, 1fr); gap: 14px; height: calc(100vh - var(--top, 56px) - 96px); min-height: 480px; }
  @media (max-width: 860px) { .inbox { grid-template-columns: 1fr; height: auto; } .inbox .pane { max-height: 70vh; } }
  .inbox .pane { padding: 0; display: flex; flex-direction: column; overflow: hidden; }
  .inbox .head { padding: 12px 14px; border-bottom: 1px solid var(--line); display: grid; gap: 10px; }
  .seg { display: flex; gap: 2px; background: var(--chip); border-radius: 99px; padding: 3px; }
  .seg button { flex: 1; background: none; color: var(--muted); padding: 4px 10px; font-size: 13px; font-weight: 500; white-space: nowrap; }
  .seg button[aria-pressed=true] { background: var(--btn); color: var(--btn-text); }
  .convs { overflow-y: auto; flex: 1; padding: 6px; display: grid; gap: 2px; align-content: start; }
  .conv { display: grid; grid-template-columns: 10px minmax(0, 1fr) auto; gap: 2px 8px; align-items: baseline; text-align: left; background: none; color: var(--text); border-radius: 14px; padding: 10px 12px; font-weight: 400; width: 100%; }
  .conv:hover:not(:disabled) { filter: none; background: var(--chip); }
  .conv.on { background: var(--pick); }
  .conv i { width: 8px; height: 8px; border-radius: 50%; align-self: center; }
  .conv.waiting i { background: var(--wait); }
  .conv b { overflow: hidden; text-overflow: ellipsis; white-space: nowrap; font-weight: 600; }
  .conv time { color: var(--muted); font-size: 12px; white-space: nowrap; }
  .conv span { grid-column: 2 / 4; color: var(--muted); font-size: 13px; overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
  .conv u { grid-column: 2 / 4; text-decoration: none; font-size: 11px; font-weight: 650; color: var(--muted); letter-spacing: .04em; text-transform: uppercase; }
  .talk { flex: 1; overflow-y: auto; padding: 16px; display: grid; gap: 8px; align-content: start; }
  .talkhead { padding: 12px 16px; border-bottom: 1px solid var(--line); display: flex; gap: 10px; align-items: center; flex-wrap: wrap; }
  .talkhead b { font-size: 16px; }
  .write { border-top: 1px solid var(--line); padding: 12px 14px; display: grid; gap: 8px; }
  .write textarea { min-height: 64px; }
  .blank { margin: auto; text-align: center; color: var(--muted); padding: 40px 20px; }
  /* The box added to a message: what the person will see, with its choices. */
  .boxpick { display: grid; gap: 8px; }
  .boxopts { display: grid; gap: 8px; background: var(--chip); border: 1px solid var(--line); border-radius: 14px; padding: 12px; max-height: 230px; overflow-y: auto; }
  dialog .boxopts { max-height: none; }
  .boxopts:empty { display: none; }
  .boxopts .grid { display: grid; grid-template-columns: repeat(auto-fill, minmax(230px, 1fr)); gap: 8px 12px; }
  .boxopts label.field select, .boxopts label.field input { font-size: 14px; padding: 6px 10px; }
  .setgrid { display: grid; grid-template-columns: minmax(0, 1fr) minmax(0, 1fr); gap: 14px; align-items: start; }
  @media (max-width: 860px) { .setgrid { grid-template-columns: 1fr; } }
  .setgrid .card { display: grid; gap: 12px; }
  .switch { display: flex; gap: 10px; align-items: center; cursor: pointer; }
</style>
</head>
<body>
<header class="top">
  <div class="bar">
    <h1><svg class="mark" viewBox="0 0 222.26 304.39" fill="currentColor" aria-hidden="true" focusable="false"><path d="M46.1,237.9C53.2,236.7 57.7,234.3 62.6,229.4C65.7,226.3 67.4,223.9 69.2,220.1C72.2,214.0 72.8,209.2 72.0,200.4C71.8,198.3 71.5,195.8 71.3,195.0C71.0,194.2 70.9,193.3 70.9,192.9C70.9,192.1 69.5,186.6 68.3,183.0C67.3,179.6 65.4,173.9 64.7,172.3C64.4,171.3 64.0,170.1 63.8,169.5C63.7,169.0 63.5,168.4 63.4,168.3C63.3,168.1 63.1,167.6 62.9,167.1C62.8,166.7 62.4,165.5 62.0,164.6C61.7,163.7 61.1,162.1 60.7,161.2C60.4,160.3 60.0,159.2 59.9,158.7C59.7,158.3 59.4,157.6 59.2,157.2C59.0,156.8 58.9,156.3 58.9,156.1C58.9,155.9 58.6,155.3 58.4,154.8C58.1,154.2 57.9,153.6 57.9,153.4C57.9,153.2 57.6,152.6 57.4,152.0C57.1,151.5 56.9,150.8 56.9,150.6C56.9,150.4 56.6,149.8 56.4,149.3C56.1,148.7 55.9,148.1 55.9,147.9C55.9,147.7 55.7,147.2 55.5,146.8C55.3,146.4 55.0,145.6 54.9,145.2C54.6,143.9 53.7,141.4 53.4,140.8C53.2,140.6 53.0,140.0 52.9,139.5C52.8,138.9 52.3,137.4 51.8,136.0C50.2,131.3 48.7,126.4 47.4,122.0C47.1,121.0 46.7,119.5 46.4,118.5C46.1,117.6 45.9,116.7 45.9,116.5C45.9,116.4 45.7,115.5 45.4,114.6C44.5,111.7 44.1,110.0 43.7,108.6C43.1,106.0 42.7,104.3 42.3,102.8C41.9,101.3 41.5,99.5 40.4,94.8C39.5,90.8 39.3,90.2 39.0,88.4C38.8,87.4 38.6,86.3 38.5,86.1C38.3,85.8 38.0,83.9 37.1,79.4C37.0,78.6 36.6,76.7 36.4,75.0C36.1,73.4 35.6,70.9 35.4,69.5C35.1,68.0 34.9,66.5 34.9,66.0C34.9,65.4 34.7,64.2 34.5,63.1C34.3,62.0 34.1,60.2 34.0,59.1C33.9,58.0 33.7,55.8 33.5,54.4C33.3,52.9 33.0,48.8 32.9,45.3C32.6,36.7 32.2,32.3 31.9,31.7C31.7,31.4 31.4,31.0 31.1,30.9C30.1,30.4 29.1,31.5 27.4,35.1C25.5,38.9 25.1,39.8 24.4,41.6C24.1,42.4 23.6,43.5 23.3,44.0C23.1,44.6 22.9,45.2 22.9,45.3C22.9,45.4 22.7,45.8 22.5,46.2C22.2,47.0 22.0,47.4 21.0,50.1C20.8,50.8 20.4,51.6 20.2,52.1C20.0,52.5 19.9,53.0 19.9,53.2C19.9,53.4 19.6,54.0 19.4,54.5C19.1,55.1 18.9,55.7 18.9,55.9C18.9,56.2 18.7,56.9 18.4,57.4C18.1,58.0 17.5,60.0 16.9,61.9C16.3,63.7 15.6,65.8 15.4,66.5C15.1,67.2 14.8,68.2 14.7,68.8C14.5,69.3 14.2,70.6 13.9,71.5C13.0,74.4 11.7,79.3 10.9,82.6C10.6,83.7 10.3,85.0 10.1,85.6C10.0,86.3 9.6,87.8 9.3,89.1C9.1,90.4 8.6,92.4 8.3,93.5C8.1,94.6 7.9,95.8 7.9,96.0C7.9,96.3 7.7,97.2 7.5,98.0C7.2,99.2 7.0,100.2 6.1,105.6C6.0,106.5 5.6,108.5 5.4,110.0C5.1,111.5 4.9,113.0 4.9,113.4C4.9,113.7 4.7,115.5 4.4,117.3C3.7,121.8 3.0,129.2 2.4,136.8C2.1,141.8 2.0,146.6 2.0,158.4C2.0,174.4 2.2,179.8 3.4,189.5C4.4,197.8 4.9,201.3 6.1,206.1C6.3,206.8 6.6,207.9 6.7,208.6C7.1,210.2 8.0,212.9 8.5,214.1C8.7,214.5 8.9,215.0 8.9,215.1C8.9,215.3 9.0,215.7 9.2,216.1C9.4,216.5 9.9,217.5 10.4,218.4C13.2,224.4 17.5,229.4 22.6,232.7C26.9,235.5 30.0,236.8 35.0,237.8C38.9,238.5 42.3,238.6 46.1,237.9Z"/><path d="M115.5,195.4C118.2,195.2 119.2,195.0 122.6,193.8C128.2,192.0 133.3,187.5 137.2,181.1C137.6,180.4 138.6,178.0 139.3,176.1C141.7,169.7 142.5,161.2 142.3,147.8C142.1,138.3 141.7,129.7 141.4,126.8C141.2,125.5 141.0,123.0 140.9,121.1C140.6,116.8 140.0,110.7 139.5,107.4C139.3,105.9 139.0,103.9 138.9,102.8C138.8,101.7 138.5,99.6 138.3,98.3C137.8,95.4 137.0,90.5 136.6,88.3C136.5,87.4 136.2,85.7 136.0,84.4C135.8,83.2 135.4,81.5 135.2,80.7C135.0,79.9 134.9,78.9 134.9,78.5C134.9,78.1 134.6,76.9 134.4,75.9C134.1,74.9 133.9,73.8 133.9,73.6C133.9,73.3 133.6,72.0 133.4,70.8C133.1,69.5 132.6,67.4 132.3,66.1C131.7,63.1 131.0,60.0 130.4,57.6C130.1,56.6 129.8,55.2 129.6,54.5C128.7,50.6 128.7,50.3 127.6,46.8C127.5,46.2 127.1,45.0 126.9,44.0C126.1,41.2 124.6,36.0 122.0,27.6C121.3,25.5 119.8,21.0 119.4,19.9C118.8,18.5 118.4,17.3 118.0,15.9C117.8,15.3 117.5,14.5 117.4,14.3C117.2,14.0 117.0,13.3 116.8,12.8C116.6,12.2 116.2,11.1 115.9,10.4C115.6,9.6 115.2,8.6 115.0,8.1C114.2,6.1 113.0,3.8 112.3,3.1C111.2,2.0 110.1,2.1 109.1,3.5C108.6,4.0 107.9,5.2 107.5,6.1C107.1,7.0 106.6,8.2 106.3,8.8C106.1,9.4 105.9,9.9 105.9,10.0C105.9,10.1 105.7,10.7 105.4,11.2C105.2,11.8 104.8,12.7 104.6,13.1C104.5,13.6 104.0,14.7 103.7,15.6C103.4,16.5 103.0,17.6 102.9,18.0C102.8,18.4 102.5,19.2 102.3,19.6C101.8,20.8 101.4,22.0 101.0,23.4C100.8,24.0 100.5,25.1 100.2,25.8C100.0,26.5 99.6,27.6 99.4,28.3C98.6,30.5 97.4,34.7 95.4,41.6C95.1,42.5 94.7,44.1 94.4,45.0C94.1,46.0 93.9,47.0 93.9,47.2C93.9,47.4 93.7,48.2 93.4,49.1C93.1,50.0 92.8,51.3 92.6,52.0C91.7,55.8 91.3,57.4 91.1,58.5C90.9,59.2 90.6,60.5 90.4,61.4C90.1,62.3 89.8,63.7 89.6,64.5C89.5,65.3 89.1,67.0 88.8,68.3C88.4,70.3 87.9,72.8 87.1,76.9C87.0,77.6 86.6,79.2 86.4,80.4C86.1,81.6 85.9,82.9 85.9,83.2C85.9,83.5 85.7,84.9 85.4,86.4C85.1,87.8 84.7,90.4 84.4,92.1C84.1,93.9 83.7,96.6 83.4,98.3C83.1,99.9 82.9,101.6 82.9,102.0C82.9,102.4 82.7,104.2 82.4,105.9C81.8,109.9 81.1,115.6 80.9,119.8C80.7,121.6 80.5,124.5 80.3,126.3C79.6,132.2 79.2,153.5 79.6,160.8C79.9,165.6 80.6,170.6 81.4,173.0C81.7,173.9 81.9,174.7 81.9,174.9C81.9,175.0 82.0,175.5 82.2,176.0C82.4,176.4 82.9,177.5 83.3,178.4C83.7,179.3 84.2,180.3 84.4,180.6C84.7,180.9 84.9,181.3 84.9,181.4C84.9,182.0 87.7,185.5 89.7,187.5C94.4,191.9 101.4,194.9 108.2,195.4C111.7,195.7 112.6,195.7 115.5,195.4Z"/><path d="M186.1,237.7C187.8,237.4 189.9,236.9 190.7,236.6C192.2,236.1 196.3,234.2 197.4,233.4C200.2,231.6 201.3,230.7 203.8,228.3C206.1,225.9 207.0,224.8 209.4,221.1C209.7,220.6 211.4,217.1 212.3,215.3C212.9,213.8 214.0,210.5 214.7,208.0C214.8,207.5 215.1,206.5 215.3,205.8C215.6,204.7 216.0,202.6 216.6,199.3C216.8,198.4 217.1,196.5 217.4,195.0C217.7,193.5 217.9,191.7 217.9,191.1C217.9,190.4 218.1,188.3 218.4,186.3C218.6,184.4 218.9,181.0 219.0,178.8C219.1,176.6 219.3,172.9 219.5,170.6C220.3,162.1 219.6,139.3 218.4,129.4C218.1,127.3 217.9,125.0 217.9,124.4C217.9,123.8 217.6,121.9 217.4,120.3C217.1,118.6 216.9,116.9 216.9,116.4C216.9,115.9 216.7,114.3 216.4,112.9C216.1,111.4 215.8,109.5 215.7,108.5C215.2,105.3 214.8,103.3 214.4,101.0C213.6,97.0 213.4,96.0 213.1,94.5C212.7,92.5 211.6,87.6 210.1,81.6C208.5,75.2 207.6,72.2 205.0,63.6C204.3,61.3 202.6,56.5 202.2,55.7C202.0,55.3 201.9,54.8 201.9,54.7C201.9,54.5 201.7,53.8 201.4,53.2C201.2,52.5 200.7,51.3 200.4,50.5C200.1,49.7 199.6,48.5 199.4,47.9C199.1,47.3 198.7,46.2 198.4,45.5C195.6,38.5 192.9,32.9 191.9,32.0C190.9,31.2 190.5,31.2 189.9,32.1C189.6,32.7 189.5,33.6 189.3,39.1C189.1,49.0 188.7,53.0 187.5,61.3C187.3,62.6 187.0,64.7 186.9,65.8C186.7,66.9 186.5,68.1 186.4,68.5C186.3,68.9 186.0,70.1 185.9,71.2C185.8,72.2 185.5,73.7 185.3,74.5C185.0,75.3 184.9,76.2 184.9,76.5C184.9,77.0 184.3,79.8 182.4,88.0C182.1,89.1 181.7,91.1 181.4,92.4C180.7,95.4 180.0,98.4 179.6,99.9C179.5,100.5 179.1,101.9 178.9,103.0C178.6,104.0 178.1,105.8 177.9,107.0C177.6,108.1 177.2,109.6 177.0,110.4C176.8,111.1 176.5,112.3 176.3,113.0C176.1,113.6 175.9,114.4 175.9,114.6C175.9,114.8 175.7,115.8 175.4,116.7C175.1,117.6 174.6,119.2 174.4,120.2C173.0,125.2 171.0,131.7 170.4,133.5C170.1,134.2 169.6,135.8 169.2,137.1C168.3,140.0 168.0,140.8 167.4,142.5C167.1,143.2 166.9,144.0 166.8,144.3C166.7,144.5 166.4,145.6 166.0,146.5C165.6,147.5 165.1,148.9 164.9,149.6C164.1,151.9 163.6,153.2 163.4,153.8C163.2,154.2 162.8,155.3 162.0,157.5C161.8,158.1 161.3,159.3 161.0,160.3C160.6,161.2 160.2,162.5 160.0,163.0C159.8,163.6 159.4,164.4 159.2,164.8C159.0,165.2 158.9,165.7 158.9,165.9C158.9,166.1 158.7,166.6 158.5,167.0C158.3,167.4 158.0,168.1 157.9,168.6C157.8,169.1 157.4,170.3 157.0,171.3C156.6,172.2 156.0,174.1 155.6,175.4C155.2,176.7 154.6,178.3 154.4,179.0C153.5,181.4 151.8,187.6 151.1,191.0C151.0,191.7 150.7,193.0 150.5,194.0C149.9,196.6 149.4,200.7 149.2,204.3C149.0,209.8 150.1,215.9 152.2,219.8C152.3,220.0 152.7,220.7 152.9,221.1C154.6,224.2 156.9,227.3 160.0,230.2C163.9,234.0 168.5,236.5 173.8,237.6C174.7,237.8 175.9,238.0 176.4,238.1C178.4,238.6 182.9,238.4 186.1,237.7Z"/><path d="M122.0,291.7C127.9,285.9 138.4,275.5 145.3,268.6C154.8,259.2 157.9,256.1 157.9,255.6C157.9,255.2 152.3,249.5 134.7,231.8C114.3,211.5 111.4,208.6 110.8,208.6C110.1,208.6 108.8,209.8 100.2,218.6C68.5,250.6 63.9,255.3 63.9,256.0C63.9,256.5 66.9,259.6 78.4,271.0C86.4,279.0 96.8,289.3 101.5,293.9C108.4,300.8 110.1,302.4 110.6,302.4C111.2,302.4 113.3,300.4 122.0,291.7Z"/></svg>Flake <small>Alloy admin</small></h1>
    <nav class="tabs" role="tablist" aria-label="Sections">
      <button type="button" role="tab" data-tab="inbox" aria-selected="true">Messages<span class="count" id="inboxCount" hidden></span></button>
      <button type="button" role="tab" data-tab="diag" aria-selected="false">Diagnostics</button>
      <button type="button" role="tab" data-tab="games" aria-selected="false">Game reports</button>
      <button type="button" role="tab" data-tab="usage" aria-selected="false">People using Alloy</button>
      <button type="button" role="tab" data-tab="notices" aria-selected="false">Notice board</button>
      <button type="button" role="tab" data-tab="supporters" aria-selected="false">Supporters</button>
      <button type="button" role="tab" data-tab="settings" aria-selected="false">Settings</button>
    </nav>
    <span class="grow"></span>
    <span id="busy" class="muted small" role="status"></span>
    <button class="plain" id="refresh" type="button">Refresh</button>
  </div>
</header>
<main>
  <p id="error" class="error" role="alert"></p>

  <section id="tab-inbox">
    <div class="inbox">
      <div class="card pane">
        <div class="head">
          <div class="seg" role="group" aria-label="Which conversations">
            <button type="button" data-show="waiting" aria-pressed="true">Waiting</button>
            <button type="button" data-show="all" aria-pressed="false">All</button>
            <button type="button" data-show="direct" aria-pressed="false">Direct</button>
          </div>
          <input id="iq" type="search" placeholder="Search game or message" aria-label="Search game or message">
        </div>
        <div class="convs" id="convs"></div>
      </div>
      <div class="card pane" id="talkPane">
        <div class="blank" id="talkBlank">Pick a conversation.<br><span class="small">New messages show here by themselves, about once a minute.</span></div>
        <div class="talkhead" id="talkHead" hidden>
          <b id="talkTitle"></b><span class="tag noreply" id="talkKind"></span><span class="muted small" id="talkMeta"></span>
          <span class="grow"></span>
          <button class="plain" id="talkReport" type="button" hidden>Open the report</button>
          <button class="plain danger" id="talkDelete" type="button" hidden>Delete conversation</button>
        </div>
        <div class="talk" id="talk" hidden></div>
        <div class="write" id="talkWrite" hidden>
          <textarea id="talkText" maxlength="4000" placeholder="Write a reply. It shows under Messages in their Alloy within a couple of minutes." aria-label="Your reply"></textarea>
          <div class="boxpick" id="talkBox"></div>
          <div class="row"><span id="talkError" class="error" style="margin:0"></span><span class="grow"></span><span class="muted small">\u2318 Return sends</span><button id="talkSend" type="button">Send</button></div>
        </div>
      </div>
    </div>
  </section>

  <section id="tab-diag" hidden>
    <p class="lead">Diagnostic reports from Alloy: ones people chose to send, and ones Alloy sent by itself (Automatic in the Sent column). Tick the ones you want, then download them or send them a message. With nothing ticked, the buttons use every report shown below. A report marked Advanced came from an Alloy with \u201cSend advanced diagnostics\u201d turned on, and holds much more; search for \u201cadvanced\u201d to see only those.</p>
    <div class="stats">
      <button class="card stat" type="button" data-status=""><b id="dAll">\u2013</b><span>reports</span></button>
      <button class="card stat" type="button" data-status="waiting"><b id="dWaiting">\u2013</b><span>they replied, waiting for you</span></button>
      <button class="card stat" type="button" data-status="new"><b id="dNew">\u2013</b><span>not answered yet</span></button>
      <button class="card stat" type="button" data-status="answered"><b id="dAnswered">\u2013</b><span>you wrote last</span></button>
      <button class="card stat" type="button" data-status="noreply"><b id="dNoReply">\u2013</b><span>can\u2019t be answered (before 2.1)</span></button>
    </div>
    <div class="row">
      <input id="dq" type="search" placeholder="Search game or what happened" aria-label="Search game or what happened">
      <select id="dVersion" aria-label="Alloy version"><option value="">Every Alloy version</option></select>
      <select id="dStatus" aria-label="Replies">
        <option value="">Every report</option>
        <option value="waiting">They replied</option>
        <option value="new">Not answered yet</option>
        <option value="answered">You wrote last</option>
        <option value="noreply">Can\u2019t be answered</option>
      </select>
      <select id="dSent" aria-label="Who sent it">
        <option value="">Every sender</option>
        <option value="automatic">Automatic</option>
        <option value="player">Sent by the player</option>
      </select>
      <label class="muted">Since <input id="dSince" type="date"></label>
      <button class="plain" id="dReset" type="button" hidden>Show all</button>
    </div>
    <div class="actions card">
      <label class="check"><input type="checkbox" id="dAllBox" aria-label="Tick every report shown"><span id="dCount">Loading\u2026</span></label>
      <button class="link" id="dClear" type="button" hidden>Untick all</button>
      <span class="grow"></span>
      <button class="plain" id="dZip" type="button" disabled>Download (.zip)</button>
      <button class="plain" id="dOne" type="button" disabled>Download (one file)</button>
      <button id="dMessage" type="button" disabled>Send a message\u2026</button>
    </div>
    <p id="dProgress" class="muted" role="status" hidden></p>
    <div class="card scroll">
      <table>
        <thead><tr><th class="pick"></th><th>No.</th><th>When</th><th>Game</th><th>Sent</th><th>Alloy</th><th>What happened</th><th>Replies</th></tr></thead>
        <tbody id="diags"></tbody>
      </table>
      <p id="diagsEmpty" class="muted" hidden>None yet.</p>
    </div>
  </section>

  <section id="tab-games" hidden>
    <p class="lead">Answers to \u201cDid the game work well?\u201d, which Alloy asks after a game closes. Answers marked Automatic are notes Alloy wrote by itself, such as when the player switched engine from a suggestion.</p>
    <div class="row">
      <input id="search" type="search" placeholder="Filter by game name" aria-label="Filter by game name">
      <select id="worked" aria-label="Answer">
        <option value="">All answers</option>
        <option value="0">Didn\u2019t work well</option>
        <option value="1">Worked well</option>
      </select>
      <select id="gVersion" aria-label="Alloy version"><option value="">Every Alloy version</option></select>
      <select id="gEngine" aria-label="Engine"><option value="">Every engine</option></select>
      <select id="gSent" aria-label="Who sent it"><option value="">Every sender</option></select>
      <label class="muted">Since <input id="gSince" type="date"></label>
      <label class="check"><input type="checkbox" id="gReview"><span>With a review</span></label>
      <button class="plain" id="gReset" type="button" hidden>Show all</button>
    </div>
    <div class="row" style="margin-top:10px">
      <span class="muted small" id="gNote"></span><span class="grow"></span>
      <button class="plain" id="csv" type="button">Download CSV</button>
      <button id="gNo" type="button" title="One file with every answer that says the game didn\u2019t work, with the filters above">Download the \u201cdidn\u2019t work\u201d answers</button>
    </div>
    <p id="gProgress" class="muted" role="status" hidden></p>
    <div class="stats" style="margin-top:14px">
      <div class="card stat"><b id="sTotal">\u2013</b><span>reports</span></div>
      <div class="card stat"><b id="sGames">\u2013</b><span>games</span></div>
      <div class="card stat"><b id="sYes">\u2013</b><span>worked well</span></div>
      <div class="card stat"><b id="sNo">\u2013</b><span>didn\u2019t work well</span></div>
    </div>
    <h2>By game</h2>
    <div class="card scroll">
      <table>
        <thead><tr><th>Game</th><th>Worked</th><th>Didn\u2019t</th><th>Latest</th></tr></thead>
        <tbody id="games"></tbody>
      </table>
    </div>
    <h2 id="reportsTitle">Reports</h2>
    <div class="card scroll">
      <table>
        <thead><tr><th>When</th><th>Game</th><th>Answer</th><th>Sent</th><th>Alloy</th><th>Engine</th><th>Review</th><th></th></tr></thead>
        <tbody id="reports"></tbody>
      </table>
      <p id="empty" class="muted" hidden>No reports yet.</p>
      <div class="row" style="margin:12px 0 8px"><button class="plain" id="more" type="button" hidden>Show older</button></div>
    </div>
  </section>

  <section id="tab-usage" hidden>
    <h2 style="margin-top:0">People using Alloy</h2>
    <p class="lead">Counted once a day per Mac, with no id: these are totals, not people we can tell apart. Days, weeks and months are UTC. Macs counted starts with Alloy 2.0.</p>
    <div class="stats">
      <div class="card stat"><b id="uToday">\u2013</b><span>active today</span></div>
      <div class="card stat"><b id="uWeek">\u2013</b><span>active this week</span></div>
      <div class="card stat"><b id="uMonth">\u2013</b><span>active this month</span></div>
      <div class="card stat"><b id="uMacs">\u2013</b><span>Macs counted (since 2.0)</span></div>
      <div class="card stat"><b id="uEngine">\u2013</b><span>engine downloads (GitHub)</span></div>
      <div class="card stat"><b id="uSite">\u2013</b><span>website downloads</span></div>
    </div>
    <div class="card">
      <span class="muted">Active each day, last 30 days</span>
      <div class="bars" id="uBars"></div>
      <div class="axis"><span id="uFrom"></span><span id="uVersions"></span><span>today</span></div>
    </div>
  </section>

  <section id="tab-notices" hidden>
    <h2 style="margin-top:0">Notice board</h2>
    <p class="lead">What you put up here shows on the flake.co.in home page under &ldquo;Notice board&rdquo;, within about a minute. Notices are plain text. Leave an empty line between paragraphs, start lines with &ldquo;- &rdquo; for a list, put **two stars** around words for bold, and paste a full https:// address for a link.</p>
    <div class="nb">
      <div class="card">
        <b id="nHead">New notice</b>
        <label class="field">Title<input id="nTitle" type="text" maxlength="120" autocomplete="off" placeholder="Alloy 3.0.2 is out"></label>
        <label class="field">Label (optional; people can filter the board by it)<input id="nTag" type="text" maxlength="24" list="nTags" autocomplete="off" placeholder="Update"></label>
        <datalist id="nTags"><option value="Update"><option value="Known issues"><option value="Heads-up"><option value="News"></datalist>
        <label class="field">Text<textarea id="nText" maxlength="30000" placeholder="What changed, in plain words."></textarea></label>
        <div class="row">
          <label class="check"><input type="checkbox" id="nPinned"> Pin to the top of the board</label>
          <span class="grow"></span><span class="muted small" id="nCount">0 / 30000</span>
        </div>
        <p class="error" id="nError"></p>
        <div class="row" style="justify-content:flex-end">
          <button class="plain" id="nCancel" type="button" hidden>Cancel</button>
          <button class="plain" id="nDraft" type="button">Save as a draft</button>
          <button id="nPublish" type="button">Put it up</button>
        </div>
      </div>
      <div class="card">
        <span class="muted small">How it will look on the site</span>
        <div class="nprev" id="nPreview"></div>
      </div>
    </div>
    <h2>On the board</h2>
    <div class="card scroll">
      <table id="nTable">
        <thead><tr><th>Notice</th><th>Label</th><th>Where</th><th>Views</th><th>Date</th><th></th></tr></thead>
        <tbody id="nRows"></tbody>
      </table>
      <p class="muted" id="nEmpty" style="margin:8px" hidden>Nothing on the board yet. Write the first notice above.</p>
    </div>
  </section>

  <section id="tab-supporters" hidden>
    <h2 style="margin-top:0">People to tell when donations open</h2>
    <p class="lead">People who left their email address on the Support us page of flake.co.in, to be told when donations open. Only the address and the date are kept. Write to them once, when donations open, with the addresses in Bcc so nobody sees anyone else\u2019s. When someone asks to be taken off, remove their address here.</p>
    <div class="stats">
      <div class="card stat"><b id="pTotal">\u2013</b><span id="pTotalWord">people</span></div>
    </div>
    <div class="row">
      <button id="pCopy" type="button" disabled>Copy all addresses</button>
      <button class="plain" id="pSave" type="button" disabled>Download</button>
      <span id="pNote" class="muted" role="status"></span>
    </div>
    <div class="card scroll" style="margin-top:12px">
      <table id="pTable">
        <thead><tr><th>Address</th><th>Signed up</th><th></th></tr></thead>
        <tbody id="pRows"></tbody>
      </table>
      <p class="muted" id="pEmpty" style="margin:8px" hidden>Nobody has signed up yet.</p>
    </div>
  </section>

  <section id="tab-settings" hidden>
    <p class="lead">What the server does by itself. Set the newest version at each release.</p>
    <div class="setgrid">
      <div class="card">
        <b>Automatic reply to reports from an older Alloy</b>
        <label class="field">Newest Alloy version<input id="sLatest" type="text" maxlength="20" placeholder="3.0.3" autocomplete="off"></label>
        <label class="switch"><input type="checkbox" id="sAuto"><span>Answer a report from an older version by itself, with an Update button</span></label>
        <label class="field">The reply (leave empty for the standard text)<textarea id="sText" maxlength="4000"></textarea></label>
        <p class="muted small" style="margin:0">{version} is their Alloy, {latest} the newest, {game} the game. The reply shows under Messages in their Alloy, marked as automatic, with a \u201cClick Here to Update\u201d button (Alloy 3.0.3 and later; older ones show the text).</p>
        <p class="error" id="sError" style="margin:0"></p>
        <div class="row"><span class="muted small" id="sSaved" role="status"></span><span class="grow"></span><button id="sSave" type="button">Save</button></div>
      </div>
      <div class="card">
        <b>How it reads</b>
        <div class="thread" style="padding:0;border:0" id="sPreview"></div>
      </div>
      <div class="card">
        <b>Remove personal details from stored reports</b>
        <p class="muted small" style="margin:0">Alloy 3.1 removes personal details before it sends anything. Older Alloys left some in: the computer\u2019s name in Unreal crash logs, the machine, sign-in and crash IDs Unreal writes, external drives\u2019 names, Epic sign-ins. The server now removes them from every report that arrives, from any Alloy. This button does the same to the reports already stored: the diagnostics (what the person wrote and the report) and the reviews in Game reports.</p>
        <p class="muted small" style="margin:0">Home folders become ~, drive names &lt;drive&gt;, computer names &lt;computer&gt;, e-mail addresses &lt;email&gt;, and user names, account, machine and crash IDs, passwords and tokens &lt;redacted&gt;. Game names and the rest of each log stay as they are. No report is deleted, but what is replaced can\u2019t be brought back. Running it again is safe: it only changes what is still there.</p>
        <p class="muted small" style="margin:0">It goes through the reports a batch at a time, slowly enough to stay under Cloudflare\u2019s limit, so keep this page open until it says Done. If it stops, click it again: it starts over and skips what is already clean.</p>
        <p class="error" id="pError" style="margin:0"></p>
        <div class="row"><span class="muted small" id="pStatus" role="status"></span><span class="grow"></span><button id="pRun" type="button">Remove personal details</button></div>
      </div>
    </div>
  </section>
</main>

<dialog id="diagView" aria-labelledby="diagTitle">
  <header>
    <b id="diagTitle"></b>
    <span class="row">
      <button class="plain" id="diagCopy" type="button">Copy</button>
      <button class="plain" id="diagSave" type="button">Download</button>
      <button class="plain danger" id="diagDelete" type="button">Delete</button>
      <button class="plain" id="diagClose" type="button">Close</button>
    </span>
  </header>
  <pre id="diagBody"></pre>
  <div class="thread">
    <b>Conversation in their Alloy</b>
    <div id="diagThread" class="thread" style="padding:0;border:0"></div>
    <p id="diagNoReply" class="muted" hidden>This report came from an Alloy without replies (before 2.1), so it can\u2019t be answered in Alloy.</p>
    <div id="diagReplyBox">
      <textarea id="diagReply" maxlength="4000" placeholder="Write a reply. It appears under Messages in their Alloy." aria-label="Your reply"></textarea>
      <div class="boxpick" id="diagBox" style="margin-top:8px"></div>
      <div class="row" style="justify-content:flex-end;margin-top:8px"><span id="diagError" class="error" style="margin:0"></span><button id="diagSend" type="button">Send Reply</button></div>
    </div>
  </div>
</dialog>

<dialog id="compose" aria-labelledby="mTitle">
  <header><b id="mTitle">Send a message</b><button class="plain" id="mClose" type="button">Close</button></header>
  <div class="body">
    <p id="mWho" style="margin:0"></p>
    <label class="check"><input type="checkbox" id="mSkip"><span>Leave out people I\u2019ve already written to</span></label>
    <div class="row">
      <select id="mSaved" aria-label="Saved messages"><option value="">Saved messages\u2026</option></select>
      <button class="link danger" id="mForget" type="button" hidden>Remove it</button>
      <span class="grow"></span>
      <span class="muted small">Put in each person\u2019s own:</span>
      <button class="plain" type="button" data-insert="{game}">game name</button>
      <button class="plain" type="button" data-insert="{version}">Alloy version</button>
    </div>
    <textarea id="mText" maxlength="4000" placeholder="Write the message. It appears under Messages in each person\u2019s Alloy, the next time it checks (every few minutes from 3.0.3, every 3 hours before)." aria-label="Message"></textarea>
    <div class="boxpick" id="mBox"></div>
    <div class="row">
      <span id="mLength" class="muted small">0 of 4000</span>
      <span class="grow"></span>
      <input id="mName" type="text" maxlength="60" placeholder="Name, to save this message" aria-label="Name for saving this message">
      <button class="plain" id="mKeep" type="button" disabled>Save</button>
    </div>
    <div id="mPreviewBox" hidden>
      <div class="muted small" id="mPreviewFor" style="margin-bottom:4px"></div>
      <div class="preview" id="mPreview"></div>
    </div>
    <p id="mResult" role="status" style="margin:0"></p>
    <div class="row" style="justify-content:flex-end">
      <button class="plain" id="mCancel" type="button">Cancel</button>
      <button id="mSend" type="button" disabled>Send</button>
    </div>
  </div>
</dialog>

<script>
(() => {
  "use strict";
  const $ = (id) => document.getElementById(id);
  // location.origin, not location.href: a page opened as https://user:password@host/... must not put them in requests.
  const base = location.origin + location.pathname.replace(/\\/admin\\/?$/, "");
  const MAX_MESSAGE = 4000, CHUNK = 200;

  function el(tag, text, cls) { const e = document.createElement(tag); if (text != null) e.textContent = text; if (cls) e.className = cls; return e; }
  const when = (iso) => { const d = new Date(iso); return isNaN(d) ? iso : d.toLocaleString(undefined, { dateStyle: "medium", timeStyle: "short" }); };
  const sleep = (ms) => new Promise((done) => setTimeout(done, ms));
  const people = (n) => n + (n === 1 ? " person" : " people");
  const reportsWord = (n) => n + (n === 1 ? " report" : " reports");
  const fail = (e) => { $("error").textContent = e && e.message ? e.message : String(e); };
  const busy = (text) => { $("busy").textContent = text || ""; };

  // MARK: Talking to the server
  //
  // Cloudflare stops answering this network for 10 minutes after 20 requests in a minute, so the page keeps under
  // that by itself: at most 15 a minute, counting the page's own load. The rest is left for a reload and for the
  // Alloy on the same network, which asks this server for replies too.
  const asked = [Date.now()];
  async function pace() {
    for (;;) {
      const now = Date.now();
      while (asked.length && now - asked[0] > 60000) asked.shift();
      if (asked.length < 15) break;
      busy("Pausing " + Math.ceil((60000 - (now - asked[0])) / 1000) + " s to stay under Cloudflare\u2019s limit\u2026");
      await sleep(500);
    }
    asked.push(Date.now());
  }
  async function call(path, options = {}) {
    await pace();
    busy("Loading\u2026");
    let response;
    try { response = await fetch(base + path, { ...options, credentials: "same-origin" }); }   // the browser adds its sign-in
    catch { throw new Error("Couldn\u2019t reach the server. Check the connection and try again."); }
    finally { busy(""); }
    if (response.status === 401) throw new Error("Signed out. Reload the page to sign in again.");
    const isJSON = (response.headers.get("Content-Type") || "").includes("json");
    if (response.status === 429 || (response.status === 403 && !isJSON)) {
      throw new Error("Cloudflare is turning this page\u2019s requests away (too many in one minute). It lets them through again after about 10 minutes.");
    }
    const body = isJSON ? await response.json().catch(() => ({})) : {};
    if (!response.ok) throw new Error(body.error || ("The server answered " + response.status + "."));
    return body;
  }
  const send = (value) => ({ method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify(value) });

  /** A button that asks once more before it does something that can't be undone. */
  function twoStep(button, sureText, action, after = () => {}) {
    const normal = button.textContent;
    let timer = null;
    const reset = () => { clearTimeout(timer); timer = null; button.textContent = normal; button.classList.remove("sure"); after(); };
    button.addEventListener("click", async () => {
      if (!timer) {
        button.textContent = typeof sureText === "function" ? sureText() : sureText; button.classList.add("sure");
        timer = setTimeout(reset, 5000);
        return;
      }
      reset();
      button.disabled = true;
      try { await action(); } catch (e) { fail(e); }
      button.disabled = false;
      after();
    });
    return reset;
  }

  function save(blob, name) {
    const link = el("a"); link.href = URL.createObjectURL(blob); link.download = name;
    document.body.append(link); link.click(); link.remove();
    setTimeout(() => URL.revokeObjectURL(link.href), 60000);
  }
  const csvCell = (v) => { const s = v == null ? "" : String(v); return '"' + (/^[=+\\-@\\t\\r]/.test(s) ? "'" : "") + s.replace(/"/g, '""') + '"'; };

  // MARK: Diagnostics

  // MARK: Boxes in messages
  //
  // A message from Flake can carry a box: something Alloy offers the person with a button (3.0.3 and later). Alloy
  // decides what each box may do, and shows what would change before anything does. Older Alloys show the text only,
  // so the text must make sense by itself.
  const APP_SWITCHES = { advancedDiagnostics: "Send advanced diagnostics", askHowGamesRan: "Ask whether a game worked well after you play it",
    sendDiagnosticsWhenGamesRunBadly: "Send diagnostics when a game doesn\\u2019t run well", keepMouseInGame: "Keep the mouse inside full-screen games",
    steamOverlay: "Steam overlay in games (Shift-Tab)", installUpdatesAutomatically: "Install updates automatically" };
  const GAME_SWITCHES = { dlss: "DLSS upscaling", generatedFrames: "Frame generation", forceDX11: "Force DirectX 11", metalHUD: "Show metrics when the game starts",
    advertiseAVX: "Advertise AVX to the game", largeAddressSpace: "More memory for 32-bit games", rayTracing: "Ray tracing",
    loadsFolderModFiles: "Load mod files in the game\\u2019s folder" };
  const ENGINES = { dxmt: "Alloy Engine", d3dMetal: "D3DMetal" };
  const SYNC = { default: "Automatic", off: "Off", esync: "ESync", msync: "MSync" };
  const versionParts = (v) => { const m = /^(\\d+)\\.(\\d+)(?:\\.(\\d+))?/.exec(String(v || "").trim()); return m ? [+m[1], +m[2], +(m[3] || 0)] : null; };
  const older = (a, b) => { const x = versionParts(a), y = versionParts(b); if (!x || !y) return false; for (let i = 0; i < 3; i++) if (x[i] !== y[i]) return x[i] < y[i]; return false; };
  const showsBoxes = (version) => !!versionParts(version) && !older(version, "3.0.3");

  function changeWords(key, value) {
    if (typeof value === "boolean") return value ? "On" : "Off";
    if (key === "syncMode") return SYNC[value] || String(value);
    if (key === "frameRateCap") return value === "display" ? "The display\\u2019s refresh rate" : value === "off" ? "Off" : value + " frames a second";
    if (key === "videoMemoryMB") return value === "automatic" ? "Automatic" : (value % 1024 === 0 ? value / 1024 + " GB" : value + " MB");
    return value === "" ? "None" : String(value);
  }
  const SETTING_NAMES = { ...GAME_SWITCHES, syncMode: "Sync mode", frameRateCap: "Frame limit", videoMemoryMB: "Video memory", arguments: "Launch arguments" };

  /** What a box says, for showing it in a conversation here. */
  function describeCard(card) {
    const game = card.game ? " for " + card.game : "";
    switch (card.type) {
      case "setting": return { title: APP_SWITCHES[card.setting] || GAME_SWITCHES[card.setting] || card.setting, detail: "Shows this switch, with a button to where it is" + game + ".", chip: "Switch" };
      case "engine": return { title: "Switch engine to " + (ENGINES[card.backend] || card.backend) + game, detail: "Asks which games, switches them, and offers Revert."
        + (card.sendAfter ? " Then sends the next run\\u2019s diagnostics here." : ""), chip: "Can be undone" };
      case "settings": return { title: "Recommended settings" + game, detail: Object.entries(card.changes || {}).map(([k, v]) => (SETTING_NAMES[k] || k) + ": " + changeWords(k, v)).join("\\n")
        + (card.sendAfter ? "\\nThen sends the next run\\u2019s diagnostics here." : ""), chip: "Can be undone" };
      case "diagnostics": return { title: "Send diagnostics" + game, detail: "Asks them to send the game\\u2019s diagnostics into this conversation." + (card.advanced ? " Says the advanced kind would help more." : ""), chip: "Their choice" };
      case "update": return { title: "Update Alloy" + (card.version ? " to " + card.version : ""), detail: "A \\u201cClick Here to Update\\u201d button.", chip: "Update" };
      default: return null;
    }
  }

  /** The messages of a conversation, with boxes and the lines Alloy adds by itself. \`open(id)\` opens a report. */
  function drawMessages(box, messages, opening, openReport) {
    box.replaceChildren();
    if (opening) { const first = el("div", null, "msg player"); first.append(el("small", opening.label), document.createTextNode(opening.text)); box.append(first); }
    if (!messages.length && !opening) box.append(el("p", "No messages yet.", "muted"));
    for (const m of messages) {
      const card = m.card && typeof m.card === "object" ? m.card : null;
      if (card && (card.type === "event" || card.type === "report")) {
        const line = el("div", m.body + " \\u00b7 " + when(m.createdAt), "event");
        if (card.type === "report" && Number.isInteger(card.report) && openReport) {
          const link = el("button", "Open report " + card.report, "link"); link.type = "button"; link.onclick = () => openReport(card.report);
          line.append(" ", link);
        }
        box.append(line);
        continue;
      }
      const div = el("div", null, "msg " + (m.from === "flake" ? "flake" : "player") + (m.auto ? " auto" : ""));
      div.append(el("small", (m.from === "flake" ? (m.auto ? "Automatic reply" : "You") : "Player") + " \\u00b7 " + when(m.createdAt)), document.createTextNode(m.body));
      box.append(div);
      const said = card && m.from === "flake" ? describeCard(card) : null;
      if (said) { const b = el("div", null, "box"); b.append(el("b", said.title), el("span", said.detail), el("em", said.chip)); box.append(b); }
    }
    box.scrollTop = box.scrollHeight;
  }

  /** The "add a box" controls under a text box. \`context.game()\` and \`context.version()\` describe who it goes to. */
  function boxPicker(container, text, context) {
    const kind = el("select"); kind.setAttribute("aria-label", "Box to add to the message");
    for (const [value, label] of [["", "No box, text only"], ["setting", "Show where a switch is"], ["engine", "Switch engine"], ["settings", "Recommended settings"],
                                  ["diagnostics", "Ask for diagnostics"], ["update", "Update Alloy"]]) { const o = el("option", label); o.value = value; kind.append(o); }
    const suggest = el("button", "Write the text for me", "plain"); suggest.type = "button"; suggest.hidden = true;
    const note = el("span", "", "muted small");
    const top = el("div", null, "row"); top.append(kind, suggest, note);
    const opts = el("div", null, "boxopts");
    container.replaceChildren(top, opts);
    let read = () => null, words = () => "";
    const field = (label, control) => { const l = el("label", label, "field"); l.append(control); return l; };
    const pick = (pairs, chosen) => { const s = el("select"); for (const [v, label] of pairs) { const o = el("option", label); o.value = v; s.append(o); } if (chosen != null) s.value = chosen; return s; };
    const tick = (label) => { const l = el("label", null, "check"), box = el("input"); box.type = "checkbox"; l.append(box, el("span", label)); return [l, box]; };
    const gameField = () => { const i = el("input"); i.type = "text"; i.maxLength = 200; i.placeholder = (context.game() || "Their game") + " (leave empty for this one)"; return i; };
    const theGame = (input) => input.value.trim() || context.game() || "the game";
    function draw() {
      opts.replaceChildren(); suggest.hidden = !kind.value;
      const version = context.version();
      note.textContent = !kind.value ? "" : version && !showsBoxes(version) ? "Their Alloy (" + version + ") is older than 3.0.3: they will see only the text."
        : "Alloy 3.0.3 and later show the box. Older ones show only the text.";
      const grid = el("div", null, "grid"); opts.append(grid);
      if (kind.value === "setting") {
        const which = pick([...Object.entries(APP_SWITCHES).map(([k, v]) => [k, "Alloy: " + v]), ...Object.entries(GAME_SWITCHES).map(([k, v]) => [k, "Game: " + v])]);
        const game = gameField();
        grid.append(field("Switch", which), field("Game (for a game\\u2019s switch)", game));
        read = () => ({ type: "setting", setting: which.value, ...(GAME_SWITCHES[which.value] && game.value.trim() ? { game: game.value.trim() } : {}) });
        words = () => APP_SWITCHES[which.value] ? "You\\u2019ll find \\u201c" + APP_SWITCHES[which.value] + "\\u201d in Alloy under Advanced, then Settings."
          : "You\\u2019ll find \\u201c" + GAME_SWITCHES[which.value] + "\\u201d on the game\\u2019s page in Alloy: open " + theGame(game) + ", then Game Page.";
      } else if (kind.value === "engine") {
        const engine = pick(Object.entries(ENGINES)), game = gameField(), [afterLabel, after] = tick("Then send me the next run\\u2019s diagnostics");
        grid.append(field("Engine", engine), field("Game", game)); opts.append(afterLabel);
        read = () => ({ type: "engine", backend: engine.value, ...(game.value.trim() ? { game: game.value.trim() } : {}), ...(after.checked ? { sendAfter: true } : {}) });
        words = () => "Please try " + theGame(game) + " on " + ENGINES[engine.value] + ". You can switch the engine on the game\\u2019s page in Alloy, and switch back there too.";
      } else if (kind.value === "settings") {
        const controls = {};
        for (const [key, label] of Object.entries(GAME_SWITCHES)) { controls[key] = pick([["", "Leave as it is"], ["on", "On"], ["off", "Off"]]); grid.append(field(label, controls[key])); }
        controls.syncMode = pick([["", "Leave as it is"], ...Object.entries(SYNC)]); grid.append(field("Sync mode", controls.syncMode));
        const cap = pick([["", "Leave as it is"], ["display", "The display\\u2019s refresh rate"], ["off", "Off"], ["fixed", "A number:"]]), fps = el("input"); fps.type = "number"; fps.min = 20; fps.max = 360; fps.value = 60;
        const capBox = el("span", null, "row"); capBox.append(cap, fps); grid.append(field("Frame limit", capBox));
        const mem = pick([["", "Leave as it is"], ["automatic", "Automatic"], ["fixed", "GB:"]]), gb = el("input"); gb.type = "number"; gb.min = 1; gb.max = 64; gb.value = 6;
        const memBox = el("span", null, "row"); memBox.append(mem, gb); grid.append(field("Video memory", memBox));
        const argsOn = pick([["", "Leave as they are"], ["set", "Set to:"]]), args = el("input"); args.type = "text"; args.maxLength = 200; args.placeholder = "-dx11";
        const argBox = el("span", null, "row"); argBox.append(argsOn, args); grid.append(field("Launch arguments", argBox));
        const game = gameField(), [afterLabel, after] = tick("Then send me the next run\\u2019s diagnostics");
        grid.append(field("Game", game)); opts.append(afterLabel);
        const changes = () => {
          const c = {};
          for (const key of Object.keys(GAME_SWITCHES)) if (controls[key].value) c[key] = controls[key].value === "on";
          if (controls.syncMode.value) c.syncMode = controls.syncMode.value;
          if (cap.value === "fixed") { const n = Math.round(Number(fps.value)); if (!(n >= 20 && n <= 360)) throw new Error("The frame limit must be between 20 and 360."); c.frameRateCap = n; }
          else if (cap.value) c.frameRateCap = cap.value;
          if (mem.value === "fixed") { const n = Math.round(Number(gb.value)); if (!(n >= 1 && n <= 64)) throw new Error("Video memory must be between 1 and 64 GB."); c.videoMemoryMB = n * 1024; }
          else if (mem.value) c.videoMemoryMB = "automatic";
          if (argsOn.value) c.arguments = args.value.trim();
          if (!Object.keys(c).length) throw new Error("Choose at least one setting to recommend.");
          return c;
        };
        read = () => ({ type: "settings", changes: changes(), ...(game.value.trim() ? { game: game.value.trim() } : {}), ...(after.checked ? { sendAfter: true } : {}) });
        words = () => "Please try these settings for " + theGame(game) + " (on the game\\u2019s page in Alloy): "
          + Object.entries(changes()).map(([k, v]) => SETTING_NAMES[k] + ": " + changeWords(k, v)).join("; ") + ".";
      } else if (kind.value === "diagnostics") {
        const game = gameField(), [advLabel, adv] = tick("Say the advanced kind would help more (they choose; it stays off unless they turn it on)");
        grid.append(field("Game", game)); opts.append(advLabel);
        read = () => ({ type: "diagnostics", ...(game.value.trim() ? { game: game.value.trim() } : {}), ...(adv.checked ? { advanced: true } : {}) });
        words = () => "Could you send me the diagnostics of " + theGame(game) + "? In Alloy: Advanced, then Diagnostics, choose the game and click Send after a run.";
      } else if (kind.value === "update") {
        const version = el("input"); version.type = "text"; version.maxLength = 20; version.placeholder = "3.0.3"; version.value = context.latest ? context.latest() : "";
        grid.append(field("Newest version", version));
        read = () => { const v = version.value.trim(); if (v && !versionParts(v)) throw new Error("The version must look like 3.0.3."); return { type: "update", ...(v ? { version: v } : {}) }; };
        words = () => "A newer Alloy is out" + (version.value.trim() ? " (" + version.value.trim() + ")" : "") + ". Please update: the Alloy menu, Check for Updates, or flake.co.in.";
      } else { read = () => null; words = () => ""; opts.replaceChildren(); }
    }
    kind.addEventListener("change", draw);
    suggest.onclick = () => { try { text.value = words(); text.dispatchEvent(new Event("input")); text.focus(); } catch (e) { note.textContent = e.message; } };
    draw();
    return {
      /** The box to send, or null. Throws with what is missing. */
      card: () => read(),
      /** The text to send: what was written, or the suggested words when a box is sent with nothing written. */
      body: () => text.value.trim() || (kind.value ? words() : ""),
      reset: () => { kind.value = ""; draw(); },
      redraw: draw,
    };
  }

  let diags = [], selected = new Set(), shownIds = [], lastTick = null, working = false;
  const STATUS = { waiting: "They replied", new: "Not answered yet", answered: "You wrote last", noreply: "Can\u2019t reply" };
  /** Who sent a report or an answer: Alloy by itself, or the player. Alloy 3.1 and later say so; for older ones the
   *  Worker works it out from the words Alloy itself wrote, and the hover says that. */
  const SENT = { automatic: "Automatic", player: "Sent by the player" };
  function sentTag(row) {
    const auto = row.sent_by === "automatic", tag = el("span", auto ? "Automatic" : "Player", "tag " + (auto ? "auto" : "player"));
    tag.title = (auto ? "Alloy sent this by itself" : "The player sent this")
      + (row.sent_by_inferred ? " (from an Alloy before 3.1: worked out from the words Alloy wrote)" : "");
    return tag;
  }
  const statusOf = (d) => !d.can_reply ? "noreply" : d.last_from === "player" ? "waiting"
    : (d.flake_count ?? (d.last_from === "flake" ? 1 : 0)) ? "answered" : "new";

  async function loadDiagnostics() {
    const all = [];
    for (let before = null; ;) {
      const page = await call("/diagnostics?limit=1000" + (before ? "&before=" + before : ""));
      all.push(...page.diagnostics);
      if (!page.next || !page.diagnostics.length) break;
      before = page.next;
    }
    diags = all;
    const still = new Set(all.map((d) => d.id));
    selected = new Set([...selected].filter((id) => still.has(id)));
    const versions = [...new Set(all.map((d) => d.alloy_version).filter(Boolean))]
      .sort((a, b) => b.localeCompare(a, undefined, { numeric: true }));
    const chosen = $("dVersion").value;
    $("dVersion").replaceChildren(new Option("Every Alloy version", ""), ...versions.map((v) => new Option("Alloy " + v, v)));
    $("dVersion").value = versions.includes(chosen) ? chosen : "";
    const count = (s) => all.filter((d) => statusOf(d) === s).length;
    $("dAll").textContent = all.length; $("dWaiting").textContent = count("waiting"); $("dNew").textContent = count("new");
    $("dAnswered").textContent = count("answered"); $("dNoReply").textContent = count("noreply");
    const sentCount = (by) => all.filter((d) => d.sent_by === by).length;
    for (const o of $("dSent").options) o.textContent = (o.value ? SENT[o.value] : "Every sender") + " (" + (o.value ? sentCount(o.value) : all.length) + ")";
    drawDiagnostics();
  }

  function shown() {
    const q = $("dq").value.trim().toLowerCase(), version = $("dVersion").value, status = $("dStatus").value, since = $("dSince").value, sent = $("dSent").value;
    const from = since ? new Date(since + "T00:00:00").getTime() : null;
    return diags.filter((d) => (!q || (d.game + "\\n" + (d.note || "") + (d.advanced ? "\\nadvanced" : "")).toLowerCase().includes(q) || q === String(d.id) || q === "#" + d.id)
      && (!version || d.alloy_version === version) && (!status || statusOf(d) === status) && (!sent || d.sent_by === sent)
      && (from == null || new Date(d.created_at).getTime() >= from));
  }
  /** What the buttons act on: the ticked reports, or every report shown when none is ticked. */
  const targets = () => selected.size ? diags.filter((d) => selected.has(d.id)) : shown();

  function drawDiagnostics() {
    const list = shown();
    shownIds = list.map((d) => d.id); lastTick = null;
    const rows = document.createDocumentFragment();
    list.forEach((d, index) => {
      const tr = el("tr"); if (selected.has(d.id)) tr.className = "on";
      const pick = el("td", null, "pick"), box = el("input");
      box.type = "checkbox"; box.checked = selected.has(d.id); box.setAttribute("aria-label", "Report " + d.id + ", " + d.game);
      box.addEventListener("click", (event) => tick(index, box.checked, event.shiftKey));
      pick.append(box);
      const game = el("td"), open = el("button", d.game, "gamebtn");
      open.type = "button"; open.title = "Read this report"; open.onclick = () => view(d.id).catch(fail);
      game.append(open);
      if (d.advanced) game.append(el("span", "Advanced", "tag adv"));
      const what = el("td", null, "review clamp"); what.append(el("div", d.note || ""));
      const st = statusOf(d), replies = el("td");
      replies.append(el("span", STATUS[st] + (d.message_count ? " \u00b7 " + d.message_count : ""), "tag " + st));
      const sent = el("td"); sent.append(sentTag(d));
      tr.append(pick, el("td", d.id, "num muted"), el("td", when(d.created_at), "when"), game, sent, el("td", d.alloy_version, "num"), what, replies);
      rows.append(tr);
    });
    $("diags").replaceChildren(rows);
    $("diagsEmpty").hidden = list.length > 0;
    $("diagsEmpty").textContent = diags.length ? "No report matches. Change the search or choose Show all." : "None yet.";
    const filtered = Boolean($("dq").value.trim() || $("dVersion").value || $("dStatus").value || $("dSent").value || $("dSince").value);
    $("dReset").hidden = !filtered;
    for (const card of document.querySelectorAll("button.stat")) card.classList.toggle("on", card.dataset.status !== "" && card.dataset.status === $("dStatus").value);
    drawActions();
  }

  function tick(index, on, range) {
    const from = range && lastTick != null ? Math.min(lastTick, index) : index;
    const to = range && lastTick != null ? Math.max(lastTick, index) : index;
    const rows = $("diags").children;
    for (let i = from; i <= to; i++) {
      if (on) selected.add(shownIds[i]); else selected.delete(shownIds[i]);
      rows[i].className = on ? "on" : "";
      rows[i].querySelector("input").checked = on;
    }
    lastTick = index;
    drawActions();
  }

  function drawActions() {
    const ticked = shownIds.filter((id) => selected.has(id)).length, hidden = selected.size - ticked;
    const box = $("dAllBox");
    box.checked = shownIds.length > 0 && ticked === shownIds.length;
    box.indeterminate = ticked > 0 && ticked < shownIds.length;
    box.disabled = !shownIds.length;
    const list = targets(), some = selected.size > 0, reachable = list.filter((d) => d.can_reply).length;
    $("dCount").textContent = some
      ? selected.size + " of " + diags.length + " ticked" + (hidden ? " (" + hidden + " not shown by the filters)" : "")
      : shownIds.length === diags.length ? "Nothing ticked: the buttons use all " + reportsWord(diags.length)
      : "Nothing ticked: the buttons use the " + reportsWord(shownIds.length) + " shown";
    $("dClear").hidden = !some;
    const n = (some ? "" : "all ") + list.length;
    $("dZip").textContent = "Download " + n + " (.zip)";
    $("dOne").textContent = "Download " + n + " (one file)";
    $("dMessage").textContent = reachable ? "Message " + (some ? "" : "all ") + people(reachable) + "\u2026" : "No one here to message";
    $("dZip").disabled = $("dOne").disabled = working || !list.length;
    $("dMessage").disabled = working || !reachable;
  }

  $("dAllBox").addEventListener("click", () => {
    const on = $("dAllBox").checked;
    for (const id of shownIds) { if (on) selected.add(id); else selected.delete(id); }
    drawDiagnostics();
  });
  $("dClear").onclick = () => { selected.clear(); drawDiagnostics(); };
  let typing;
  $("dq").addEventListener("input", () => { clearTimeout(typing); typing = setTimeout(drawDiagnostics, 150); });
  for (const id of ["dVersion", "dStatus", "dSent", "dSince"]) $(id).addEventListener("change", drawDiagnostics);
  $("dReset").onclick = () => { $("dq").value = ""; $("dVersion").value = ""; $("dStatus").value = ""; $("dSent").value = ""; $("dSince").value = ""; drawDiagnostics(); };
  for (const card of document.querySelectorAll("button.stat")) card.onclick = () => { $("dStatus").value = card.dataset.status; drawDiagnostics(); };

  // MARK: Downloading reports

  /** Reports with their text and conversations, as few requests as the server's answer size allows. */
  async function gather(ids, progress) {
    const out = [];
    let rest = ids.slice();
    while (rest.length) {
      const now = rest.slice(0, 1000), later = rest.slice(1000);
      const answer = await call("/diagnostics/export", send({ ids: now }));
      out.push(...answer.reports);
      if (!answer.reports.length && answer.rest.length) throw new Error("The server sent no reports. Try again.");
      rest = answer.rest.concat(later);
      progress(out.length);
    }
    return out;
  }

  function reportText(r) {
    const lines = ["# Alloy report " + r.id + ": " + r.game, "",
      "- Sent: " + r.created_at, "- Alloy: " + (r.alloy_version || "?"), ...(r.advanced ? ["- Advanced diagnostics: yes"] : []),
      "- Can be answered in Alloy: " + (r.can_reply ? "yes" : "no (sent before Alloy 2.1)"), "",
      "## What happened, in their words", "", r.note || "(nothing written)", "", "## Report", "", r.body];
    if (r.messages && r.messages.length) {
      lines.push("", "## Conversation", "");
      for (const m of r.messages) lines.push("**" + (m.from === "flake" ? "Flake" : "Player") + "**, " + m.createdAt + ":", "", m.body, "");
    }
    return lines.join("\\n").replace(/\\n+$/, "") + "\\n";
  }
  const fileName = (r) => String(r.id).padStart(5, "0") + " "
    + (r.game.replace(/[\\/\\\\:*?"<>|\\u0000-\\u001f]/g, " ").replace(/\\s+/g, " ").trim().slice(0, 70).replace(/[. ]+$/, "") || "game") + ".md";
  const today = () => { const d = new Date(), p = (n) => String(n).padStart(2, "0"); return d.getFullYear() + "-" + p(d.getMonth() + 1) + "-" + p(d.getDate()); };

  const crcTable = (() => {
    const table = new Uint32Array(256);
    for (let n = 0; n < 256; n++) { let c = n; for (let k = 0; k < 8; k++) c = c & 1 ? 0xEDB88320 ^ (c >>> 1) : c >>> 1; table[n] = c >>> 0; }
    return table;
  })();
  function crc32(bytes) {
    let c = 0xFFFFFFFF;
    for (let i = 0; i < bytes.length; i++) c = crcTable[(c ^ bytes[i]) & 0xFF] ^ (c >>> 8);
    return (c ^ 0xFFFFFFFF) >>> 0;
  }
  async function deflate(bytes) {
    if (typeof CompressionStream !== "function") return null;
    try {
      const stream = new Blob([bytes]).stream().pipeThrough(new CompressionStream("deflate-raw"));
      return new Uint8Array(await new Response(stream).arrayBuffer());
    } catch { return null; }
  }
  /** A .zip of text files, made here in the page. Compressed where the browser can, stored as they are otherwise. */
  async function zip(files) {
    const encoder = new TextEncoder(), parts = [], central = [];
    const now = new Date();
    const time = (now.getHours() << 11) | (now.getMinutes() << 5) | (now.getSeconds() >> 1);
    const date = ((now.getFullYear() - 1980) << 9) | ((now.getMonth() + 1) << 5) | now.getDate();
    let offset = 0;
    for (const file of files) {
      const name = encoder.encode(file.name), raw = encoder.encode(file.text), crc = crc32(raw);
      const packed = await deflate(raw), smaller = packed && packed.length < raw.length;
      const data = smaller ? packed : raw, method = smaller ? 8 : 0;
      const local = new DataView(new ArrayBuffer(30));
      local.setUint32(0, 0x04034b50, true); local.setUint16(4, 20, true); local.setUint16(6, 0x0800, true);   // names are UTF-8
      local.setUint16(8, method, true); local.setUint16(10, time, true); local.setUint16(12, date, true);
      local.setUint32(14, crc, true); local.setUint32(18, data.length, true); local.setUint32(22, raw.length, true);
      local.setUint16(26, name.length, true);
      parts.push(local.buffer, name, data);
      const entry = new DataView(new ArrayBuffer(46));
      entry.setUint32(0, 0x02014b50, true); entry.setUint16(4, 20, true); entry.setUint16(6, 20, true); entry.setUint16(8, 0x0800, true);
      entry.setUint16(10, method, true); entry.setUint16(12, time, true); entry.setUint16(14, date, true);
      entry.setUint32(16, crc, true); entry.setUint32(20, data.length, true); entry.setUint32(24, raw.length, true);
      entry.setUint16(28, name.length, true); entry.setUint32(42, offset, true);
      central.push(entry.buffer, name);
      offset += 30 + name.length + data.length;
    }
    const centralSize = central.reduce((n, p) => n + p.byteLength, 0);
    const end = new DataView(new ArrayBuffer(22));
    end.setUint32(0, 0x06054b50, true); end.setUint16(8, files.length, true); end.setUint16(10, files.length, true);
    end.setUint32(12, centralSize, true); end.setUint32(16, offset, true);
    return new Blob([...parts, ...central, end.buffer], { type: "application/zip" });
  }

  function progress(text) { $("dProgress").hidden = !text; $("dProgress").textContent = text || ""; }
  async function download(kind) {
    const list = targets();
    if (!list.length || working) return;
    working = true; drawActions(); $("error").textContent = "";
    try {
      progress("Fetching " + reportsWord(list.length) + "\u2026");
      const reports = await gather(list.map((d) => d.id), (n) => progress("Fetched " + n + " of " + list.length + "\u2026"));
      const about = new Map(list.map((d) => [d.id, d]));
      const stamp = today();
      if (kind === "one") {
        const head = "Alloy diagnostic reports: " + reports.length + ", downloaded " + stamp + ".\\n\\n";
        save(new Blob([head + reports.map(reportText).join("\\n---\\n\\n")], { type: "text/markdown" }), "alloy-reports-" + stamp + ".md");
      } else {
        const folder = "Alloy reports " + stamp + "/";
        const index = [["number", "sent", "game", "alloy", "replies", "messages", "what happened", "file", "advanced"].join(",")];
        const files = reports.map((r) => {
          const d = about.get(r.id);
          index.push([r.id, r.created_at, r.game, r.alloy_version, d ? STATUS[statusOf(d)] : "", r.messages.length, r.note, fileName(r), r.advanced ? "yes" : ""].map(csvCell).join(","));
          return { name: folder + fileName(r), text: reportText(r) };
        });
        files.push({ name: folder + "index.csv", text: "\ufeff" + index.join("\\r\\n") + "\\r\\n" });
        progress("Packing " + reportsWord(reports.length) + "\u2026");
        save(await zip(files), "alloy-reports-" + stamp + ".zip");
      }
      const gone = list.length - reports.length;
      progress("Downloaded " + reportsWord(reports.length) + (kind === "one" ? " as one file." : " as a .zip.")
        + (gone ? " " + gone + " had been deleted since this page loaded." : "") + " Look in your browser\u2019s downloads.");
    } catch (e) { progress(""); fail(e); }
    working = false; drawActions();
  }
  $("dZip").onclick = () => download("zip");
  $("dOne").onclick = () => download("one");

  // MARK: One report

  let openReport = null;
  const diagBox = boxPicker($("diagBox"), $("diagReply"), { game: () => (openReport && openReport.game) || "", version: () => (openReport && openReport.alloy_version) || "", latest: () => settings.latestVersion });
  function showThread(messages) { drawMessages($("diagThread"), messages, null, null); }
  async function view(id) {
    $("error").textContent = "";
    const full = await call("/diagnostics/" + id);
    openReport = full;
    $("diagTitle").textContent = "No. " + full.id + " \u00b7 " + full.game + " \u00b7 Alloy " + full.alloy_version + " \u00b7 " + when(full.created_at)
      + (full.advanced ? " \u00b7 Advanced" : "");
    $("diagBody").textContent = (full.note ? "What happened: " + full.note + "\\n\\n" : "") + full.body;
    showThread(full.messages || []);
    $("diagNoReply").hidden = full.can_reply;
    $("diagReplyBox").hidden = !full.can_reply;
    $("diagReply").value = ""; $("diagError").textContent = ""; diagBox.reset();
    resetDelete();
    $("diagView").showModal();
  }
  $("diagSend").onclick = async () => {
    $("diagError").textContent = "";
    let card, text;
    try { card = diagBox.card(); text = diagBox.body(); } catch (e) { $("diagError").textContent = e.message; return; }
    if (!text || !openReport) return;
    $("diagSend").disabled = true;
    try {
      await call("/diagnostics/" + openReport.id + "/messages", send(card ? { body: text, card } : { body: text }));
      const full = await call("/diagnostics/" + openReport.id);
      openReport = full;
      showThread(full.messages || []);
      $("diagReply").value = ""; diagBox.reset();
      const row = diags.find((d) => d.id === full.id);
      if (row) { row.message_count = full.messages.length; row.flake_count = full.messages.filter((m) => m.from === "flake").length; row.last_from = "flake"; }
      drawDiagnostics();
    } catch (e) { $("diagError").textContent = e.message; }
    $("diagSend").disabled = false;
  };
  $("diagClose").onclick = () => $("diagView").close();
  $("diagCopy").onclick = () => navigator.clipboard.writeText($("diagBody").textContent).catch(() => {});
  $("diagSave").onclick = () => { if (openReport) save(new Blob([reportText(openReport)], { type: "text/markdown" }), fileName(openReport)); };
  const resetDelete = twoStep($("diagDelete"), "Really delete? It can\u2019t be undone", async () => {
    if (!openReport) return;
    const id = openReport.id;
    $("diagView").close();
    await call("/diagnostics/" + id, { method: "DELETE" });
    selected.delete(id);
    await loadDiagnostics();
  });

  // MARK: A message to many

  const SAVED = "alloy-admin-saved-messages";
  let recipients = [];
  function savedMessages() { try { const list = JSON.parse(localStorage.getItem(SAVED) || "[]"); return Array.isArray(list) ? list.filter((m) => m && typeof m.name === "string" && typeof m.text === "string") : []; } catch { return []; } }
  function storeMessages(list) { try { localStorage.setItem(SAVED, JSON.stringify(list)); return true; } catch { return false; } }
  function drawSaved(choose = "") {
    const list = savedMessages();
    $("mSaved").replaceChildren(new Option(list.length ? "Saved messages\u2026" : "No saved messages yet", ""), ...list.map((m) => new Option(m.name, m.name)));
    $("mSaved").disabled = !list.length;
    $("mSaved").value = list.some((m) => m.name === choose) ? choose : "";
    $("mForget").hidden = !$("mSaved").value;
  }
  const fill = (text, d) => text.replaceAll("{version}", d.alloy_version).replaceAll("{game}", d.game).slice(0, MAX_MESSAGE);

  function drawCompose() {
    const chosen = targets(), reachable = chosen.filter((d) => d.can_reply);
    const skip = $("mSkip").checked;
    recipients = skip ? reachable.filter((d) => !(d.flake_count > 0)) : reachable;
    const old = chosen.length - reachable.length, written = reachable.length - recipients.length;
    $("mTitle").textContent = recipients.length ? "Message to " + people(recipients.length) : "Send a message";
    $("mWho").textContent = (recipients.length ? "This goes to " + people(recipients.length) + (selected.size ? " (the reports you ticked)." : " (every report shown).")
        : "Nobody is left to send to" + (selected.size ? " among the reports you ticked." : " among the reports shown."))
      + (old ? " " + reportsWord(old) + " came from an Alloy before 2.1, which can\u2019t show messages, so " + (old === 1 ? "it is" : "they are") + " left out." : "")
      + (written ? " " + people(written) + " you\u2019ve already written to " + (written === 1 ? "is" : "are") + " left out." : "")
      + " One message per report: someone who sent three reports sees it three times.";
    const text = $("mText").value.trim();
    $("mLength").textContent = $("mText").value.length + " of " + MAX_MESSAGE;
    $("mKeep").disabled = !text || !$("mName").value.trim();
    $("mPreviewBox").hidden = !text || !recipients.length;
    if (text && recipients.length) {
      $("mPreviewFor").textContent = "How it reads for the first person (" + recipients[0].game + ", Alloy " + recipients[0].alloy_version + "):";
      $("mPreview").textContent = fill(text, recipients[0]);
    }
    $("mSend").disabled = working || !text || !recipients.length;
    if (!$("mSend").classList.contains("sure")) $("mSend").textContent = recipients.length ? "Send to " + people(recipients.length) : "Send";
  }
  const manyBox = boxPicker($("mBox"), $("mText"), { game: () => "", version: () => "", latest: () => settings.latestVersion });
  let resetSend = () => {};
  $("dMessage").onclick = () => {
    $("mResult").textContent = ""; $("mResult").className = "";
    drawSaved(); resetSend();
    $("compose").showModal();
    $("mText").focus();
  };
  for (const id of ["mText", "mName"]) $(id).addEventListener("input", () => { resetSend(); });
  $("mSkip").addEventListener("change", () => { resetSend(); });
  for (const button of document.querySelectorAll("[data-insert]")) {
    button.onclick = () => {
      const box = $("mText"), at = box.selectionStart ?? box.value.length;
      box.setRangeText(button.dataset.insert, at, box.selectionEnd ?? at, "end");
      box.focus(); resetSend();
    };
  }
  $("mSaved").addEventListener("change", () => {
    const found = savedMessages().find((m) => m.name === $("mSaved").value);
    if (found) { $("mText").value = found.text; $("mName").value = found.name; }
    $("mForget").hidden = !found;
    resetSend();
  });
  $("mKeep").onclick = () => {
    const name = $("mName").value.trim(), text = $("mText").value.trim();
    if (!name || !text) return;
    const list = savedMessages().filter((m) => m.name !== name).concat({ name, text }).sort((a, b) => a.name.localeCompare(b.name));
    $("mResult").className = "muted";
    $("mResult").textContent = storeMessages(list) ? "Saved as \u201c" + name + "\u201d in this browser." : "This browser wouldn\u2019t save it (private window?).";
    drawSaved(name);
  };
  $("mForget").onclick = () => {
    const name = $("mSaved").value;
    storeMessages(savedMessages().filter((m) => m.name !== name));
    drawSaved();
  };
  $("mClose").onclick = $("mCancel").onclick = () => $("compose").close();

  resetSend = twoStep($("mSend"), () => "Yes, send to " + people(recipients.length) + " now", async () => {
    const text = $("mText").value.trim(), ids = recipients.map((d) => d.id), skip = $("mSkip").checked;
    if (!text || !ids.length) return;
    let card;
    try { card = manyBox.card(); } catch (e) { $("mResult").className = "error"; $("mResult").textContent = e.message; return; }
    working = true; drawActions();
    $("mResult").className = "muted";
    let sent = 0, done = 0;
    try {
      for (let i = 0; i < ids.length; i += CHUNK) {
        $("mResult").textContent = "Sending\u2026 " + done + " of " + ids.length;
        const answer = await call("/diagnostics/messages", send({ ids: ids.slice(i, i + CHUNK), body: text, skipAnswered: skip, ...(card ? { card } : {}) }));
        sent += answer.sent.length; done = Math.min(i + CHUNK, ids.length);
      }
      const left = ids.length - sent;
      $("mResult").className = "";
      $("mResult").textContent = "Sent to " + people(sent) + "." + (left ? " " + left + " left out: they already had this exact message, or their report was deleted." : "")
        + " They see it under Messages the next time their Alloy checks.";
      $("mText").value = ""; manyBox.reset();
    } catch (e) {
      $("mResult").className = "error";
      $("mResult").textContent = e.message + (sent ? " Sent to " + people(sent) + " before that. Sending again is safe: nobody gets the same message twice." : " Nothing was sent.");
    }
    working = false;
    await loadDiagnostics().catch(fail);
  }, () => drawCompose());

  // MARK: Game reports

  let next = null, listed = [], games = [];
  /** The filters as the server reads them. \`forList\` adds the two that the by-game table ignores. */
  function reportFilters(forList) {
    const params = new URLSearchParams();
    const set = (name, value) => { if (value) params.set(name, value); };
    set("version", $("gVersion").value); set("engine", $("gEngine").value); set("sent", $("gSent").value); set("since", $("gSince").value);
    if ($("gReview").checked) params.set("review", "1");
    if (forList) { set("game", $("search").value.trim()); set("worked", $("worked").value); }
    return params;
  }
  function fillChoices(select, all, rows, none) {
    const chosen = select.value;
    select.replaceChildren();
    const first = el("option", all); first.value = ""; select.append(first);
    for (const r of rows) { const o = el("option", (r.value || none) + " (" + r.count + ")"); o.value = r.value || "none"; select.append(o); }
    select.value = [...select.options].some((o) => o.value === chosen) ? chosen : "";
  }
  async function loadSummary() {
    const body = await call("/summary?" + reportFilters(false));
    games = body.games;
    fillChoices($("gVersion"), "Every Alloy version", body.versions || [], "Before 3.0.3");
    fillChoices($("gEngine"), "Every engine", body.engines || [], "Not said (before 3.0.3)");
    // Who sent it: the two kinds always listed, in the same order, with how many there are of each.
    const sentRows = Object.keys(SENT).map((value) => ({ value, count: ((body.sent || []).find((r) => r.value === value) || {}).count || 0 }));
    fillChoices($("gSent"), "Every sender", sentRows, "");
    for (const o of $("gSent").options) {
      o.textContent = (o.value ? SENT[o.value] : "Every sender") + " ("
        + (o.value ? sentRows.find((r) => r.value === o.value).count : sentRows.reduce((n, r) => n + r.count, 0)) + ")";
    }
    const yes = games.reduce((n, g) => n + g.yes, 0), no = games.reduce((n, g) => n + g.no, 0);
    $("sTotal").textContent = yes + no; $("sGames").textContent = games.length; $("sYes").textContent = yes; $("sNo").textContent = no;
    const filtered = [...reportFilters(false).keys()].length > 0;
    $("gReset").hidden = !filtered && !$("search").value && !$("worked").value;
    $("gNote").textContent = filtered ? "The numbers and the by-game table count only what the filters leave." : "";
    const tbody = $("games"); tbody.replaceChildren();
    for (const g of games) {
      const tr = el("tr"), name = el("td"), button = el("button", g.game, "gamebtn");
      button.type = "button";
      button.onclick = () => { $("search").value = g.game; loadReports(true).catch(fail); $("reportsTitle").scrollIntoView({ behavior: "smooth" }); };
      name.append(button); tr.append(name, el("td", g.yes, "num"), el("td", g.no, "num"), el("td", when(g.latest), "when"));
      tbody.append(tr);
    }
  }
  async function loadReports(reset) {
    if (reset) { next = null; listed = []; $("reports").replaceChildren(); }
    const params = reportFilters(true); params.set("limit", "200");
    if (next) params.set("before", next);
    const body = await call("/reports?" + params);
    next = body.next; listed.push(...body.reports);
    for (const r of body.reports) $("reports").append(reportRow(r));
    $("more").hidden = !next; $("empty").hidden = listed.length > 0;
    const game = $("search").value.trim();
    $("reportsTitle").textContent = game ? "Reports for " + game : "Reports";
    $("gReset").hidden = ![...reportFilters(true).keys()].some((k) => k !== "limit");
  }
  function reportRow(r) {
    const tr = el("tr"), answer = el("td"), act = el("td", null, "nact"), button = el("button", "Delete", "link");
    answer.append(el("span", r.fixed_at ? "Worked after update" : r.worked ? "Worked" : "Didn\\u2019t", "tag " + (r.worked ? "yes" : "no")));
    if (r.fixed_at) answer.title = "The player said it didn\\u2019t work; marked as working on " + when(r.fixed_at);
    if (!r.worked || r.fixed_at) {
      // When the player writes back that an update fixed it, the answer can count as working (and back again).
      const flip = el("button", r.fixed_at ? "Undo" : "Mark worked", "plain"); flip.type = "button";
      flip.title = r.fixed_at ? "Count this as \\u201cdidn\\u2019t work\\u201d again" : "The player said an update fixed it: count this as working";
      flip.onclick = async () => {
        flip.disabled = true;
        try {
          const body = await call("/reports/" + r.id, { method: "PUT", headers: { "content-type": "application/json" }, body: JSON.stringify({ worked: !r.worked }) });
          Object.assign(r, { worked: body.worked, fixed_at: body.fixed_at });
          tr.replaceWith(reportRow(r));
          await loadSummary();
        } catch (e) { flip.disabled = false; fail(e); }
      };
      act.append(flip, " ");
    }
    if (r.chat) {
      // A "no" from Alloy 3.0.3 or later can be answered: it shows under Messages in their Alloy.
      const reply = el("button", r.message_count ? "Open (" + r.message_count + ")" : "Reply", "plain"); reply.type = "button";
      reply.onclick = async () => { await open("inbox"); showConversation("answer", r.chat).catch(fail); };
      act.append(reply, " ");
    }
    button.type = "button"; button.title = "Delete this report";
    twoStep(button, "Really delete?", async () => {
      await call("/reports/" + r.id, { method: "DELETE" });
      tr.remove(); listed = listed.filter((x) => x.id !== r.id);
      await loadSummary();
    });
    act.append(button);
    const sent = el("td"); sent.append(sentTag(r));
    tr.append(el("td", when(r.created_at), "when"), el("td", r.game), answer, sent, el("td", r.alloy_version || "\\u2013", "num"), el("td", r.engine || "\\u2013"),
              el("td", r.review || "", "review"), act);
    return tr;
  }
  function csv() {
    const lines = [["date", "game", "worked", "sent", "alloy", "engine", "review"].join(",")]
      .concat(listed.map((r) => [r.created_at, r.game, r.fixed_at ? "yes, after an update" : r.worked ? "yes" : "no", r.sent_by, r.alloy_version, r.engine, r.review].map(csvCell).join(",")));
    save(new Blob([lines.join("\\r\\n")], { type: "text/csv" }), "alloy-game-reports.csv");
  }
  /** One file with every "didn't work" answer the filters leave, grouped by game: made to be handed on and read. */
  async function downloadNo() {
    const progress = (text) => { $("gProgress").hidden = !text; $("gProgress").textContent = text || ""; };
    $("gNo").disabled = true;
    try {
      const all = [];
      for (let before = null; ;) {
        const params = reportFilters(true); params.set("worked", "0"); params.set("limit", "1000");
        if (before) params.set("before", before);
        progress("Collecting\\u2026 " + all.length + " so far");
        const body = await call("/reports?" + params);
        all.push(...body.reports);
        if (!body.next) break;
        before = body.next;
      }
      if (!all.length) { progress("No \\u201cdidn\\u2019t work\\u201d answers with these filters."); return; }
      const byGame = new Map();
      for (const r of all) { const key = r.game.toLowerCase(); if (!byGame.has(key)) byGame.set(key, []); byGame.get(key).push(r); }
      const groups = [...byGame.values()].sort((a, b) => b.length - a.length || a[0].game.localeCompare(b[0].game));
      const said = [...reportFilters(true).entries()].filter(([k]) => k !== "worked" && k !== "limit").map(([k, v]) => k + " = " + v).join(", ");
      const lines = ["# Alloy: answers that a game didn\\u2019t work well", "",
        all.length + " answers about " + groups.length + " games, downloaded " + today() + "." + (said ? " Filters: " + said + "." : " No filters."),
        "Each line: when (UTC), Alloy version, engine, the answer\\u2019s number, and what the person wrote (if anything).", ""];
      for (const group of groups) {
        lines.push("## " + group[0].game + " (" + group.length + ")", "");
        for (const r of group) {
          lines.push("- " + r.created_at.slice(0, 16).replace("T", " ") + " \\u00b7 Alloy " + (r.alloy_version || "before 3.0.3") + " \\u00b7 " + (r.engine || "engine not said")
            + " \\u00b7 no. " + r.id + (r.chat ? " \\u00b7 can be answered" : ""));
          if (r.review) lines.push(...r.review.split("\\n").map((line) => "  > " + line));
        }
        lines.push("");
      }
      save(new Blob([lines.join("\\n")], { type: "text/markdown" }), "alloy-didnt-work-" + today() + ".md");
      progress("Downloaded " + all.length + " answers in one file.");
    } catch (e) { fail(e); progress(""); }
    $("gNo").disabled = false;
  }
  let filtering;
  const refilter = () => Promise.all([loadSummary(), loadReports(true)]).catch(fail);
  $("search").addEventListener("input", () => { clearTimeout(filtering); filtering = setTimeout(() => loadReports(true).catch(fail), 400); });
  $("worked").addEventListener("change", () => loadReports(true).catch(fail));
  for (const id of ["gVersion", "gEngine", "gSent", "gSince", "gReview"]) $(id).addEventListener("change", refilter);
  $("gReset").onclick = () => { for (const id of ["search", "worked", "gVersion", "gEngine", "gSent", "gSince"]) $(id).value = ""; $("gReview").checked = false; refilter(); };
  $("more").onclick = () => loadReports(false).catch(fail);
  $("csv").onclick = csv;
  $("gNo").onclick = downloadNo;

  // MARK: People using Alloy

  // A number when there is one; otherwise a dash with the reason on hover and below it.
  function unset(b, value, why) {
    b.textContent = value ?? "\u2013";
    b.title = value == null ? why : "";
    b.nextElementSibling.dataset.why = value == null ? why : "";
  }
  async function loadUsage() {
    const u = await call("/usage");
    $("uToday").textContent = u.today; $("uWeek").textContent = u.week; $("uMonth").textContent = u.month; $("uMacs").textContent = u.macs;
    unset($("uEngine"), u.downloads.engine, "GitHub didn\u2019t answer. Add a GITHUB_TOKEN secret to the Worker to fix this.");
    unset($("uSite"), u.downloads.website, "Not set up: add GOATCOUNTER_SITE and GOATCOUNTER_TOKEN to the Worker.");
    const byDay = new Map(u.daily.map((d) => [d.day, d.n])), bars = $("uBars"); bars.replaceChildren();
    const days = [...Array(30)].map((_, i) => new Date(Date.now() - (29 - i) * 86400000).toISOString().slice(0, 10));
    const most = Math.max(1, ...days.map((d) => byDay.get(d) || 0));
    for (const d of days) { const b = el("div"); b.style.height = ((byDay.get(d) || 0) / most * 100) + "%"; b.title = d + ": " + (byDay.get(d) || 0); bars.append(b); }
    $("uFrom").textContent = days[0];
    $("uVersions").textContent = u.versions.length ? "This month: " + u.versions.map((v) => "Alloy " + v.version + " " + v.n).join(" \u00b7 ") : "";
  }

  // MARK: Notice board. What is written here is what flake.co.in shows; the preview reads the text the way the site does.

  const DRAFT = "alloy-admin-notice-being-written";
  let notices = [], editing = null;
  const day = (ms) => new Date(ms).toLocaleDateString(undefined, { dateStyle: "medium" });
  function noticeInline(parent, text) {
    const re = /\\*\\*([^*\\n]+)\\*\\*|\\[([^\\]\\n]+)\\]\\((https:\\/\\/[^\\s)]+)\\)|(https:\\/\\/[^\\s<>"')\\]]*[^\\s<>"')\\].,;:!?])/g;
    let at = 0, m;
    while ((m = re.exec(text))) {
      if (m.index > at) parent.append(text.slice(at, m.index));
      if (m[1]) parent.append(el("strong", m[1]));
      else { const a = el("a", m[2] || (m[3] || m[4]).replace(/^https:\\/\\/(www\\.)?/, "").replace(/\\/$/, "")); a.href = m[3] || m[4]; a.target = "_blank"; a.rel = "noopener noreferrer"; parent.append(a); }
      at = re.lastIndex;
    }
    if (at < text.length) parent.append(text.slice(at));
  }
  function noticeBody(text) {
    const box = el("div", null, "nbody");
    for (const block of text.replace(/\\r/g, "").split(/\\n{2,}/)) {
      const lines = block.split("\\n").map((l) => l.trim()).filter(Boolean);
      if (!lines.length) continue;
      if (lines.every((l) => /^[-\\u2022]\\s+/.test(l))) {
        const ul = el("ul");
        for (const l of lines) noticeInline(ul.appendChild(el("li")), l.replace(/^[-\\u2022]\\s+/, ""));
        box.append(ul);
      } else {
        const p = el("p");
        lines.forEach((l, i) => { if (i) p.append(el("br")); noticeInline(p, l); });
        box.append(p);
      }
    }
    return box;
  }
  const written = () => ({ title: $("nTitle").value, body: $("nText").value, tag: $("nTag").value, pinned: $("nPinned").checked });
  function drawNoticePreview() {
    const n = written(), was = notices.find((x) => x.id === editing);
    const top = el("div", null, "ntop");
    if (n.pinned) top.append(el("span", "Pinned", "pin"));
    if (n.tag.trim()) top.append(el("span", n.tag.trim(), "chip"));
    top.append(el("time", day(was && was.published ? was.created : Date.now())));
    $("nPreview").replaceChildren(top, el("h3", n.title.trim() || "Your title"), noticeBody(n.body.trim() || "Your text shows here as you type."));
    $("nCount").textContent = n.body.length + " / 30000";
  }
  function remember() {
    const n = written();
    try {
      if (n.title || n.body || n.tag) localStorage.setItem(DRAFT, JSON.stringify({ ...n, editing }));
      else localStorage.removeItem(DRAFT);
    } catch { /* private window: the text just isn't kept over a reload */ }
  }
  function fillForm(n, id) {
    editing = id;
    $("nTitle").value = n.title || ""; $("nText").value = n.body || ""; $("nTag").value = n.tag || ""; $("nPinned").checked = n.pinned === true;
    const was = notices.find((x) => x.id === id);
    $("nHead").textContent = was ? "Editing: " + was.title : "New notice";
    $("nCancel").hidden = !was;
    $("nPublish").textContent = was && was.published ? "Save changes" : "Put it up";
    $("nDraft").textContent = was && was.published ? "Take it down (keep as a draft)" : was ? "Save the draft" : "Save as a draft";
    $("nError").textContent = "";
    drawNoticePreview(); drawNotices();
  }
  function clearForm() { fillForm({}, null); try { localStorage.removeItem(DRAFT); } catch { /* nothing kept */ } }
  async function saveNotice(published) {
    const n = { ...written(), published };
    $("nError").textContent = !n.title.trim() ? "Give the notice a title." : !n.body.trim() ? "Write the notice's text." : "";
    if ($("nError").textContent) return;
    for (const b of [$("nPublish"), $("nDraft")]) b.disabled = true;
    try {
      await call(editing ? "/notices/" + editing : "/notices", { ...send(n), method: editing ? "PUT" : "POST" });
      clearForm();
      await loadNotices();
    } catch (e) { $("nError").textContent = e && e.message ? e.message : String(e); }   // what was typed stays in the form
    for (const b of [$("nPublish"), $("nDraft")]) b.disabled = false;
  }
  function drawNotices() {
    const order = [...notices].sort((a, b) => (b.published && b.pinned ? 1 : 0) - (a.published && a.pinned ? 1 : 0) || b.created - a.created || b.id - a.id);
    $("nRows").replaceChildren(...order.map((n) => {
      const tr = el("tr"); if (n.id === editing) tr.className = "on";
      const what = el("td", null, "review"); what.append(el("b", n.title), el("div", n.body.replace(/\\s+/g, " ").slice(0, 150) + (n.body.length > 150 ? "\\u2026" : ""), "muted small"));
      const where = el("td"); where.style.whiteSpace = "nowrap";
      where.append(el("span", n.published ? "On the site" : "Draft", "tag " + (n.published ? "yes" : "noreply")));
      if (n.pinned) where.append(" ", el("span", "Pinned", "tag new"));
      const date = el("td", day(n.created) + (n.updated - n.created > 60000 ? ", edited " + day(n.updated) : ""), "when");
      const act = el("td", null, "nact");
      const edit = el("button", "Edit", "plain"); edit.type = "button";
      edit.onclick = () => { fillForm(n, n.id); remember(); $("nTitle").focus(); $("nHead").scrollIntoView({ block: "center" }); };
      const flip = el("button", n.published ? "Take down" : "Put it up", "plain"); flip.type = "button";
      flip.onclick = async () => {
        flip.disabled = true;
        try { await call("/notices/" + n.id, { ...send({ title: n.title, body: n.body, tag: n.tag, pinned: n.pinned, published: !n.published }), method: "PUT" }); await loadNotices(); }
        catch (e) { fail(e); flip.disabled = false; }
      };
      const remove = el("button", "Remove", "link danger"); remove.type = "button";
      twoStep(remove, "Really remove? It can\\u2019t be undone", async () => {
        await call("/notices/" + n.id, { method: "DELETE" });
        if (editing === n.id) clearForm();
        await loadNotices();
      });
      act.append(edit, " ", flip, " ", remove);
      tr.append(what, el("td", n.tag || "\\u2013"), where, el("td", n.published || n.views ? String(n.views || 0) : "\\u2013", "num"), date, act);
      return tr;
    }));
    $("nTable").hidden = !notices.length; $("nEmpty").hidden = notices.length > 0;
  }
  let noticeRestored = false;
  async function loadNotices() {
    notices = (await call("/notices/all")).notices;
    if (editing && !notices.some((n) => n.id === editing)) editing = null;
    if (!noticeRestored) {     // what was being written when the page was closed or reloaded
      noticeRestored = true;
      try {
        const kept = JSON.parse(localStorage.getItem(DRAFT) || "null");
        if (kept && typeof kept === "object") fillForm(kept, notices.some((n) => n.id === kept.editing) ? kept.editing : null);
      } catch { /* nothing kept */ }
    }
    drawNotices(); drawNoticePreview();
  }
  for (const id of ["nTitle", "nText", "nTag", "nPinned"]) $(id).addEventListener("input", () => { drawNoticePreview(); remember(); });
  $("nPublish").onclick = () => saveNotice(true);
  $("nDraft").onclick = () => saveNotice(false);
  $("nCancel").onclick = clearForm;
  drawNoticePreview();

  // MARK: People to tell when donations open. The addresses left on the site's Support us page.

  let supporters = [];
  const addresses = (n) => n + (n === 1 ? " address" : " addresses");
  function drawSupporters() {
    $("pTotal").textContent = supporters.length;
    $("pTotalWord").textContent = supporters.length === 1 ? "person" : "people";
    $("pCopy").disabled = $("pSave").disabled = !supporters.length;
    $("pRows").replaceChildren(...supporters.map((s) => {
      const tr = el("tr"), act = el("td", null, "nact"), remove = el("button", "Remove", "link danger");
      remove.type = "button"; remove.title = "Take " + s.email + " off the list";
      twoStep(remove, "Really remove? It can\u2019t be undone", async () => {
        await call("/supporters", { ...send({ email: s.email }), method: "DELETE" });
        $("pNote").textContent = "Removed " + s.email + ".";
        await loadSupporters();
      });
      act.append(remove);
      tr.append(el("td", s.email, "review"), el("td", when(s.created), "when"), act);
      return tr;
    }));
    $("pTable").hidden = !supporters.length; $("pEmpty").hidden = supporters.length > 0;
  }
  async function loadSupporters() {
    supporters = (await call("/supporters")).supporters;
    drawSupporters();
  }
  $("pCopy").onclick = () => navigator.clipboard.writeText(supporters.map((s) => s.email).join(", "))
    .then(() => { $("pNote").textContent = "Copied " + addresses(supporters.length) + ". Paste them into Bcc."; },
          () => { $("pNote").textContent = "This browser wouldn\u2019t copy them. Use Download instead."; });
  $("pSave").onclick = () => {
    save(new Blob([supporters.map((s) => s.email + "\\n").join("")], { type: "text/plain" }), "alloy-supporters-" + today() + ".txt");
    $("pNote").textContent = "Downloaded " + addresses(supporters.length) + ", one on each line. Look in your browser\u2019s downloads.";
  };

  // MARK: Sections. Each loads when it is first opened, so opening the page costs two requests, not six.

  // MARK: Messages: every conversation, in one place
  //
  // Three kinds: a diagnostics report someone can be answered on, an answer that a game didn't work (3.0.3 and
  // later), and a message someone wrote to Flake from Alloy. All show under Messages in that person's Alloy.
  let conversations = [], showing = "waiting", openConv = null, settings = { latestVersion: "" };
  const KIND = { report: "Diagnostics", answer: "Didn\\u2019t work", direct: "Direct message" };
  const convKey = (c) => (c.kind === "report" ? "r" : "c") + c.id;
  const ago = (iso) => {
    const s = (Date.now() - new Date(iso).getTime()) / 1000;
    return !(s >= 0) ? "" : s < 60 ? "now" : s < 3600 ? Math.floor(s / 60) + " min" : s < 86400 ? Math.floor(s / 3600) + " h" : Math.floor(s / 86400) + " d";
  };
  async function loadInbox() {
    conversations = (await call("/inbox")).conversations;
    drawInbox();
    // A conversation open here whose count changed has something new: show it.
    const row = openConv && conversations.find((c) => convKey(c) === openConv.key);
    if (row && row.message_count !== openConv.count) await showConversation(row.kind, row.id, true);
  }
  function drawInbox() {
    const waiting = conversations.filter((c) => c.waiting).length;
    $("inboxCount").hidden = !waiting; $("inboxCount").textContent = waiting;
    document.title = (waiting ? "(" + waiting + ") " : "") + "Alloy admin";
    const q = $("iq").value.trim().toLowerCase();
    const list = conversations.filter((c) => (showing === "all" || (showing === "waiting" ? c.waiting : c.kind === "direct"))
      && (!q || [c.game, c.last_body, c.said].some((s) => String(s || "").toLowerCase().includes(q))));
    $("convs").replaceChildren(...list.map((c) => {
      const b = el("button", null, "conv" + (c.waiting ? " waiting" : "") + (openConv && openConv.key === convKey(c) ? " on" : "")); b.type = "button";
      b.append(el("i"), el("b", c.game || "No game in particular"), el("time", ago(c.last_at)),
               el("span", (c.last_from === "flake" ? (c.last_auto ? "Automatic: " : "You: ") : "") + String(c.last_body || "").replace(/\\s+/g, " ")),
               el("u", KIND[c.kind] + (c.alloy_version ? " \\u00b7 Alloy " + c.alloy_version : "")));
      b.onclick = () => showConversation(c.kind, c.id).catch(fail);
      return b;
    }));
    if (!list.length) $("convs").append(el("p", showing === "waiting" ? "Nobody is waiting for an answer." : "No conversations yet.", "blank"));
  }
  for (const button of document.querySelectorAll(".seg button")) {
    button.onclick = () => { showing = button.dataset.show; for (const b of document.querySelectorAll(".seg button")) b.setAttribute("aria-pressed", String(b === button)); drawInbox(); };
  }
  $("iq").addEventListener("input", drawInbox);

  const talkBox = boxPicker($("talkBox"), $("talkText"), { game: () => (openConv && openConv.game) || "", version: () => (openConv && openConv.version) || "", latest: () => settings.latestVersion });
  async function showConversation(kind, id, quiet) {
    $("error").textContent = "";
    const report = kind === "report";
    const full = await call(report ? "/diagnostics/" + id : "/chats/" + id);
    const key = (report ? "r" : "c") + id, same = openConv && openConv.key === key;
    openConv = { key, kind: report ? "report" : full.kind, id, game: full.game || "", version: full.alloy_version || "", count: (full.messages || []).length, canReply: report ? full.can_reply : true };
    $("talkBlank").hidden = true; for (const part of ["talkHead", "talk", "talkWrite"]) $(part).hidden = false;
    $("talkTitle").textContent = full.game || "No game in particular";
    $("talkKind").textContent = report ? "Diagnostics report " + id : KIND[full.kind] || "Conversation";
    $("talkMeta").textContent = (full.alloy_version ? "Alloy " + full.alloy_version + " \\u00b7 " : "") + "started " + when(full.created_at);
    $("talkReport").hidden = !report; $("talkDelete").hidden = report;
    const opening = report ? (full.note ? { label: "With the report \\u00b7 " + when(full.created_at), text: full.note } : null)
      : full.kind === "answer" ? { label: "Answered that it didn\\u2019t work well \\u00b7 " + when(full.answered_at || full.created_at), text: full.review || "(nothing written)" } : null;
    drawMessages($("talk"), full.messages || [], opening, (n) => view(n).catch(fail));
    $("talkWrite").hidden = !openConv.canReply;
    if (!same) { $("talkText").value = ""; $("talkError").textContent = ""; talkBox.reset(); resetTalkDelete(); } else talkBox.redraw();
    if (!quiet || !same) drawInbox();
  }
  $("talkReport").onclick = () => { if (openConv && openConv.kind === "report") view(openConv.id).catch(fail); };
  const resetTalkDelete = twoStep($("talkDelete"), "Really delete? They lose it too", async () => {
    if (!openConv || openConv.kind === "report") return;
    await call("/chats/" + openConv.id, { method: "DELETE" });
    openConv = null;
    $("talkBlank").hidden = false; for (const part of ["talkHead", "talk", "talkWrite"]) $(part).hidden = true;
    await loadInbox();
  });
  $("talkSend").onclick = async () => {
    if (!openConv) return;
    $("talkError").textContent = "";
    let card, body;
    try { card = talkBox.card(); body = talkBox.body(); } catch (e) { $("talkError").textContent = e.message; return; }
    if (!body) return;
    $("talkSend").disabled = true;
    try {
      await call((openConv.kind === "report" ? "/diagnostics/" : "/chats/") + openConv.id + "/messages", send(card ? { body, card } : { body }));
      $("talkText").value = ""; talkBox.reset();
      // One request, not three: the list's row is brought up to date here, and the next minute's check confirms it.
      const row = conversations.find((c) => convKey(c) === openConv.key);
      if (row) { row.waiting = false; row.last_from = "flake"; row.last_auto = false; row.last_body = body; row.last_at = new Date().toISOString(); row.message_count += 1; }
      await showConversation(openConv.kind, openConv.id);
    } catch (e) { $("talkError").textContent = e.message; }
    $("talkSend").disabled = false;
  };
  $("talkText").addEventListener("keydown", (event) => { if (event.key === "Enter" && (event.metaKey || event.ctrlKey)) $("talkSend").click(); });
  // New messages by themselves: once a minute while this tab is the one looked at (two requests at most, well under
  // Cloudflare's limit), and not while a dialog is open.
  setInterval(() => {
    if (current !== "inbox" || document.hidden || document.querySelector("dialog[open]") || loading.has("inbox")) return;
    loadInbox().catch(() => {});
  }, 60000);

  // MARK: Settings

  function drawSettingsPreview() {
    const latest = $("sLatest").value.trim() || "3.0.3";
    const text = ($("sText").value.trim() || settings.defaultAutoReplyText || "").replaceAll("{version}", "3.0.2").replaceAll("{latest}", latest).replaceAll("{game}", "Example Game");
    drawMessages($("sPreview"), [{ from: "flake", auto: true, body: text, createdAt: new Date().toISOString(), card: { type: "update", version: latest } }]);
    $("sSaved").textContent = "";
  }
  async function loadSettings() {
    settings = (await call("/settings")).settings;
    $("sLatest").value = settings.latestVersion; $("sAuto").checked = settings.autoReply; $("sText").value = settings.autoReplyText;
    $("sText").placeholder = settings.defaultAutoReplyText || "";
    drawSettingsPreview();
  }
  for (const id of ["sLatest", "sText"]) $(id).addEventListener("input", drawSettingsPreview);
  $("sSave").onclick = async () => {
    $("sError").textContent = ""; $("sSave").disabled = true;
    try {
      if ($("sAuto").checked && !$("sLatest").value.trim()) throw new Error("Say which version is the newest first: the reply goes only to older ones.");
      settings = (await call("/settings", { ...send({ latestVersion: $("sLatest").value.trim(), autoReply: $("sAuto").checked, autoReplyText: $("sText").value }), method: "PUT" })).settings;
      $("sSaved").textContent = "Saved. " + (settings.autoReply ? "Reports from an Alloy older than " + settings.latestVersion + " are answered by themselves." : "The automatic reply is off.");
    } catch (e) { $("sError").textContent = e.message; }
    $("sSave").disabled = false;
  };

  // MARK: Removing personal details from stored reports (asks once more first; see the card's text)

  twoStep($("pRun"), "Sure? Click again to start", async () => {
    $("pError").textContent = "";
    const counts = { diagnostics: { scanned: 0, changed: 0 }, reports: { scanned: 0, changed: 0 } };
    const words = () => "Diagnostics: " + counts.diagnostics.changed + " of " + counts.diagnostics.scanned + " changed. Game reports: " +
      counts.reports.changed + " of " + counts.reports.scanned + " changed.";
    try {
      for (const table of ["diagnostics", "reports"]) {
        let after = 0;
        for (;;) {
          const r = await call("/privacy/redact", send({ table, after }));
          counts[table].scanned += r.scanned; counts[table].changed += r.changed; after = r.next;
          $("pStatus").textContent = "Working\\u2026 " + words();
          if (r.done) break;
        }
      }
      $("pStatus").textContent = "Done. " + words();
    } catch (e) {
      $("pStatus").textContent = "Stopped. " + words();
      $("pError").textContent = e.message + " No report was lost; click the button again to carry on.";
    }
  });

  const loaders = { inbox: () => Promise.all([loadInbox(), settings.defaultAutoReplyText ? null : loadSettings().catch(() => {})]), settings: loadSettings, diag: loadDiagnostics, games: () => Promise.all([loadSummary(), loadReports(true)]), usage: loadUsage, notices: loadNotices,
                    supporters: loadSupporters };
  const loaded = new Set(), loading = new Set();
  let current = "inbox";
  async function open(tab, again = false) {
    current = tab;
    for (const button of document.querySelectorAll(".tabs button")) button.setAttribute("aria-selected", String(button.dataset.tab === tab));
    for (const name of Object.keys(loaders)) $("tab-" + name).hidden = name !== tab;
    if ((loaded.has(tab) && !again) || loading.has(tab)) return;
    $("error").textContent = "";
    loading.add(tab);
    try { await loaders[tab](); loaded.add(tab); } catch (e) { fail(e); }
    loading.delete(tab);
  }
  for (const button of document.querySelectorAll(".tabs button")) button.onclick = () => open(button.dataset.tab);
  const underHeader = () => document.documentElement.style.setProperty("--top", document.querySelector(".top").offsetHeight + "px");
  addEventListener("resize", underHeader); underHeader();
  $("refresh").onclick = () => { loaded.clear(); open(current, true); };
  open("inbox");
})();
</script>
</body>
</html>`;
// ADMIN_HTML:end
