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
//   GET    /api/feedback/diagnostics   Reports sent, newest first (without the body). Token needed.
//   GET    /api/feedback/diagnostics/<id>     One report with its body. Token needed.
//   DELETE /api/feedback/diagnostics/<id>     Removes one, with its conversation. Token needed.
//   POST   /api/feedback/diagnostics/<id>/messages  A reply from Flake: {body}. Token needed. Only for reports sent
//                                             with a reply key (Alloy 2.1 and later).
//   POST   /api/feedback/replies             Alloy asks for the conversations it started: {threads: [{id, key}]}.
//                                             Open to everyone; each one needs the key Alloy made when it sent
//                                             the report, which only that Mac has. The server keeps a SHA-256
//                                             hash of the key, never the key, and nothing about who sent it.
//   POST   /api/feedback/replies/send        The player answers: {id, key, body}. Same key.
//
// Everything except POST /api/feedback needs the Worker secret ADMIN_TOKEN. A browser sends it as the password of a
// standard sign-in prompt (HTTP Basic, any user name); scripts can send "Authorization: Bearer <token>". Without it,
// the page and the reports answer 401 and show nothing.

export const MAX_GAME = 200;
export const MAX_REVIEW = 2000;
const MAX_BODY = 8192;
export const MAX_DIAGNOSTICS = 450_000;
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
    if (method === "GET") return authorized(request, env, () => listDiagnostics(env));
    return json({ error: "use POST" }, 405, { Allow: "POST, GET" });
  }
  if (path === "/api/feedback/replies") {
    if (method !== "POST") return json({ error: "use POST" }, 405, { Allow: "POST" });
    return checkReplies(request, env);
  }
  if (path === "/api/feedback/replies/send") {
    if (method !== "POST") return json({ error: "use POST" }, 405, { Allow: "POST" });
    return playerMessage(request, env);
  }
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
  await env.DB.prepare("INSERT INTO reports (created_at, game, worked, review) VALUES (?1, ?2, ?3, ?4)")
    .bind(new Date().toISOString(), report.game, report.worked ? 1 : 0, report.review)
    .run();
  return json({ ok: true }, 201);
}

// MARK: Daily count

/** Reads a JSON body of at most `limit` characters, or answers why not. */
async function readJSON(request, limit) {
  if (!(request.headers.get("Content-Type") || "").toLowerCase().startsWith("application/json")) {
    return { response: json({ error: "send JSON" }, 415) };
  }
  if (Number(request.headers.get("Content-Length") || 0) > limit) return { response: json({ error: "too large" }, 413) };
  const text = await request.text();
  if (text.length > limit) return { response: json({ error: "too large" }, 413) };
  try {
    const body = JSON.parse(text);
    if (!body || typeof body !== "object" || Array.isArray(body)) return { response: json({ error: "expected a JSON object" }, 400) };
    return { body };
  } catch { return { response: json({ error: "not valid JSON" }, 400) }; }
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

async function countUse(request, env) {
  const { body, response } = await readJSON(request, 512);
  if (response) return response;
  const { kinds, version, error } = validateUsage(body);
  if (error) return json({ error }, 400);
  const day = new Date().toISOString().slice(0, 10);
  for (const kind of kinds) {
    await env.DB.prepare(
      `INSERT INTO usage (day, kind, version, count) VALUES (?1, ?2, ?3, 1)
       ON CONFLICT (day, kind, version) DO UPDATE SET count = count + 1`).bind(day, kind, version).run();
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
  const report = { game: text(body.game, MAX_GAME), alloyVersion: text(body.alloyVersion, 40), note: text(body.note, 4000),
                   body: text(body.body, MAX_DIAGNOSTICS) };
  if (!report.game) return { error: "game is required" };
  if (!report.body) return { error: "body is required" };
  return { report };
}

async function receiveDiagnostics(request, env) {
  const { body, response } = await readJSON(request, MAX_DIAGNOSTICS + 10_000);
  if (response) return response;
  const { report, error } = validateDiagnostics(body);
  if (error) return json({ error }, 400);
  const key = typeof body.replyKey === "string" && REPLY_KEY.test(body.replyKey) ? body.replyKey : null;
  const created = new Date().toISOString();
  const result = await env.DB.prepare(
    "INSERT INTO diagnostics (created_at, game, alloy_version, note, body, emailed) VALUES (?1, ?2, ?3, ?4, ?5, 0)")
    .bind(created, report.game, report.alloyVersion, report.note, report.body).run();
  let id = result.meta && result.meta.last_row_id;
  if (!id) id = (await env.DB.prepare("SELECT MAX(id) AS id FROM diagnostics").all()).results[0].id;
  if (key) {
    await env.DB.prepare("INSERT INTO threads (diagnostic_id, key_hash, created_at) VALUES (?1, ?2, ?3)")
      .bind(id, await sha256(key), created).run();
  }
  let emailed = false;
  if (env.SUPPORT_EMAIL) {
    try {
      await sendEmail(env, report, created);
      emailed = true;
      await env.DB.prepare("UPDATE diagnostics SET emailed = 1 WHERE id = ?1").bind(id).run();
    } catch (e) { console.error("email failed: " + (e && e.message)); }
  }
  return json({ ok: true, id, emailed, replies: Boolean(key) }, 201);
}

/** A plain-text email with the report attached, sent through Cloudflare Email Routing (`send_email` binding). */
export function emailText(report, created, from, to) {
  const b64 = (s) => {
    const bytes = new TextEncoder().encode(s);
    let binary = "";
    for (let i = 0; i < bytes.length; i += 0x8000) binary += String.fromCharCode(...bytes.subarray(i, i + 0x8000));
    return btoa(binary);
  };
  const wrap = (s) => s.replace(/.{1,76}/g, (line) => line + "\r\n");
  const subject = `Alloy diagnostics: ${report.game} (Alloy ${report.alloyVersion || "?"})`.replace(/[\r\n]/g, " ");
  const boundary = "alloy-" + crypto.randomUUID();
  const intro = `Sent from Alloy's Diagnostics at ${created}.\n\nGame: ${report.game}\nAlloy: ${report.alloyVersion}\n\n`
    + (report.note ? `What happened, in their words:\n${report.note}\n\n` : "") + "The full report is attached.\n";
  const name = report.game.replace(/[^A-Za-z0-9 ._-]/g, "").slice(0, 60).trim() || "game";
  return [
    `From: Alloy diagnostics <${from}>`, `To: ${to}`, `Subject: =?UTF-8?B?${b64(subject)}?=`,
    `Date: ${new Date(created).toUTCString()}`, `Message-ID: <${crypto.randomUUID()}@${from.split("@")[1]}>`,
    "MIME-Version: 1.0", `Content-Type: multipart/mixed; boundary="${boundary}"`, "",
    `--${boundary}`, "Content-Type: text/plain; charset=utf-8", "Content-Transfer-Encoding: base64", "", wrap(b64(intro)),
    `--${boundary}`, `Content-Type: text/markdown; charset=utf-8; name="Alloy report - ${name}.md"`,
    `Content-Disposition: attachment; filename="Alloy report - ${name}.md"`, "Content-Transfer-Encoding: base64", "",
    wrap(b64(report.body)), `--${boundary}--`, "",
  ].join("\r\n");
}

async function sendEmail(env, report, created) {
  const from = env.SUPPORT_FROM || "alloy@flake.co.in";
  const to = env.SUPPORT_TO || "support@flake.co.in";
  const EmailMessage = env.EmailMessage || (await import("cloudflare:email")).EmailMessage;
  await env.SUPPORT_EMAIL.send(new EmailMessage(from, to, emailText(report, created, from, to)));
}

async function listDiagnostics(env) {
  const { results } = await env.DB.prepare(
    "SELECT d.id, d.created_at, d.game, d.alloy_version, d.note, d.emailed, length(d.body) AS size, " +
    "(t.diagnostic_id IS NOT NULL) AS can_reply, " +
    "(SELECT COUNT(*) FROM messages m WHERE m.diagnostic_id = d.id) AS message_count, " +
    "(SELECT m.sender FROM messages m WHERE m.diagnostic_id = d.id ORDER BY m.id DESC LIMIT 1) AS last_from " +
    "FROM diagnostics d LEFT JOIN threads t ON t.diagnostic_id = d.id ORDER BY d.id DESC LIMIT 500").all();
  return json({ diagnostics: results.map((d) => ({ ...d, can_reply: Boolean(d.can_reply) })) });
}

async function oneDiagnostics(id, env) {
  const { results } = await env.DB.prepare("SELECT * FROM diagnostics WHERE id = ?1").bind(id).all();
  if (!results.length) return json({ error: "no such report" }, 404);
  const thread = await env.DB.prepare("SELECT diagnostic_id FROM threads WHERE diagnostic_id = ?1").bind(id).all();
  return json({ ...results[0], can_reply: thread.results.length > 0, messages: await conversation(env, id) });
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

const ADMIN_HTML = `<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<meta name="robots" content="noindex">
<title>Alloy admin</title>
<style>
  :root { --bg: #f7f7f8; --card: #fff; --text: #1d1d1f; --muted: #6e6e73; --line: #e3e3e6; --accent: #3a6df0;
          --yes: #1f8a4c; --no: #c23b32; --chip: #eef0f4; color-scheme: light; }
  @media (prefers-color-scheme: dark) {
    :root { --bg: #151517; --card: #1e1e21; --text: #f2f2f4; --muted: #9d9da3; --line: #2e2e33; --accent: #7a9cff;
            --yes: #4cc47f; --no: #ff7a70; --chip: #2a2a2f; color-scheme: dark; }
  }
  * { box-sizing: border-box; }
  body { margin: 0; background: var(--bg); color: var(--text); font: 15px/1.45 -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif; }
  main { max-width: 1080px; margin: 0 auto; padding: 28px 16px 64px; }
  h1 { font-size: 24px; margin: 0 0 4px; }
  h2 { font-size: 17px; margin: 28px 0 10px; }
  p.lead { color: var(--muted); margin: 0 0 20px; }
  .card { background: var(--card); border: 1px solid var(--line); border-radius: 12px; padding: 16px; }
  .row { display: flex; gap: 10px; flex-wrap: wrap; align-items: center; }
  input, select, button { font: inherit; color: inherit; }
  input, select { background: var(--bg); border: 1px solid var(--line); border-radius: 8px; padding: 7px 10px; min-width: 0; }
  input[type=search] { flex: 1 1 220px; }
  button { background: var(--accent); color: #fff; border: 0; border-radius: 8px; padding: 7px 14px; cursor: pointer; }
  button.plain { background: var(--chip); color: var(--text); }
  button.link { background: none; color: var(--muted); padding: 2px 6px; }
  button.link:hover { color: var(--no); }
  .stats { display: grid; grid-template-columns: repeat(auto-fit, minmax(150px, 1fr)); gap: 10px; margin-top: 16px; }
  .stat b { display: block; font-size: 26px; font-variant-numeric: tabular-nums; }
  .stat span { color: var(--muted); font-size: 13px; }
  .stat span[data-why]:not([data-why=""])::after { content: attr(data-why); display: block; margin-top: 4px; font-size: 12px; opacity: .8; }
  table { width: 100%; border-collapse: collapse; }
  th, td { text-align: left; padding: 9px 8px; border-bottom: 1px solid var(--line); vertical-align: top; }
  th { color: var(--muted); font-weight: 600; font-size: 13px; }
  td.num { font-variant-numeric: tabular-nums; white-space: nowrap; }
  td.when { color: var(--muted); white-space: nowrap; font-size: 13px; }
  td.review { white-space: pre-wrap; overflow-wrap: anywhere; }
  .tag { display: inline-block; border-radius: 99px; padding: 1px 9px; font-size: 13px; font-weight: 600; }
  .tag.yes { color: var(--yes); background: color-mix(in srgb, var(--yes) 14%, transparent); }
  .tag.no { color: var(--no); background: color-mix(in srgb, var(--no) 14%, transparent); }
  .gamebtn { background: none; color: var(--accent); padding: 0; text-align: left; }
  .scroll { overflow-x: auto; }
  .muted { color: var(--muted); }
  .error { color: var(--no); }
  [hidden] { display: none !important; }
  .bars { display: flex; align-items: flex-end; gap: 3px; height: 90px; margin-top: 12px; }
  .bars div { flex: 1; background: var(--accent); border-radius: 3px 3px 0 0; min-height: 2px; opacity: .85; }
  .axis { display: flex; justify-content: space-between; color: var(--muted); font-size: 12px; margin-top: 4px; }
  dialog { max-width: min(960px, 94vw); width: 100%; border: 1px solid var(--line); border-radius: 12px; background: var(--card); color: var(--text); padding: 0; }
  dialog header { display: flex; justify-content: space-between; align-items: center; padding: 12px 16px; border-bottom: 1px solid var(--line); gap: 12px; }
  .thread { padding: 12px 16px; border-top: 1px solid var(--line); display: grid; gap: 8px; }
  .msg { padding: 8px 12px; border-radius: 10px; max-width: 80%; white-space: pre-wrap; overflow-wrap: anywhere; }
  .msg small { display: block; color: var(--muted); font-size: 11px; margin-bottom: 2px; }
  .msg.flake { justify-self: end; background: rgba(120, 160, 255, .16); }
  .msg.player { justify-self: start; background: rgba(255, 255, 255, .07); }
  .thread textarea { width: 100%; min-height: 70px; resize: vertical; box-sizing: border-box; font: inherit; color: inherit;
    background: transparent; border: 1px solid var(--line); border-radius: 8px; padding: 8px; }
  .waiting { color: var(--no); font-weight: 600; }
  dialog pre { margin: 0; padding: 16px; max-height: 50vh; overflow: auto; white-space: pre-wrap; overflow-wrap: anywhere; font: 12px/1.5 ui-monospace, Menlo, monospace; }
</style>
</head>
<body>
<main>
  <h1>Alloy</h1>
  <p class="lead">How many Macs use Alloy, diagnostics people chose to send, and answers to \u201cDid the game work well?\u201d.</p>

  <h2>People using Alloy</h2>
  <p class="muted" style="margin-top:-4px">Counted once a day per Mac, with no id: these are totals, not people we can tell apart. Days, weeks and months are UTC. Macs counted starts with Alloy 2.0.</p>
  <div class="stats">
    <div class="card stat"><b id="uToday">\u2013</b><span>active today</span></div>
    <div class="card stat"><b id="uWeek">\u2013</b><span>active this week</span></div>
    <div class="card stat"><b id="uMonth">\u2013</b><span>active this month</span></div>
    <div class="card stat"><b id="uMacs">\u2013</b><span>Macs counted (since 2.0)</span></div>
    <div class="card stat"><b id="uEngine">\u2013</b><span>engine downloads (GitHub)</span></div>
    <div class="card stat"><b id="uSite">\u2013</b><span>website downloads</span></div>
  </div>
  <div class="card" style="margin-top:10px">
    <span class="muted">Active each day, last 30 days</span>
    <div class="bars" id="uBars"></div>
    <div class="axis"><span id="uFrom"></span><span id="uVersions"></span><span>today</span></div>
  </div>

  <h2>Diagnostics sent from Alloy</h2>
  <div class="card scroll">
    <table>
      <thead><tr><th>When</th><th>Game</th><th>Alloy</th><th>What happened</th><th>Replies</th><th></th></tr></thead>
      <tbody id="diags"></tbody>
    </table>
    <p id="diagsEmpty" class="muted" hidden>None yet.</p>
  </div>
  <dialog id="diagView"><header><b id="diagTitle"></b><span class="row"><button class="plain" id="diagCopy" type="button">Copy</button><button class="plain" id="diagClose" type="button">Close</button></span></header><pre id="diagBody"></pre><div class="thread"><b>Conversation in their Alloy</b><div id="diagThread" class="thread" style="padding:0;border:0"></div><p id="diagNoReply" class="muted" hidden>This report came from an Alloy without replies (before 2.1), so it can\u2019t be answered in Alloy.</p><div id="diagReplyBox"><textarea id="diagReply" maxlength="4000" placeholder="Write a reply. It appears under Messages in their Alloy."></textarea><div class="row" style="justify-content:flex-end;margin-top:8px"><button id="diagSend" type="button">Send Reply</button></div></div></div></dialog>

  <h2>Game reports</h2>
  <section id="app">
    <div class="row">
      <input id="search" type="search" placeholder="Filter by game name" aria-label="Filter by game name">
      <select id="worked" aria-label="Answer">
        <option value="">All answers</option>
        <option value="0">Didn\u2019t work well</option>
        <option value="1">Worked well</option>
      </select>
      <button class="plain" id="refresh" type="button">Refresh</button>
      <button class="plain" id="csv" type="button">Download CSV</button>
    </div>
    <div class="stats">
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
      <div class="row" style="margin-top:12px"><button class="plain" id="more" type="button" hidden>Show older</button></div>
    </div>
    <p id="error" class="error"></p>
  </section>
</main>
<script>
(() => {
  const $ = (id) => document.getElementById(id);
  // location.origin, not location.href: a page opened as https://user:password@host/... must not put them in requests.
  const base = location.origin + location.pathname.replace(/\\/admin\\/?$/, "");
  let next = null, shown = [], games = [];

  function el(tag, text, cls) { const e = document.createElement(tag); if (text != null) e.textContent = text; if (cls) e.className = cls; return e; }
  const when = (iso) => { const d = new Date(iso); return isNaN(d) ? iso : d.toLocaleString(undefined, { dateStyle: "medium", timeStyle: "short" }); };

  async function call(path, options = {}) {
    // The browser adds the password it signed in with to these requests itself.
    const response = await fetch(base + path, { ...options, credentials: "same-origin" });
    if (response.status === 401) throw new Error("Signed out. Reload the page to sign in again.");
    const body = await response.json().catch(() => ({}));
    if (!response.ok) throw new Error(body.error || ("HTTP " + response.status));
    return body;
  }

  async function loadSummary() {
    games = (await call("/summary")).games;
    const yes = games.reduce((n, g) => n + g.yes, 0), no = games.reduce((n, g) => n + g.no, 0);
    $("sTotal").textContent = yes + no; $("sGames").textContent = games.length; $("sYes").textContent = yes; $("sNo").textContent = no;
    const tbody = $("games"); tbody.replaceChildren();
    for (const g of games) {
      const tr = el("tr"), name = el("td"), button = el("button", g.game, "gamebtn");
      button.type = "button"; button.onclick = () => { $("search").value = g.game; loadReports(true); window.scrollTo({ top: $("reportsTitle").offsetTop - 12, behavior: "smooth" }); };
      name.append(button); tr.append(name, el("td", g.yes, "num"), el("td", g.no, "num"), el("td", when(g.latest), "when"));
      tbody.append(tr);
    }
  }

  async function loadReports(reset) {
    if (reset) { next = null; shown = []; $("reports").replaceChildren(); }
    const params = new URLSearchParams({ limit: "200" });
    const game = $("search").value.trim(), worked = $("worked").value;
    if (game) params.set("game", game);
    if (worked) params.set("worked", worked);
    if (next) params.set("before", next);
    const body = await call("/reports?" + params);
    next = body.next; shown.push(...body.reports);
    for (const r of body.reports) $("reports").append(row(r));
    $("more").hidden = !next; $("empty").hidden = shown.length > 0;
    $("reportsTitle").textContent = game ? "Reports for " + game : "Reports";
  }

  function row(r) {
    const tr = el("tr"), answer = el("td"), remove = el("td"), button = el("button", "Delete", "link");
    answer.append(el("span", r.worked ? "Worked" : "Didn\u2019t", "tag " + (r.worked ? "yes" : "no")));
    button.type = "button"; button.title = "Delete this report";
    button.onclick = async () => {
      if (!confirm("Delete this report from " + r.game + "? This can\u2019t be undone.")) return;
      try { await call("/reports/" + r.id, { method: "DELETE" }); tr.remove(); shown = shown.filter((x) => x.id !== r.id); loadSummary(); }
      catch (e) { $("error").textContent = e.message; }
    };
    remove.append(button);
    tr.append(el("td", when(r.created_at), "when"), el("td", r.game), answer, el("td", r.review || "", "review"), remove);
    return tr;
  }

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

  let openDiag = null;
  function replies(d) {
    if (!d.can_reply) return el("td", "Can\u2019t reply", "muted");
    if (d.last_from === "player") return el("td", "They replied", "waiting");
    return el("td", d.message_count ? d.message_count + (d.message_count === 1 ? " message" : " messages") : "None yet");
  }
  function showThread(messages) {
    const box = $("diagThread"); box.replaceChildren();
    if (!messages.length) box.append(el("p", "No messages yet.", "muted"));
    for (const m of messages) {
      const div = el("div", null, "msg " + (m.from === "flake" ? "flake" : "player"));
      div.append(el("small", (m.from === "flake" ? "You" : "Player") + " \u00b7 " + when(m.createdAt)), document.createTextNode(m.body));
      box.append(div);
    }
  }
  $("diagSend").onclick = async () => {
    const text = $("diagReply").value.trim();
    if (!text || openDiag == null) return;
    $("diagSend").disabled = true;
    try {
      await call("/diagnostics/" + openDiag + "/messages", { method: "POST", headers: { "Content-Type": "application/json" },
                                                             body: JSON.stringify({ body: text }) });
      const full = await call("/diagnostics/" + openDiag);
      showThread(full.messages || []);
      $("diagReply").value = "";
      loadDiagnostics().catch(() => {});
    } catch (e) { alert(e.message); }
    $("diagSend").disabled = false;
  };

  async function loadDiagnostics() {
    const list = (await call("/diagnostics")).diagnostics, tbody = $("diags"); tbody.replaceChildren();
    $("diagsEmpty").hidden = list.length > 0;
    for (const d of list) {
      const tr = el("tr"), actions = el("td"), view = el("button", "View", "link"), del = el("button", "Delete", "link");
      view.type = del.type = "button";
      view.onclick = async () => {
        try {
          const full = await call("/diagnostics/" + d.id);
          openDiag = full.id;
          $("diagTitle").textContent = full.game + " \u00b7 Alloy " + full.alloy_version + " \u00b7 " + when(full.created_at);
          $("diagBody").textContent = (full.note ? "What happened: " + full.note + "\\n\\n" : "") + full.body;
          showThread(full.messages || []);
          $("diagNoReply").hidden = full.can_reply;
          $("diagReplyBox").hidden = !full.can_reply;
          $("diagReply").value = "";
          $("diagView").showModal();
        } catch (e) { $("error").textContent = e.message; }
      };
      del.onclick = async () => {
        if (!confirm("Delete this diagnostic report? This can\u2019t be undone.")) return;
        try { await call("/diagnostics/" + d.id, { method: "DELETE" }); tr.remove(); } catch (e) { $("error").textContent = e.message; }
      };
      actions.append(view, del);
      tr.append(el("td", when(d.created_at), "when"), el("td", d.game), el("td", d.alloy_version, "num"),
                el("td", d.note || "", "review"), replies(d), actions);
      tbody.append(tr);
    }
  }

  async function refresh() {
    $("error").textContent = "";
    try { await Promise.all([loadUsage(), loadDiagnostics(), loadSummary(), loadReports(true)]); } catch (e) { $("error").textContent = e.message; }
  }
  $("diagClose").onclick = () => $("diagView").close();
  $("diagCopy").onclick = () => navigator.clipboard.writeText($("diagBody").textContent);

  function csv() {
    const quote = (v) => { const s = v == null ? "" : String(v); return /^[=+\\-@\\t\\r]/.test(s) ? '"\\'' + s.replace(/"/g, '""') + '"' : '"' + s.replace(/"/g, '""') + '"'; };
    const lines = [["date", "game", "worked", "review"].join(",")]
      .concat(shown.map((r) => [r.created_at, r.game, r.worked ? "yes" : "no", r.review].map(quote).join(",")));
    const link = el("a"); link.href = URL.createObjectURL(new Blob([lines.join("\\r\\n")], { type: "text/csv" }));
    link.download = "alloy-game-reports.csv"; link.click(); setTimeout(() => URL.revokeObjectURL(link.href), 1000);
  }

  let typing;
  $("search").addEventListener("input", () => { clearTimeout(typing); typing = setTimeout(() => loadReports(true).catch((e) => $("error").textContent = e.message), 300); });
  $("worked").addEventListener("change", () => loadReports(true).catch((e) => $("error").textContent = e.message));
  $("refresh").onclick = refresh;
  $("more").onclick = () => loadReports(false).catch((e) => $("error").textContent = e.message);
  $("csv").onclick = csv;
  refresh();
})();
</script>
</body>
</html>`;
