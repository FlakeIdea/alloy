// Alloy game reports: a Cloudflare Worker in front of a D1 database (see README.md).
//
//   POST   /api/feedback               Alloy sends {game, worked, review?}. Open to everyone; stores only those fields
//                                      and the time. No IP address, no User-Agent, nothing else.
//   GET    /api/feedback/admin         The page for reading reports. Password needed: the browser asks for it.
//   GET    /api/feedback/reports       Reports, newest first. ?game= (part of the name), ?worked=0|1, ?before=<id>,
//                                      ?limit= (up to 1000). Token needed.
//   GET    /api/feedback/summary       Per game: how many said yes and no, and the latest report. Token needed.
//   DELETE /api/feedback/reports/<id>  Removes one report (spam). Token needed.
//
// Everything except POST /api/feedback needs the Worker secret ADMIN_TOKEN. A browser sends it as the password of a
// standard sign-in prompt (HTTP Basic, any user name); scripts can send "Authorization: Bearer <token>". Without it,
// the page and the reports answer 401 and show nothing.

export const MAX_GAME = 200;
export const MAX_REVIEW = 2000;
const MAX_BODY = 8192;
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
<title>Alloy game reports</title>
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
</style>
</head>
<body>
<main>
  <h1>Alloy game reports</h1>
  <p class="lead">Answers to “Did the game work well?” sent from Alloy after someone plays a game.</p>

  <section id="app">
    <div class="row">
      <input id="search" type="search" placeholder="Filter by game name" aria-label="Filter by game name">
      <select id="worked" aria-label="Answer">
        <option value="">All answers</option>
        <option value="0">Didn’t work well</option>
        <option value="1">Worked well</option>
      </select>
      <button class="plain" id="refresh" type="button">Refresh</button>
      <button class="plain" id="csv" type="button">Download CSV</button>
    </div>
    <div class="stats">
      <div class="card stat"><b id="sTotal">–</b><span>reports</span></div>
      <div class="card stat"><b id="sGames">–</b><span>games</span></div>
      <div class="card stat"><b id="sYes">–</b><span>worked well</span></div>
      <div class="card stat"><b id="sNo">–</b><span>didn’t work well</span></div>
    </div>

    <h2>By game</h2>
    <div class="card scroll">
      <table>
        <thead><tr><th>Game</th><th>Worked</th><th>Didn’t</th><th>Latest</th></tr></thead>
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
    answer.append(el("span", r.worked ? "Worked" : "Didn’t", "tag " + (r.worked ? "yes" : "no")));
    button.type = "button"; button.title = "Delete this report";
    button.onclick = async () => {
      if (!confirm("Delete this report from " + r.game + "? This can’t be undone.")) return;
      try { await call("/reports/" + r.id, { method: "DELETE" }); tr.remove(); shown = shown.filter((x) => x.id !== r.id); loadSummary(); }
      catch (e) { $("error").textContent = e.message; }
    };
    remove.append(button);
    tr.append(el("td", when(r.created_at), "when"), el("td", r.game), answer, el("td", r.review || "", "review"), remove);
    return tr;
  }

  async function refresh() {
    $("error").textContent = "";
    try { await Promise.all([loadSummary(), loadReports(true)]); } catch (e) { $("error").textContent = e.message; }
  }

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
