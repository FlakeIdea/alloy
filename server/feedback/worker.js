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
  if (path === "/api/feedback/summary" && method === "GET") return authorized(request, env, () => summary(env));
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
  if (reply && method === "POST") return authorized(request, env, () => flakeMessage(Number(reply[1]), request, env));
  const diag = path.match(/^\/api\/feedback\/diagnostics\/(\d{1,15})$/);
  if (diag && method === "GET") return authorized(request, env, () => oneDiagnostics(Number(diag[1]), env));
  if (diag && method === "DELETE") return authorized(request, env, () => removeDiagnostics(Number(diag[1]), env));
  const one = path.match(/^\/api\/feedback\/reports\/(\d{1,15})$/);
  if (one && method === "DELETE") return authorized(request, env, () => removeReport(Number(one[1]), env));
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
  if ((await countIntake(env, { answers: 1 })).answers > DAILY_LIMITS.answers) return json({ error: FULL }, 429);
  await env.DB.prepare("INSERT INTO reports (created_at, game, worked, review) VALUES (?1, ?2, ?3, ?4)")
    .bind(new Date().toISOString(), report.game, report.worked ? 1 : 0, report.review)
    .run();
  return json({ ok: true }, 201);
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

async function receiveDiagnostics(request, env) {
  const { body, long, response } = await readJSON(request, MAX_DIAGNOSTICS + 10_000, MAX_ADVANCED_REQUEST);
  if (response) return response;
  if (long && body.advanced !== true) return json({ error: "too large" }, 413);
  const { report, error } = validateDiagnostics(body);
  if (error) return json({ error }, 400);
  if (report.advanced && new TextEncoder().encode(report.body).length > MAX_ADVANCED_BYTES) return json({ error: "too large" }, 413);
  const today = await countIntake(env, { reports: 1, bytes: report.body.length + report.note.length, emails: env.SUPPORT_EMAIL ? 1 : 0 });
  if (today.reports > DAILY_LIMITS.reports || today.bytes > DAILY_LIMITS.bytes) return json({ error: FULL }, 429);
  const key = typeof body.replyKey === "string" && REPLY_KEY.test(body.replyKey) ? body.replyKey : null;
  const created = new Date().toISOString();
  // Only an advanced report needs the newer column, so an ordinary one is stored by the statement it always was.
  const flagged = report.advanced && await ensureColumn(env, ...ADVANCED_COLUMN);
  const result = await env.DB.prepare(
    `INSERT INTO diagnostics (created_at, game, alloy_version, note, body, emailed${flagged ? ", advanced" : ""}) ` +
    `VALUES (?1, ?2, ?3, ?4, ?5, 0${flagged ? ", 1" : ""})`)
    .bind(created, report.game, report.alloyVersion, report.note, report.body).run();
  let id = result.meta && result.meta.last_row_id;
  if (!id) id = (await env.DB.prepare("SELECT MAX(id) AS id FROM diagnostics").all()).results[0].id;
  if (key) {
    await env.DB.prepare("INSERT INTO threads (diagnostic_id, key_hash, created_at) VALUES (?1, ?2, ?3)")
      .bind(id, await sha256(key), created).run();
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
  return json({ ok: true, id, emailed, replies: Boolean(key), ...(report.advanced ? { advanced: true } : {}) }, 201);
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
  const before = Number(url.searchParams.get("before"));
  const limit = Math.min(Math.max(Math.floor(Number(url.searchParams.get("limit"))) || 500, 1), 1000);
  const advanced = (await ensureColumn(env, ...ADVANCED_COLUMN)) ? "d.advanced" : "0";
  const { results } = await env.DB.prepare(
    `SELECT d.id, d.created_at, d.game, d.alloy_version, d.note, d.emailed, length(d.body) AS size, ${advanced} AS advanced, ` +
    "(t.diagnostic_id IS NOT NULL) AS can_reply, " +
    "(SELECT COUNT(*) FROM messages m WHERE m.diagnostic_id = d.id) AS message_count, " +
    "(SELECT COUNT(*) FROM messages m WHERE m.diagnostic_id = d.id AND m.sender = 'flake') AS flake_count, " +
    "(SELECT m.sender FROM messages m WHERE m.diagnostic_id = d.id ORDER BY m.id DESC LIMIT 1) AS last_from " +
    "FROM diagnostics d LEFT JOIN threads t ON t.diagnostic_id = d.id WHERE d.id < ?1 ORDER BY d.id DESC LIMIT " + limit)
    .bind(Number.isInteger(before) && before > 0 ? before : Number.MAX_SAFE_INTEGER).all();
  return json({ diagnostics: results.map((d) => ({ ...d, advanced: Boolean(d.advanced), can_reply: Boolean(d.can_reply) })),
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
  const messages = (await env.DB.prepare(
    "SELECT id, diagnostic_id, sender, body, created_at FROM messages " +
    "WHERE diagnostic_id IN (SELECT value FROM json_each(?1)) ORDER BY id").bind(list).all()).results;
  const byId = new Map(found.map((d) => [d.id, { ...d, advanced: Boolean(d.advanced), can_reply: Boolean(d.can_reply), messages: [] }]));
  for (const m of messages) {
    const report = byId.get(m.diagnostic_id);
    if (report) report.messages.push({ id: m.id, from: m.sender, body: m.body, createdAt: m.created_at });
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
  const filled = `substr(replace(replace(?2, '{version}', d.alloy_version), '{game}', d.game), 1, ${MAX_MESSAGE})`;
  const { results } = await env.DB.prepare(
    "INSERT INTO messages (diagnostic_id, sender, body, created_at) " +
    `SELECT d.id, 'flake', ${filled}, ?3 FROM diagnostics d JOIN threads t ON t.diagnostic_id = d.id ` +
    "WHERE d.id IN (SELECT value FROM json_each(?1)) " +
    `AND NOT EXISTS (SELECT 1 FROM messages m WHERE m.diagnostic_id = d.id AND m.sender = 'flake' AND m.body = ${filled}) ` +
    (body.skipAnswered === true
      ? "AND NOT EXISTS (SELECT 1 FROM messages m WHERE m.diagnostic_id = d.id AND m.sender = 'flake') " : "") +
    "RETURNING diagnostic_id").bind(JSON.stringify(ids), text, new Date().toISOString()).all();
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
const REPLY_KEY = /^[A-Za-z0-9_-]{32,64}$/;
const MAX_PLAYER_MESSAGES = 30;   // per conversation, so one key can't fill the database
const MAX_THREADS_PER_CHECK = 50;

async function sha256(text) {
  const digest = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(text));
  return [...new Uint8Array(digest)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

function cleanMessage(value) {
  return typeof value === "string"
    ? value.replace(/[\u0000-\u0008\u000B\u000C\u000E-\u001F\u007F]/g, "").trim().slice(0, MAX_MESSAGE) : "";
}

async function conversation(env, id) {
  const { results } = await env.DB.prepare(
    "SELECT id, sender, body, created_at FROM messages WHERE diagnostic_id = ?1 ORDER BY id").bind(id).all();
  return results.map((m) => ({ id: m.id, from: m.sender, body: m.body, createdAt: m.created_at }));
}

/** True when `key` is the one Alloy sent with report `id`. */
async function keyOpens(env, id, key) {
  if (!Number.isInteger(id) || id < 1 || typeof key !== "string" || !REPLY_KEY.test(key)) return false;
  const { results } = await env.DB.prepare("SELECT key_hash FROM threads WHERE diagnostic_id = ?1").bind(id).all();
  return results.length > 0 && results[0].key_hash === await sha256(key);
}

async function checkReplies(request, env) {
  const { body, response } = await readJSON(request, 20_000);
  if (response) return response;
  if (!Array.isArray(body.threads)) return json({ error: "threads is required" }, 400);
  const threads = [], closed = [];
  for (const t of body.threads.slice(0, MAX_THREADS_PER_CHECK)) {
    const id = t && t.id;
    if (await keyOpens(env, id, t && t.key)) threads.push({ id, messages: await conversation(env, id) });
    else if (Number.isInteger(id)) closed.push(id);   // deleted, or not this key: Alloy stops asking
  }
  return json({ threads, closed });
}

async function playerMessage(request, env) {
  const { body, response } = await readJSON(request, MAX_MESSAGE * 6 + 1000);
  if (response) return response;
  if (!(await keyOpens(env, body.id, body.key))) return json({ error: "no such conversation" }, 404);
  const text = cleanMessage(body.body);
  if (!text) return json({ error: "body is required" }, 400);
  const { results } = await env.DB.prepare(
    "SELECT COUNT(*) AS n FROM messages WHERE diagnostic_id = ?1 AND sender = 'player'").bind(body.id).all();
  if (results[0].n >= MAX_PLAYER_MESSAGES) return json({ error: "this conversation is full; email support instead" }, 429);
  return addMessage(env, body.id, "player", text);
}

async function flakeMessage(id, request, env) {
  const { body, response } = await readJSON(request, MAX_MESSAGE * 6 + 1000);
  if (response) return response;
  const text = cleanMessage(body.body);
  if (!text) return json({ error: "write a reply first" }, 400);
  const { results } = await env.DB.prepare("SELECT diagnostic_id FROM threads WHERE diagnostic_id = ?1").bind(id).all();
  if (!results.length) {
    return json({ error: "This report came from an Alloy without replies (before 2.1), so it can't be answered in Alloy." }, 409);
  }
  return addMessage(env, id, "flake", text);
}

async function addMessage(env, id, sender, text) {
  const created = new Date().toISOString();
  const result = await env.DB.prepare(
    "INSERT INTO messages (diagnostic_id, sender, body, created_at) VALUES (?1, ?2, ?3, ?4)").bind(id, sender, text, created).run();
  return json({ ok: true, message: { id: result.meta && result.meta.last_row_id, from: sender, body: text, createdAt: created } }, 201);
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
  const { results } = await env.DB.prepare(
    `SELECT id, title, body, tag, pinned, created, updated FROM notices WHERE published = 1
      ORDER BY pinned DESC, created DESC, id DESC LIMIT ${NOTICES_SHOWN}`).all();
  // A minute in the browser and at Cloudflare: the board is read by every visitor, and a notice may take that long.
  return json({ notices: results.map((row) => ({ ...row, pinned: row.pinned === 1 })) }, 200,
              { "Cache-Control": "public, max-age=60" });
}

async function allNotices(env) {
  await noticesTable(env);
  const { results } = await env.DB.prepare(
    "SELECT id, title, body, tag, pinned, published, created, updated FROM notices ORDER BY created DESC, id DESC").all();
  return json({ notices: results.map(noticeOut) });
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

async function listReports(url, env) {
  const where = [], values = [];
  const game = (url.searchParams.get("game") || "").trim();
  if (game) { where.push(`instr(lower(game), lower(?${values.length + 1})) > 0`); values.push(game); }
  const worked = url.searchParams.get("worked");
  if (worked === "0" || worked === "1") { where.push(`worked = ?${values.length + 1}`); values.push(Number(worked)); }
  const before = Number(url.searchParams.get("before"));
  if (Number.isInteger(before) && before > 0) { where.push(`id < ?${values.length + 1}`); values.push(before); }
  const limit = Math.min(Math.max(Number(url.searchParams.get("limit")) || 200, 1), 1000);
  const sql = "SELECT id, created_at, game, worked, review FROM reports"
    + (where.length ? " WHERE " + where.join(" AND ") : "") + ` ORDER BY id DESC LIMIT ${limit}`;
  const { results } = await env.DB.prepare(sql).bind(...values).all();
  const reports = results.map((r) => ({ ...r, worked: r.worked === 1 }));
  return json({ reports, next: reports.length === limit ? reports[reports.length - 1].id : null });
}

async function summary(env) {
  const { results } = await env.DB.prepare(
    `SELECT game, SUM(worked) AS yes, COUNT(*) - SUM(worked) AS no, MAX(created_at) AS latest
       FROM reports GROUP BY game COLLATE NOCASE ORDER BY no DESC, latest DESC LIMIT 2000`).all();
  return json({ games: results });
}

async function removeReport(id, env) {
  const result = await env.DB.prepare("DELETE FROM reports WHERE id = ?1").bind(id).run();
  return (result.meta && result.meta.changes) ? json({ ok: true }) : json({ error: "no such report" }, 404);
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
        "default-src 'none'; script-src 'unsafe-inline'; style-src 'unsafe-inline'; connect-src 'self'; " +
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
  :root { --bg: #f7f7f8; --card: #fff; --text: #1d1d1f; --muted: #6e6e73; --line: #e3e3e6; --accent: #3a6df0;
          --yes: #1f8a4c; --no: #c23b32; --wait: #b25e00; --chip: #eef0f4; --pick: #eef3ff; color-scheme: light; }
  @media (prefers-color-scheme: dark) {
    :root { --bg: #151517; --card: #1e1e21; --text: #f2f2f4; --muted: #9d9da3; --line: #2e2e33; --accent: #7a9cff;
            --yes: #4cc47f; --no: #ff7a70; --wait: #ffb454; --chip: #2a2a2f; --pick: #232a3d; color-scheme: dark; }
  }
  * { box-sizing: border-box; }
  body { margin: 0; background: var(--bg); color: var(--text); font: 15px/1.45 -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif; }
  .top { position: sticky; top: 0; z-index: 5; background: var(--bg); border-bottom: 1px solid var(--line); }
  .top .bar, main { max-width: 1180px; margin: 0 auto; padding: 0 16px; }
  .top .bar { display: flex; align-items: center; gap: 14px; flex-wrap: wrap; padding-top: 10px; padding-bottom: 10px; }
  main { padding-top: 18px; padding-bottom: 64px; }
  h1 { font-size: 18px; margin: 0; }
  h2 { font-size: 17px; margin: 28px 0 10px; }
  p.lead { color: var(--muted); margin: 0 0 14px; max-width: 78ch; }
  .tabs { display: flex; gap: 4px; background: var(--chip); border-radius: 10px; padding: 3px; }
  .tabs button { background: none; color: var(--muted); padding: 5px 12px; border-radius: 8px; }
  .tabs button[aria-selected=true] { background: var(--card); color: var(--text); box-shadow: 0 0 0 1px var(--line); }
  .grow { flex: 1 1 0; }
  .card { background: var(--card); border: 1px solid var(--line); border-radius: 12px; padding: 16px; }
  .row { display: flex; gap: 10px; flex-wrap: wrap; align-items: center; }
  input, select, button, textarea { font: inherit; color: inherit; }
  input, select, textarea { background: var(--card); border: 1px solid var(--line); border-radius: 8px; padding: 7px 10px; min-width: 0; }
  input[type=search] { flex: 1 1 240px; }
  input[type=checkbox] { width: 16px; height: 16px; padding: 0; accent-color: var(--accent); vertical-align: -2px; }
  button { background: var(--accent); color: #fff; border: 0; border-radius: 8px; padding: 7px 14px; cursor: pointer; }
  button:disabled { opacity: .45; cursor: default; }
  button.plain { background: var(--chip); color: var(--text); }
  button.link { background: none; color: var(--muted); padding: 2px 6px; }
  button.link:hover, button.danger { color: var(--no); }
  button.sure { background: var(--no); color: #fff; }
  :focus-visible { outline: 2px solid var(--accent); outline-offset: 2px; }
  .stats { display: grid; grid-template-columns: repeat(auto-fit, minmax(150px, 1fr)); gap: 10px; margin: 4px 0 14px; }
  .stat { text-align: left; color: var(--text); }
  .stat b { display: block; font-size: 26px; font-variant-numeric: tabular-nums; }
  .stat span { color: var(--muted); font-size: 13px; }
  .stat span[data-why]:not([data-why=""])::after { content: attr(data-why); display: block; margin-top: 4px; font-size: 12px; opacity: .8; }
  button.stat { cursor: pointer; }
  button.stat.on { border-color: var(--accent); box-shadow: 0 0 0 1px var(--accent); }
  .actions { position: sticky; top: var(--top, 56px); z-index: 4; display: flex; gap: 10px; flex-wrap: wrap; align-items: center; margin: 12px 0 10px; padding: 10px 14px; }
  @media (max-width: 700px) { .top { position: static; } .actions { top: 0; } }
  .check { display: inline-flex; gap: 8px; align-items: center; cursor: pointer; }
  table { width: 100%; border-collapse: collapse; }
  th, td { text-align: left; padding: 9px 8px; border-bottom: 1px solid var(--line); vertical-align: top; }
  th { color: var(--muted); font-weight: 600; font-size: 13px; }
  tr.on td { background: var(--pick); }
  td.pick, th.pick { width: 30px; padding-right: 0; }
  td.num { font-variant-numeric: tabular-nums; white-space: nowrap; }
  td.when { color: var(--muted); white-space: nowrap; font-size: 13px; }
  td.review { white-space: pre-wrap; overflow-wrap: anywhere; }
  td.clamp > div { display: -webkit-box; -webkit-line-clamp: 3; -webkit-box-orient: vertical; overflow: hidden; }
  .tag { display: inline-block; border-radius: 99px; padding: 1px 9px; font-size: 13px; font-weight: 600; white-space: nowrap; }
  .tag.yes, .tag.answered { color: var(--yes); background: color-mix(in srgb, var(--yes) 14%, transparent); }
  .tag.no { color: var(--no); background: color-mix(in srgb, var(--no) 14%, transparent); }
  .tag.waiting { color: var(--wait); background: color-mix(in srgb, var(--wait) 16%, transparent); }
  .tag.new, .tag.adv { color: var(--accent); background: color-mix(in srgb, var(--accent) 14%, transparent); }
  .gamebtn + .tag { margin-left: 8px; }
  .tag.noreply { color: var(--muted); background: var(--chip); }
  .gamebtn { background: none; color: var(--accent); padding: 0; text-align: left; }
  .scroll { overflow-x: auto; padding: 4px 8px; }
  .muted { color: var(--muted); }
  .small { font-size: 13px; }
  .error { color: var(--no); margin: 0 0 12px; }
  .error:empty { display: none; }
  [hidden] { display: none !important; }
  .bars { display: flex; align-items: flex-end; gap: 3px; height: 90px; margin-top: 12px; }
  .bars div { flex: 1; background: var(--accent); border-radius: 3px 3px 0 0; min-height: 2px; opacity: .85; }
  .axis { display: flex; justify-content: space-between; color: var(--muted); font-size: 12px; margin-top: 4px; }
  dialog { max-width: min(960px, 94vw); width: 100%; border: 1px solid var(--line); border-radius: 12px; background: var(--card); color: var(--text); padding: 0; }
  dialog::backdrop { background: rgba(0, 0, 0, .45); }
  dialog header { display: flex; justify-content: space-between; align-items: center; padding: 12px 16px; border-bottom: 1px solid var(--line); gap: 12px; }
  dialog .body { padding: 14px 16px; display: grid; gap: 12px; }
  .thread { padding: 12px 16px; border-top: 1px solid var(--line); display: grid; gap: 8px; }
  .msg { padding: 8px 12px; border-radius: 10px; max-width: 80%; white-space: pre-wrap; overflow-wrap: anywhere; }
  .msg small { display: block; color: var(--muted); font-size: 11px; margin-bottom: 2px; }
  .msg.flake { justify-self: end; background: color-mix(in srgb, var(--accent) 16%, transparent); }
  .msg.player { justify-self: start; background: var(--chip); }
  textarea { width: 100%; min-height: 90px; resize: vertical; }
  #mText { min-height: 170px; }
  .preview { background: var(--bg); border: 1px solid var(--line); border-radius: 8px; padding: 10px 12px; white-space: pre-wrap; overflow-wrap: anywhere; max-height: 180px; overflow: auto; }
  .nb { display: grid; grid-template-columns: minmax(0, 1fr) minmax(0, 1fr); gap: 14px; align-items: start; }
  @media (max-width: 860px) { .nb { grid-template-columns: 1fr; } }
  .nb .card { display: grid; gap: 12px; }
  .nb label.field { display: grid; gap: 4px; font-size: 13px; color: var(--muted); }
  .nb label.field input, .nb label.field textarea { font-size: 15px; color: var(--text); width: 100%; }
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
  dialog pre { margin: 0; padding: 16px; max-height: 46vh; overflow: auto; white-space: pre-wrap; overflow-wrap: anywhere; font: 12px/1.5 ui-monospace, Menlo, monospace; }
</style>
</head>
<body>
<header class="top">
  <div class="bar">
    <h1>Alloy admin</h1>
    <nav class="tabs" role="tablist" aria-label="Sections">
      <button type="button" role="tab" data-tab="diag" aria-selected="true">Diagnostics</button>
      <button type="button" role="tab" data-tab="games" aria-selected="false">Game reports</button>
      <button type="button" role="tab" data-tab="usage" aria-selected="false">People using Alloy</button>
      <button type="button" role="tab" data-tab="notices" aria-selected="false">Notice board</button>
      <button type="button" role="tab" data-tab="supporters" aria-selected="false">Supporters</button>
    </nav>
    <span class="grow"></span>
    <span id="busy" class="muted small" role="status"></span>
    <button class="plain" id="refresh" type="button">Refresh</button>
  </div>
</header>
<main>
  <p id="error" class="error" role="alert"></p>

  <section id="tab-diag">
    <p class="lead">Reports people chose to send from Alloy\u2019s Diagnostics. Tick the ones you want, then download them or send them a message. With nothing ticked, the buttons use every report shown below. A report marked Advanced came from an Alloy with \u201cSend advanced diagnostics\u201d turned on, and holds much more; search for \u201cadvanced\u201d to see only those.</p>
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
        <thead><tr><th class="pick"></th><th>No.</th><th>When</th><th>Game</th><th>Alloy</th><th>What happened</th><th>Replies</th></tr></thead>
        <tbody id="diags"></tbody>
      </table>
      <p id="diagsEmpty" class="muted" hidden>None yet.</p>
    </div>
  </section>

  <section id="tab-games" hidden>
    <p class="lead">Answers to \u201cDid the game work well?\u201d, which Alloy asks after a game closes.</p>
    <div class="row">
      <input id="search" type="search" placeholder="Filter by game name" aria-label="Filter by game name">
      <select id="worked" aria-label="Answer">
        <option value="">All answers</option>
        <option value="0">Didn\u2019t work well</option>
        <option value="1">Worked well</option>
      </select>
      <button class="plain" id="csv" type="button">Download CSV</button>
    </div>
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
        <thead><tr><th>When</th><th>Game</th><th>Answer</th><th>Review</th><th></th></tr></thead>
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
        <thead><tr><th>Notice</th><th>Label</th><th>Where</th><th>Date</th><th></th></tr></thead>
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
    <textarea id="mText" maxlength="4000" placeholder="Write the message. It appears under Messages in each person\u2019s Alloy, the next time it checks (when it opens, and every 3 hours)." aria-label="Message"></textarea>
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

  let diags = [], selected = new Set(), shownIds = [], lastTick = null, working = false;
  const STATUS = { waiting: "They replied", new: "Not answered yet", answered: "You wrote last", noreply: "Can\u2019t reply" };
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
    drawDiagnostics();
  }

  function shown() {
    const q = $("dq").value.trim().toLowerCase(), version = $("dVersion").value, status = $("dStatus").value, since = $("dSince").value;
    const from = since ? new Date(since + "T00:00:00").getTime() : null;
    return diags.filter((d) => (!q || (d.game + "\\n" + (d.note || "") + (d.advanced ? "\\nadvanced" : "")).toLowerCase().includes(q) || q === String(d.id) || q === "#" + d.id)
      && (!version || d.alloy_version === version) && (!status || statusOf(d) === status)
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
      tr.append(pick, el("td", d.id, "num muted"), el("td", when(d.created_at), "when"), game, el("td", d.alloy_version, "num"), what, replies);
      rows.append(tr);
    });
    $("diags").replaceChildren(rows);
    $("diagsEmpty").hidden = list.length > 0;
    $("diagsEmpty").textContent = diags.length ? "No report matches. Change the search or choose Show all." : "None yet.";
    const filtered = Boolean($("dq").value.trim() || $("dVersion").value || $("dStatus").value || $("dSince").value);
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
  for (const id of ["dVersion", "dStatus", "dSince"]) $(id).addEventListener("change", drawDiagnostics);
  $("dReset").onclick = () => { $("dq").value = ""; $("dVersion").value = ""; $("dStatus").value = ""; $("dSince").value = ""; drawDiagnostics(); };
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
  function showThread(messages) {
    const box = $("diagThread"); box.replaceChildren();
    if (!messages.length) box.append(el("p", "No messages yet.", "muted"));
    for (const m of messages) {
      const div = el("div", null, "msg " + (m.from === "flake" ? "flake" : "player"));
      div.append(el("small", (m.from === "flake" ? "You" : "Player") + " \u00b7 " + when(m.createdAt)), document.createTextNode(m.body));
      box.append(div);
    }
  }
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
    $("diagReply").value = ""; $("diagError").textContent = "";
    resetDelete();
    $("diagView").showModal();
  }
  $("diagSend").onclick = async () => {
    const text = $("diagReply").value.trim();
    if (!text || !openReport) return;
    $("diagSend").disabled = true; $("diagError").textContent = "";
    try {
      await call("/diagnostics/" + openReport.id + "/messages", send({ body: text }));
      const full = await call("/diagnostics/" + openReport.id);
      openReport = full;
      showThread(full.messages || []);
      $("diagReply").value = "";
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
    working = true; drawActions();
    $("mResult").className = "muted";
    let sent = 0, done = 0;
    try {
      for (let i = 0; i < ids.length; i += CHUNK) {
        $("mResult").textContent = "Sending\u2026 " + done + " of " + ids.length;
        const answer = await call("/diagnostics/messages", send({ ids: ids.slice(i, i + CHUNK), body: text, skipAnswered: skip }));
        sent += answer.sent.length; done = Math.min(i + CHUNK, ids.length);
      }
      const left = ids.length - sent;
      $("mResult").className = "";
      $("mResult").textContent = "Sent to " + people(sent) + "." + (left ? " " + left + " left out: they already had this exact message, or their report was deleted." : "")
        + " They see it under Messages the next time their Alloy checks.";
      $("mText").value = "";
    } catch (e) {
      $("mResult").className = "error";
      $("mResult").textContent = e.message + (sent ? " Sent to " + people(sent) + " before that. Sending again is safe: nobody gets the same message twice." : " Nothing was sent.");
    }
    working = false;
    await loadDiagnostics().catch(fail);
  }, () => drawCompose());

  // MARK: Game reports

  let next = null, listed = [], games = [];
  async function loadSummary() {
    games = (await call("/summary")).games;
    const yes = games.reduce((n, g) => n + g.yes, 0), no = games.reduce((n, g) => n + g.no, 0);
    $("sTotal").textContent = yes + no; $("sGames").textContent = games.length; $("sYes").textContent = yes; $("sNo").textContent = no;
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
    const params = new URLSearchParams({ limit: "200" });
    const game = $("search").value.trim(), worked = $("worked").value;
    if (game) params.set("game", game);
    if (worked) params.set("worked", worked);
    if (next) params.set("before", next);
    const body = await call("/reports?" + params);
    next = body.next; listed.push(...body.reports);
    for (const r of body.reports) $("reports").append(reportRow(r));
    $("more").hidden = !next; $("empty").hidden = listed.length > 0;
    $("reportsTitle").textContent = game ? "Reports for " + game : "Reports";
  }
  function reportRow(r) {
    const tr = el("tr"), answer = el("td"), remove = el("td"), button = el("button", "Delete", "link");
    answer.append(el("span", r.worked ? "Worked" : "Didn\u2019t", "tag " + (r.worked ? "yes" : "no")));
    button.type = "button"; button.title = "Delete this report";
    twoStep(button, "Really delete?", async () => {
      await call("/reports/" + r.id, { method: "DELETE" });
      tr.remove(); listed = listed.filter((x) => x.id !== r.id);
      await loadSummary();
    });
    remove.append(button);
    tr.append(el("td", when(r.created_at), "when"), el("td", r.game), answer, el("td", r.review || "", "review"), remove);
    return tr;
  }
  function csv() {
    const lines = [["date", "game", "worked", "review"].join(",")]
      .concat(listed.map((r) => [r.created_at, r.game, r.worked ? "yes" : "no", r.review].map(csvCell).join(",")));
    save(new Blob([lines.join("\\r\\n")], { type: "text/csv" }), "alloy-game-reports.csv");
  }
  let filtering;
  $("search").addEventListener("input", () => { clearTimeout(filtering); filtering = setTimeout(() => loadReports(true).catch(fail), 400); });
  $("worked").addEventListener("change", () => loadReports(true).catch(fail));
  $("more").onclick = () => loadReports(false).catch(fail);
  $("csv").onclick = csv;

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
      tr.append(what, el("td", n.tag || "\\u2013"), where, date, act);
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

  const loaders = { diag: loadDiagnostics, games: () => Promise.all([loadSummary(), loadReports(true)]), usage: loadUsage, notices: loadNotices,
                    supporters: loadSupporters };
  const loaded = new Set(), loading = new Set();
  let current = "diag";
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
  open("diag");
})();
</script>
</body>
</html>`;
// ADMIN_HTML:end
