// node --test server/feedback/worker.test.mjs
import test from "node:test";
import assert from "node:assert/strict";
import worker, { MAX_GAME, MAX_REVIEW, MAX_NOTICE_TITLE, MAX_NOTICE_TEXT, MAX_NOTICE_TAG, DAILY_LIMITS, OTHER_VERSION,
                MAX_DIAGNOSTICS, MAX_ADVANCED_DIAGNOSTICS, MAX_ADVANCED_BYTES, ADVANCED_EMAIL_CHARS, MAX_EMAIL, validEmail, MAX_PLAYER_MESSAGES, MAX_CARD,
                olderVersion, versionNumbers, validateCard, DAILY_VIEWS, DEFAULT_AUTO_REPLY, redact, REDACT_BATCH } from "./worker.js";
import { localD1 } from "./local-d1.mjs";

const TOKEN = "test-token-0123456789abcdef";
const setup = () => ({ DB: localD1(), ADMIN_TOKEN: TOKEN });
const post = (env, body, headers = { "Content-Type": "application/json" }) =>
  worker.fetch(new Request("https://flake.co.in/api/feedback", {
    method: "POST", headers, body: typeof body === "string" ? body : JSON.stringify(body),
  }), env);
const get = (env, path, token = TOKEN, method = "GET") =>
  worker.fetch(new Request("https://flake.co.in" + path, { method, headers: token ? { Authorization: "Bearer " + token } : {} }), env);
const rows = (env) => env.DB.sqlite.prepare("SELECT * FROM reports ORDER BY id").all().map((r) => ({ ...r }));

test("stores only the game, the answer, the review, the time and (from 3.0.3) Alloy's version and engine", async () => {
  const env = setup();
  const response = await post(env, { game: "  Half-Life 2 ", worked: false, review: " Crashes on loading.\r\nEvery time. ", extra: "x" });
  assert.equal(response.status, 201);
  const [row] = rows(env);
  assert.deepEqual(Object.keys(row).sort(), ["alloy_version", "created_at", "engine", "game", "id", "review", "worked"]);
  // An Alloy before 3.0.3 sends neither: both stay empty.
  assert.deepEqual([row.alloy_version, row.engine], ["", ""]);
  assert.equal(row.game, "Half-Life 2");
  assert.equal(row.worked, 0);
  assert.equal(row.review, "Crashes on loading.\nEvery time.");
  assert.ok(Math.abs(Date.parse(row.created_at) - Date.now()) < 5000);
});

test("drops a review when the game worked, and an empty one", async () => {
  const env = setup();
  assert.equal((await post(env, { game: "Portal", worked: true, review: "great" })).status, 201);
  assert.equal((await post(env, { game: "Portal", worked: false, review: "   " })).status, 201);
  assert.deepEqual(rows(env).map((r) => r.review), [null, null]);
});

test("refuses what isn't a report", async () => {
  const env = setup();
  const cases = [
    [{ worked: true }, 400], [{ game: "", worked: true }, 400], [{ game: "A", worked: "yes" }, 400],
    [{ game: "A", worked: false, review: 5 }, 400], [{ game: "x".repeat(MAX_GAME + 1), worked: true }, 400],
    [{ game: "A", worked: false, review: "x".repeat(MAX_REVIEW + 1) }, 400], [[1, 2], 400], ["not json", 400],
    ["x".repeat(9000), 413],
  ];
  for (const [body, status] of cases) assert.equal((await post(env, body)).status, status, JSON.stringify(body).slice(0, 60));
  assert.equal((await post(env, { game: "A", worked: true }, { "Content-Type": "text/plain" })).status, 415);
  assert.equal((await get(env, "/api/feedback", null)).status, 405);
  assert.equal(rows(env).length, 0);
  // Exactly at the limits is fine.
  assert.equal((await post(env, { game: "é".repeat(MAX_GAME), worked: false, review: "é".repeat(MAX_REVIEW) })).status, 201);
});

test("reading needs the token", async () => {
  const env = setup();
  await post(env, { game: "Portal", worked: true });
  assert.equal((await get(env, "/api/feedback/reports", null)).status, 401);
  assert.equal((await get(env, "/api/feedback/reports", "wrong-token-0123456789")).status, 401);
  assert.equal((await get(env, "/api/feedback/summary", TOKEN.slice(0, -1))).status, 401);
  assert.equal((await get(env, "/api/feedback/reports/1", null, "DELETE")).status, 401);
  assert.equal((await get({ ...env, ADMIN_TOKEN: "x".repeat(23) }, "/api/feedback/reports", "x".repeat(23))).status, 503);
  assert.equal((await get({ DB: env.DB }, "/api/feedback/reports", "")).status, 503);
  assert.equal((await get(env, "/api/feedback/reports")).status, 200);
});

test("lists, filters, pages, summarises and deletes", async () => {
  const env = setup();
  for (const [game, worked, review] of [["Portal", true], ["Portal 2", false, "No sound"], ["Half-Life 2", false, "Black screen"],
                                         ["portal", false, "Slow"], ["Half-Life 2", true]]) {
    await post(env, { game, worked, review });
  }
  let body = await (await get(env, "/api/feedback/reports")).json();
  assert.deepEqual(body.reports.map((r) => r.id), [5, 4, 3, 2, 1]);
  assert.equal(body.reports[1].worked, false);
  assert.equal(body.next, null);

  body = await (await get(env, "/api/feedback/reports?game=PORTAL&worked=0")).json();
  assert.deepEqual(body.reports.map((r) => r.game), ["portal", "Portal 2"]);

  body = await (await get(env, "/api/feedback/reports?limit=2")).json();
  assert.deepEqual([body.reports.map((r) => r.id), body.next], [[5, 4], 4]);
  body = await (await get(env, "/api/feedback/reports?limit=2&before=4")).json();
  assert.deepEqual(body.reports.map((r) => r.id), [3, 2]);

  const { games } = await (await get(env, "/api/feedback/summary")).json();
  const byName = Object.fromEntries(games.map((g) => [g.game.toLowerCase(), [g.yes, g.no]]));
  assert.deepEqual(byName, { "portal": [1, 1], "portal 2": [0, 1], "half-life 2": [1, 1] });

  assert.equal((await get(env, "/api/feedback/reports/3", TOKEN, "DELETE")).status, 200);
  assert.equal((await get(env, "/api/feedback/reports/3", TOKEN, "DELETE")).status, 404);
  assert.equal(rows(env).length, 4);
});

test("the admin page is locked without the password", async () => {
  const env = setup();
  await post(env, { game: "Secret Game", worked: false, review: "private words" });
  const basic = (user, pass) => ({ Authorization: "Basic " + Buffer.from(`${user}:${pass}`).toString("base64") });
  const page = (headers) => worker.fetch(new Request("https://flake.co.in/api/feedback/admin", { headers }), env);

  for (const headers of [{}, basic("admin", "wrong-password-0123456789"), basic("admin", ""), { Authorization: "Basic !!!" },
                         { Authorization: "Bearer " }, basic(TOKEN, "x")]) {
    const response = await page(headers);
    assert.equal(response.status, 401, JSON.stringify(headers));
    assert.match(response.headers.get("WWW-Authenticate"), /^Basic realm=/);
    const text = await response.text();
    assert.ok(!text.includes("Secret Game") && !text.includes("<script"), "nothing of the page or the data");
  }
  // Trailing slash and HEAD are locked too.
  assert.equal((await worker.fetch(new Request("https://flake.co.in/api/feedback/admin/"), env)).status, 401);
  assert.equal((await worker.fetch(new Request("https://flake.co.in/api/feedback/admin", { method: "HEAD" }), env)).status, 401);
  // A short or missing ADMIN_TOKEN locks everything rather than opening it.
  assert.equal((await worker.fetch(new Request("https://flake.co.in/api/feedback/admin", { headers: basic("a", "") }),
                                   { DB: env.DB })).status, 503);

  // With the password (any user name), or the token as Bearer, the page opens. It holds no data itself.
  for (const headers of [basic("admin", TOKEN), basic("", TOKEN), { Authorization: "Bearer " + TOKEN }]) {
    const response = await page(headers);
    assert.equal(response.status, 200);
    const html = await response.text();
    assert.ok(html.includes("<title>Alloy admin</title>") && html.includes("People using Alloy") && !html.includes("Secret Game"));
    assert.match(response.headers.get("Content-Security-Policy"), /frame-ancestors 'none'/);
    assert.equal(response.headers.get("X-Robots-Tag"), "noindex, nofollow");
  }
  // The data the page loads accepts the same browser sign-in.
  const reports = await worker.fetch(new Request("https://flake.co.in/api/feedback/reports", { headers: basic("admin", TOKEN) }), env);
  assert.equal((await reports.json()).reports[0].game, "Secret Game");
  assert.equal((await get(env, "/api/feedback/nope", null)).status, 404);
});

test("game names and reviews with markup are stored as text", async () => {
  const env = setup();
  await post(env, { game: "<img src=x onerror=alert(1)>", worked: false, review: "<script>alert(1)</script>" });
  const { reports } = await (await get(env, "/api/feedback/reports")).json();
  assert.equal(reports[0].game, "<img src=x onerror=alert(1)>");
  // The page renders with textContent only.
  const html = await (await get(env, "/api/feedback/admin")).text();
  assert.ok(!/innerHTML|insertAdjacentHTML|document\.write/.test(html));
});

// MARK: Alloy 2.0: daily count and diagnostics

const postTo = (env, path, body, headers = { "Content-Type": "application/json" }) =>
  worker.fetch(new Request("https://flake.co.in" + path, {
    method: "POST", headers, body: typeof body === "string" ? body : JSON.stringify(body),
  }), env);
const ping = (extra = {}) => ({ firstToday: true, firstThisWeek: false, firstThisMonth: false, firstEver: false, version: "1.1", ...extra });

test("the daily count keeps totals only", async () => {
  const env = setup();
  assert.equal((await postTo(env, "/api/feedback/usage", ping({ firstThisWeek: true, firstThisMonth: true, firstEver: true }))).status, 201);
  assert.equal((await postTo(env, "/api/feedback/usage", ping())).status, 201);
  assert.equal((await postTo(env, "/api/feedback/usage", ping({ version: "1.0.2" }))).status, 201);
  const stored = env.DB.sqlite.prepare("SELECT * FROM usage ORDER BY kind, version").all().map((r) => ({ ...r }));
  assert.deepEqual(Object.keys(stored[0]).sort(), ["count", "day", "kind", "version"]);
  const today = new Date().toISOString().slice(0, 10);
  assert.deepEqual(stored.map((r) => [r.kind, r.version, r.count]),
    [["day", "1.0.2", 1], ["day", "1.1", 2], ["first", "1.1", 1], ["month", "1.1", 1], ["week", "1.1", 1]]);
  assert.ok(stored.every((r) => r.day === today));

  for (const bad of [{}, ping({ firstToday: false }), ping({ version: "<script>" }), ping({ firstEver: "yes" }), ping({ version: "" })]) {
    assert.equal((await postTo(env, "/api/feedback/usage", bad)).status, 400, JSON.stringify(bad));
  }
  assert.equal((await postTo(env, "/api/feedback/usage", "x".repeat(600))).status, 413);
});

test("the totals need the token and add up per period", async () => {
  const env = { ...setup(), fetch: async () => new Response(JSON.stringify([
    { assets: [{ name: "alloy-dxmt-0.80-cx26.3-10.tar.xz", download_count: 15 }, { name: "SOURCES.md", download_count: 3 }] },
    { assets: [{ name: "alloy-dxmt-0.80-cx26.3-9.tar.xz", download_count: 12 }] }]), { status: 200 }) };
  await postTo(env, "/api/feedback/usage", ping({ firstThisWeek: true, firstThisMonth: true, firstEver: true }));
  await postTo(env, "/api/feedback/usage", ping({ firstThisWeek: true }));
  assert.equal((await get(env, "/api/feedback/usage", null)).status, 401);
  const totals = await (await get(env, "/api/feedback/usage")).json();
  assert.equal(totals.today, 2);
  assert.equal(totals.week, 2);
  assert.equal(totals.month, 1);
  assert.equal(totals.macs, 1);
  assert.equal(totals.downloads.engine, 27);
  assert.equal(totals.downloads.website, null);
});

test("weeks start on Monday, UTC", async () => {
  const { periodStarts } = await import("./worker.js");
  assert.deepEqual(periodStarts(new Date("2026-11-29T23:00:00Z")), { today: "2026-11-29", week: "2026-11-23", month: "2026-11-01" });
  assert.deepEqual(periodStarts(new Date("2026-11-30T00:30:00Z")), { today: "2026-11-30", week: "2026-11-30", month: "2026-11-01" });
});

test("diagnostics are stored and emailed to support", async () => {
  const sent = [];
  class EmailMessage { constructor(from, to, raw) { Object.assign(this, { from, to, raw }); } }
  const env = { ...setup(), EmailMessage, SUPPORT_EMAIL: { send: async (m) => sent.push(m) } };
  const body = "# Alloy diagnostic report\n\nGame: Cyberpunk 2077 é\n" + "log line\n".repeat(20000);
  const response = await postTo(env, "/api/feedback/diagnostics", { game: "Cyberpunk 2077", alloyVersion: "1.1", note: "Crashes with ray tracing", body });
  assert.equal(response.status, 201);
  assert.deepEqual(await response.json(), { ok: true, id: 1, emailed: true, replies: false });
  assert.equal(sent.length, 1);
  assert.equal(sent[0].to, "support@flake.co.in");
  assert.match(sent[0].raw, /Subject: =\?UTF-8\?B\?/);
  const attached = sent[0].raw.split("Content-Transfer-Encoding: base64\r\n\r\n")[2].split("\r\n--")[0].replace(/\r\n/g, "");
  assert.equal(new TextDecoder().decode(Uint8Array.from(atob(attached), (c) => c.charCodeAt(0))), body.trim());

  const list = await (await get(env, "/api/feedback/diagnostics")).json();
  assert.equal(list.diagnostics.length, 1);
  assert.equal(list.diagnostics[0].emailed, 1);
  assert.equal(list.diagnostics[0].body, undefined);
  const one = await (await get(env, "/api/feedback/diagnostics/" + list.diagnostics[0].id)).json();
  assert.equal(one.body, body.trim());
  assert.equal((await get(env, "/api/feedback/diagnostics", null)).status, 401);
  assert.equal((await get(env, "/api/feedback/diagnostics/" + one.id, TOKEN, "DELETE")).status, 200);
});

test("diagnostics are kept even when there is no email set up, and refused when empty", async () => {
  const env = setup();
  const response = await postTo(env, "/api/feedback/diagnostics", { game: "Portal", alloyVersion: "1.1", note: "", body: "report" });
  assert.deepEqual(await response.json(), { ok: true, id: 1, emailed: false, replies: false });
  assert.equal((await postTo(env, "/api/feedback/diagnostics", { game: "", body: "x" })).status, 400);
  assert.equal((await postTo(env, "/api/feedback/diagnostics", { game: "A", body: "" })).status, 400);
  assert.equal((await postTo(env, "/api/feedback/diagnostics", { game: "A", body: "x".repeat(470_000) })).status, 413);
});

test("the admin page's script is valid JavaScript", async () => {
  const response = await worker.fetch(new Request("https://flake.co.in/api/feedback/admin",
    { headers: { Authorization: "Bearer " + TOKEN } }), setup());
  const html = await response.text();
  const scripts = [...html.matchAll(/<script>([\s\S]*?)<\/script>/g)].map((m) => m[1]);
  assert.ok(scripts.length > 0);
  for (const js of scripts) assert.doesNotThrow(() => new Function(js));
});

test("worker.js is plain ASCII, so pasting it into the dashboard can't garble it", async () => {
  const { readFile } = await import("node:fs/promises");
  const source = await readFile(new URL("./worker.js", import.meta.url), "utf8");
  assert.ok(/^[\x00-\x7f]*$/.test(source));
  const html = await (await worker.fetch(new Request("https://flake.co.in/api/feedback/admin",
    { headers: { Authorization: "Bearer " + TOKEN } }), setup())).text();
  assert.ok(html.includes("“Did the game work well?”") && html.includes("Didn’t work well"));
});

test("Flake can reply to a report in the Alloy that sent it, and only that Alloy can read it", async () => {
  const env = setup();
  const key = "k".repeat(20) + "_-" + "A1".repeat(11);   // 44 characters, like Alloy's base64url key
  const admin = { "Content-Type": "application/json", Authorization: "Bearer " + TOKEN };
  const sent = await postTo(env, "/api/feedback/diagnostics", { game: "Game", alloyVersion: "2.1", body: "log", replyKey: key });
  assert.equal(sent.status, 201);
  const { id, replies } = await sent.json();
  assert.equal(replies, true);
  // Only the hash is kept.
  const stored = env.DB.sqlite.prepare("SELECT key_hash FROM threads WHERE diagnostic_id = ?").get(id);
  assert.match(stored.key_hash, /^[0-9a-f]{64}$/);
  assert.ok(!JSON.stringify(env.DB.sqlite.prepare("SELECT * FROM threads").all()).includes(key));

  // Nothing yet; a wrong key reads nothing and is told to stop asking.
  let check = await (await postTo(env, "/api/feedback/replies", { threads: [{ id, key }, { id, key: "x".repeat(44) }, { id: 99, key }] })).json();
  assert.deepEqual(check, { threads: [{ id, messages: [] }], closed: [id, 99] });

  // Flake replies from the admin page (password needed).
  assert.equal((await postTo(env, `/api/feedback/diagnostics/${id}/messages`, { body: "Try Balanced mode." })).status, 401);
  const reply = await postTo(env, `/api/feedback/diagnostics/${id}/messages`, { body: "  Try Balanced mode.\u0007 " }, admin);
  assert.equal(reply.status, 201);
  check = await (await postTo(env, "/api/feedback/replies", { threads: [{ id, key }] })).json();
  assert.equal(check.threads[0].messages.length, 1);
  assert.deepEqual({ ...check.threads[0].messages[0], createdAt: "t" }, { id: 1, from: "flake", body: "Try Balanced mode.", createdAt: "t" });

  // The player answers with the key; without it, nothing is added.
  assert.equal((await postTo(env, "/api/feedback/replies/send", { id, key: "y".repeat(44), body: "hi" })).status, 404);
  assert.equal((await postTo(env, "/api/feedback/replies/send", { id, key, body: "   " })).status, 400);
  assert.equal((await postTo(env, "/api/feedback/replies/send", { id, key, body: "That fixed it, thanks!" })).status, 201);

  // The admin page sees the conversation and that the player wrote last.
  const list = await (await worker.fetch(new Request("https://flake.co.in/api/feedback/diagnostics", { headers: admin }), env)).json();
  assert.equal(list.diagnostics[0].can_reply, true);
  assert.equal(list.diagnostics[0].message_count, 2);
  assert.equal(list.diagnostics[0].last_from, "player");
  const one = await (await worker.fetch(new Request(`https://flake.co.in/api/feedback/diagnostics/${id}`, { headers: admin }), env)).json();
  assert.deepEqual(one.messages.map((m) => m.from), ["flake", "player"]);

  // Deleting the report deletes the conversation, and Alloy is told it's closed.
  await worker.fetch(new Request(`https://flake.co.in/api/feedback/diagnostics/${id}`, { method: "DELETE", headers: admin }), env);
  check = await (await postTo(env, "/api/feedback/replies", { threads: [{ id, key }] })).json();
  assert.deepEqual(check, { threads: [], closed: [id] });
  assert.equal(env.DB.sqlite.prepare("SELECT COUNT(*) AS n FROM messages").get().n, 0);
});

test("reports from Alloy before 2.1 have no key and can't be answered in Alloy", async () => {
  const env = setup();
  const admin = { "Content-Type": "application/json", Authorization: "Bearer " + TOKEN };
  const { id, replies } = await (await postTo(env, "/api/feedback/diagnostics", { game: "Old", body: "log" })).json();
  assert.equal(replies, false);
  assert.equal((await postTo(env, `/api/feedback/diagnostics/${id}/messages`, { body: "hello" }, admin)).status, 409);
  // A malformed key is ignored rather than stored.
  const bad = await (await postTo(env, "/api/feedback/diagnostics", { game: "Bad", body: "log", replyKey: "short" })).json();
  assert.equal(bad.replies, false);
});

test("a conversation takes only so many messages from the player", async () => {
  const env = setup();
  const key = "Z".repeat(43);
  const { id } = await (await postTo(env, "/api/feedback/diagnostics", { game: "G", body: "log", replyKey: key })).json();
  for (let i = 0; i < MAX_PLAYER_MESSAGES; i++) assert.equal((await postTo(env, "/api/feedback/replies/send", { id, key, body: "m" + i })).status, 201);
  assert.equal((await postTo(env, "/api/feedback/replies/send", { id, key, body: "one more" })).status, 429);
});

// MARK: The admin page's bulk actions

const ADMIN = { "Content-Type": "application/json", Authorization: "Bearer " + TOKEN };
const KEY = (n) => "key" + String(n).padStart(4, "0") + "x".repeat(37);
/** Sends `count` reports; every `everyNth` one comes from an old Alloy, without a reply key. */
async function sendReports(env, count, { everyNth = 0, body = (n) => "log of report " + n } = {}) {
  for (let n = 1; n <= count; n++) {
    const old = everyNth && n % everyNth === 0;
    const response = await postTo(env, "/api/feedback/diagnostics",
      { game: "Game " + n, alloyVersion: old ? "2.0" : "3.0.1", note: "note " + n, body: body(n), ...(old ? {} : { replyKey: KEY(n) }) });
    assert.equal(response.status, 201);
  }
}

test("diagnostics come a page at a time, with what the admin page needs to sort them", async () => {
  const env = setup();
  await sendReports(env, 7, { everyNth: 3 });
  await postTo(env, "/api/feedback/diagnostics/1/messages", { body: "Hello" }, ADMIN);
  await postTo(env, "/api/feedback/diagnostics/2/messages", { body: "Hello" }, ADMIN);
  await postTo(env, "/api/feedback/replies/send", { id: 2, key: KEY(2), body: "Thanks" });

  const first = await (await get(env, "/api/feedback/diagnostics?limit=3")).json();
  assert.deepEqual(first.diagnostics.map((d) => d.id), [7, 6, 5]);
  assert.equal(first.next, 5);
  const second = await (await get(env, "/api/feedback/diagnostics?limit=3&before=5")).json();
  assert.deepEqual(second.diagnostics.map((d) => d.id), [4, 3, 2]);
  const last = await (await get(env, "/api/feedback/diagnostics?limit=3&before=2")).json();
  assert.deepEqual(last.diagnostics.map((d) => d.id), [1]);
  assert.equal(last.next, null);

  // Without ?limit= everything comes at once, as before (the reply script reads `diagnostics`).
  const all = await (await get(env, "/api/feedback/diagnostics")).json();
  assert.equal(all.diagnostics.length, 7);
  assert.equal(all.next, null);
  const row = (id) => all.diagnostics.find((d) => d.id === id);
  assert.deepEqual([row(1).flake_count, row(1).message_count, row(1).last_from, row(1).can_reply], [1, 1, "flake", true]);
  assert.deepEqual([row(2).flake_count, row(2).message_count, row(2).last_from], [1, 2, "player"]);
  assert.deepEqual([row(3).flake_count, row(3).message_count, row(3).last_from, row(3).can_reply], [0, 0, null, false]);
  assert.ok(!("body" in row(1)));
  for (const bad of ["limit=0", "limit=x", "before=-4", "limit=99999"]) {
    assert.equal((await get(env, "/api/feedback/diagnostics?" + bad)).status, 200, bad);
  }
});

test("many reports are fetched in one request, split when they are large", async () => {
  const env = { ...setup(), EXPORT_BUDGET: "2500" };
  await sendReports(env, 5, { everyNth: 5, body: (n) => String(n).repeat(1000) });
  await postTo(env, "/api/feedback/diagnostics/2/messages", { body: "Try DirectX 11." }, ADMIN);
  await postTo(env, "/api/feedback/replies/send", { id: 2, key: KEY(2), body: "That worked" });
  const ask = (ids, headers = ADMIN) => postTo(env, "/api/feedback/diagnostics/export", { ids }, headers);

  assert.equal((await ask([1, 2])).status, 200);
  assert.equal((await ask([1, 2], { "Content-Type": "application/json" })).status, 401);
  assert.equal((await get(env, "/api/feedback/diagnostics/export")).status, 405);
  for (const bad of [undefined, [], "1,2", [1, "2"], [0], [1.5], [...Array(1001)].map((_, i) => i + 1)]) {
    assert.equal((await ask(bad)).status, 400, String(JSON.stringify(bad)).slice(0, 40));
  }

  // In the order asked for; two fit in the answer, the others are listed to ask for again; 99 doesn't exist.
  const first = await (await ask([4, 99, 2, 5, 1])).json();
  assert.deepEqual(first.reports.map((r) => r.id), [4, 2]);
  assert.deepEqual(first.rest, [5, 1]);
  assert.deepEqual(first.missing, [99]);
  const two = first.reports[1];
  assert.deepEqual(Object.keys(two).sort(), ["advanced", "alloy_version", "body", "can_reply", "created_at", "game", "id", "messages", "note"]);
  assert.equal(two.body, "2".repeat(1000));
  assert.deepEqual(two.messages.map((m) => [m.from, m.body]), [["flake", "Try DirectX 11."], ["player", "That worked"]]);
  assert.deepEqual(first.reports[0].messages, []);
  const second = await (await ask(first.rest)).json();
  assert.deepEqual([second.reports.map((r) => r.id), second.rest], [[5, 1], []]);
  assert.equal(second.reports[0].can_reply, false);

  // One report larger than the whole budget still comes, alone.
  const small = { ...env, EXPORT_BUDGET: "10" };
  const alone = await (await postTo(small, "/api/feedback/diagnostics/export", { ids: [3, 4] }, ADMIN)).json();
  assert.deepEqual([alone.reports.map((r) => r.id), alone.rest], [[3], [4]]);
  // Nothing found is an empty answer, not an error.
  assert.deepEqual(await (await ask([77, 78])).json(), { reports: [], rest: [], missing: [77, 78] });
});

test("one message goes to many reports at once, never twice, and only where Alloy can show it", async () => {
  const env = setup();
  await sendReports(env, 6, { everyNth: 3 });   // 3 and 6 come from an Alloy before 2.1
  const say = (value, headers = ADMIN) => postTo(env, "/api/feedback/diagnostics/messages", value, headers);
  const thread = (id) => env.DB.sqlite.prepare("SELECT sender, body FROM messages WHERE diagnostic_id = ? ORDER BY id").all(id)
    .map((m) => m.sender + ": " + m.body);

  assert.equal((await say({ ids: [1], body: "Hi" }, { "Content-Type": "application/json" })).status, 401);
  assert.equal((await say({ ids: [1], body: "   " })).status, 400);
  assert.equal((await say({ ids: [], body: "Hi" })).status, 400);
  assert.equal((await say({ body: "Hi" })).status, 400);
  assert.equal(env.DB.sqlite.prepare("SELECT COUNT(*) AS n FROM messages").get().n, 0);

  const text = "Thanks for your report about {game} (Alloy {version}).\u0007\nA fix is coming.";
  const first = await say({ ids: [1, 2, 3, 4, 99], body: text });
  assert.equal(first.status, 201);
  const answer = await first.json();
  assert.deepEqual([answer.sent.slice().sort(), answer.skipped], [[1, 2, 4], 2]);
  assert.deepEqual(thread(2), ["flake: Thanks for your report about Game 2 (Alloy 3.0.1).\nA fix is coming."]);
  assert.deepEqual(thread(3), []);

  // The player's own Alloy reads it with its key.
  const seen = await (await postTo(env, "/api/feedback/replies", { threads: [{ id: 4, key: KEY(4) }] })).json();
  assert.equal(seen.threads[0].messages[0].body, "Thanks for your report about Game 4 (Alloy 3.0.1).\nA fix is coming.");

  // Sending the same text again (a retry, a double click) adds nothing; a new id in the list still gets it.
  const again = await (await say({ ids: [1, 2, 4, 5], body: text })).json();
  assert.deepEqual([again.sent, again.skipped], [[5], 3]);
  assert.equal(thread(1).length, 1);

  // "Leave out people I've already written to": only conversations with nothing from Flake yet.
  await postTo(env, "/api/feedback/replies/send", { id: 1, key: KEY(1), body: "ok" });
  await sendReports(env, 1);   // report 7, nobody has written to it; its player writes first
  const fresh = env.DB.sqlite.prepare("SELECT MAX(id) AS id FROM diagnostics").get().id;
  env.DB.sqlite.prepare("UPDATE threads SET key_hash = (SELECT key_hash FROM threads WHERE diagnostic_id = 1) WHERE diagnostic_id = ?").run(fresh);
  await postTo(env, "/api/feedback/replies/send", { id: fresh, key: KEY(1), body: "hello?" });
  const careful = await (await say({ ids: [1, 2, fresh], body: "Alloy 3.0.2 is out.", skipAnswered: true })).json();
  assert.deepEqual(careful.sent, [fresh]);
  assert.deepEqual(thread(fresh), ["player: hello?", "flake: Alloy 3.0.2 is out."]);
  const everyone = await (await say({ ids: [1, 2, fresh], body: "Alloy 3.0.2 is out." })).json();
  assert.deepEqual(everyone.sent.slice().sort(), [1, 2]);

  // A long text stays within one message's limit after the names are filled in.
  const long = await (await say({ ids: [5], body: "{game} ".repeat(700) })).json();
  assert.deepEqual(long.sent, [5]);
  assert.ok(env.DB.sqlite.prepare("SELECT MAX(length(body)) AS n FROM messages").get().n <= 4000);
});

const notice = (env, method, path, body, token = TOKEN) =>
  worker.fetch(new Request("https://flake.co.in/api/feedback/notices" + path, {
    method, headers: { "Content-Type": "application/json", ...(token ? { Authorization: "Bearer " + token } : {}) },
    body: body === undefined ? undefined : JSON.stringify(body),
  }), env);

test("the notice board: anyone reads what is published, only the token writes", async () => {
  const env = setup();
  // Empty, and readable with no sign-in, before anything was ever written.
  const empty = await get(env, "/api/feedback/notices", null);
  assert.equal(empty.status, 200);
  assert.deepEqual(await empty.json(), { notices: [] });
  assert.match(empty.headers.get("Cache-Control"), /max-age=60/);

  const first = { title: "  Alloy 3.0.2 is out ", body: "Controllers work.\r\n\r\n\r\n\r\n- one\n- two\u0007", tag: " Update " };
  for (const [method, path] of [["POST", ""], ["PUT", "/1"], ["DELETE", "/1"]]) {
    assert.equal((await notice(env, method, path, method === "DELETE" ? undefined : first, null)).status, 401, method);
    assert.equal((await notice(env, method, path, method === "DELETE" ? undefined : first, "wrong-token-0123456789abc")).status, 401, method);
  }
  assert.equal((await get(env, "/api/feedback/notices/all", null)).status, 401);

  const made = await notice(env, "POST", "", first);
  assert.equal(made.status, 201);
  const one = (await made.json()).notice;
  assert.deepEqual({ ...one, created: 0, updated: 0 },
    { id: 1, title: "Alloy 3.0.2 is out", body: "Controllers work.\n\n- one\n- two", tag: "Update", pinned: false, published: true, created: 0, updated: 0 });
  assert.ok(Math.abs(one.created - Date.now()) < 5000);

  // A draft is not on the site, a pinned notice comes first, and the public answer says nothing about drafts.
  assert.equal((await notice(env, "POST", "", { title: "Draft", body: "Not yet.", published: false })).status, 201);
  assert.equal((await notice(env, "POST", "", { title: "Known issues", body: "A list.", pinned: true })).status, 201);
  env.DB.sqlite.exec("UPDATE notices SET created = 1000, updated = 1000 WHERE id = 3");   // older than the first
  const shown = (await (await get(env, "/api/feedback/notices", null)).json()).notices;
  assert.deepEqual(shown.map((n) => n.title), ["Known issues", "Alloy 3.0.2 is out"]);
  assert.deepEqual(Object.keys(shown[0]).sort(), ["body", "created", "id", "pinned", "tag", "title", "updated", "views"]);
  assert.equal(shown[0].pinned, true);
  const all = (await (await get(env, "/api/feedback/notices/all")).json()).notices;
  assert.deepEqual(all.map((n) => [n.id, n.published]).sort(), [[1, true], [2, false], [3, true]]);
});

test("a notice can be edited and removed, and a draft is dated when it goes up", async () => {
  const env = setup();
  await notice(env, "POST", "", { title: "Draft", body: "Not yet.", published: false });
  env.DB.sqlite.exec("UPDATE notices SET created = 1000, updated = 1000");
  const kept = await (await notice(env, "PUT", "/1", { title: "Still a draft", body: "Not yet.", published: false })).json();
  assert.equal(kept.notice.created, 1000);
  const up = await (await notice(env, "PUT", "/1", { title: "Now up", body: "Here it is.", tag: "News", pinned: true })).json();
  assert.ok(Math.abs(up.notice.created - Date.now()) < 5000);
  const [shown] = (await (await get(env, "/api/feedback/notices", null)).json()).notices;
  assert.deepEqual([shown.title, shown.body, shown.tag, shown.pinned], ["Now up", "Here it is.", "News", true]);
  // Editing what is already up keeps its date and marks it changed.
  env.DB.sqlite.exec("UPDATE notices SET created = 2000, updated = 2000");
  const edited = await (await notice(env, "PUT", "/1", { title: "Now up", body: "Corrected." })).json();
  assert.equal(edited.notice.created, 2000);
  assert.ok(edited.notice.updated > 2000);

  assert.equal((await notice(env, "PUT", "/9", { title: "x", body: "y" })).status, 404);
  assert.equal((await notice(env, "DELETE", "/9")).status, 404);
  assert.equal((await notice(env, "DELETE", "/1")).status, 200);
  assert.deepEqual((await (await get(env, "/api/feedback/notices", null)).json()).notices, []);
});

test("refuses what isn't a notice", async () => {
  const env = setup();
  const cases = [
    {}, { title: "A" }, { body: "text" }, { title: "   ", body: "text" }, { title: "A", body: " \n " },
    { title: "x".repeat(MAX_NOTICE_TITLE + 1), body: "text" }, { title: "A", body: "x".repeat(MAX_NOTICE_TEXT + 1) },
    { title: "A", body: "text", tag: "x".repeat(MAX_NOTICE_TAG + 1) }, { title: "A", body: "text", tag: 5 },
    { title: "A", body: "text", pinned: "yes" }, { title: "A", body: "text", published: 1 }, [1],
  ];
  for (const body of cases) assert.equal((await notice(env, "POST", "", body)).status, 400, JSON.stringify(body).slice(0, 60));
  assert.equal((await notice(env, "POST", "", { title: "A", body: "x".repeat(MAX_NOTICE_TEXT * 5) })).status, 413);
  assert.equal((await get(env, "/api/feedback/notices", TOKEN, "PATCH")).status, 405);
  assert.equal((await get(env, "/api/feedback/notices/all")).status, 200);
  assert.deepEqual((await (await get(env, "/api/feedback/notices", null)).json()).notices, []);
  // Exactly at the limits is fine.
  assert.equal((await notice(env, "POST", "", { title: "é".repeat(MAX_NOTICE_TITLE), body: "é".repeat(MAX_NOTICE_TEXT), tag: "é".repeat(MAX_NOTICE_TAG) })).status, 201);
});

test("the admin page inside worker.js is the one in admin.html", async () => {
  const { readFile } = await import("node:fs/promises");
  const { embedded, literal } = await import("./embed-admin.mjs");
  const [source, page] = await Promise.all(["worker.js", "admin.html"].map((f) => readFile(new URL("./" + f, import.meta.url), "utf8")));
  assert.equal(embedded(source, page), source, "run: node server/feedback/embed-admin.mjs");
  // What the Worker serves is admin.html, character for character.
  const served = await (await worker.fetch(new Request("https://flake.co.in/api/feedback/admin",
    { headers: { Authorization: "Bearer " + TOKEN } }), setup())).text();
  assert.equal(served, page.trimEnd());
  assert.equal(literal("a\\b`c${d}’\u{1F600}"), "a\\\\b\\`c\\${d}\\u2019\\ud83d\\ude00");
  // Nothing on the page stops and waits for a browser dialog, and it asks the server only through its paced call().
  const script = served.match(/<script>([\s\S]*?)<\/script>/)[1];
  assert.ok(!/\b(alert|confirm|prompt)\(/.test(script));
  assert.equal(script.match(/\bfetch\(/g).length, 1);
});

/** The page's own zip code, taken out of admin.html so it can run here. */
async function pageZip() {
  const { readFile } = await import("node:fs/promises");
  const page = await readFile(new URL("./admin.html", import.meta.url), "utf8");
  const from = page.indexOf("  const crcTable ="), to = page.indexOf("  function progress(");
  assert.ok(from > 0 && to > from);
  return new Function(page.slice(from, to) + "\nreturn { zip, crc32 };")();
}

test("the .zip the admin page makes opens with a standard unzip", async () => {
  const zlib = await import("node:zlib");
  const { zip, crc32 } = await pageZip();
  assert.equal(crc32(new TextEncoder().encode("123456789")), 0xCBF43926);   // the standard check value
  const files = [
    { name: "Alloy reports/00012 Pokémon ゼルダ.md", text: "# Report\n" + "log line ’quoted’\n".repeat(5000) },
    { name: "Alloy reports/00013 tiny.md", text: "x" },
    { name: "Alloy reports/index.csv", text: "﻿number,game\r\n12,\"Pokémon\"\r\n" },
  ];
  const bytes = Buffer.from(await (await zip(files)).arrayBuffer());
  // Read it back the way any unzip does: the end record, then the central directory, then each file.
  const end = bytes.length - 22;
  assert.equal(bytes.readUInt32LE(end), 0x06054b50);
  assert.equal(bytes.readUInt16LE(end + 10), files.length);
  let at = bytes.readUInt32LE(end + 16);
  assert.equal(at + bytes.readUInt32LE(end + 12), end);
  for (const file of files) {
    assert.equal(bytes.readUInt32LE(at), 0x02014b50);
    const flags = bytes.readUInt16LE(at + 8), method = bytes.readUInt16LE(at + 10), crc = bytes.readUInt32LE(at + 16);
    const packed = bytes.readUInt32LE(at + 20), size = bytes.readUInt32LE(at + 24), nameLength = bytes.readUInt16LE(at + 28);
    const local = bytes.readUInt32LE(at + 42);
    assert.equal(bytes.subarray(at + 46, at + 46 + nameLength).toString("utf8"), file.name);
    assert.equal(flags, 0x0800);   // names are UTF-8
    assert.equal(bytes.readUInt32LE(local), 0x04034b50);
    const start = local + 30 + bytes.readUInt16LE(local + 26) + bytes.readUInt16LE(local + 28);
    const data = bytes.subarray(start, start + packed);
    const raw = method === 8 ? zlib.inflateRawSync(data) : data;
    assert.ok(method === 8 || method === 0);
    assert.equal(raw.toString("utf8"), file.text);
    assert.equal(raw.length, size);
    assert.equal(zlib.crc32(raw), crc);
    at += 46 + nameLength;
  }
  assert.ok(bytes.length < 5000, "the long report is compressed");
});

/** Runs `body` with smaller daily limits, then puts the real ones back. */
async function withLimits(limits, body) {
  const real = { ...DAILY_LIMITS };
  Object.assign(DAILY_LIMITS, limits);
  try { await body(); } finally { Object.assign(DAILY_LIMITS, real); }
}

test("a day takes only so many reports, and only so much text", async () => {
  const report = (n, body = "report") => ({ game: "Game " + n, alloyVersion: "3.0.2", note: "", body });
  await withLimits({ reports: 3 }, async () => {
    const env = setup();
    for (let n = 1; n <= 3; n++) assert.equal((await postTo(env, "/api/feedback/diagnostics", report(n))).status, 201);
    const refused = await postTo(env, "/api/feedback/diagnostics", report(4));
    assert.equal(refused.status, 429);
    assert.match((await refused.json()).error, /try again tomorrow/);
    assert.equal(env.DB.sqlite.prepare("SELECT COUNT(*) AS n FROM diagnostics").get().n, 3);
    // Yesterday's total doesn't count against today.
    env.DB.sqlite.prepare("UPDATE intake SET day = '2000-01-01'").run();
    assert.equal((await postTo(env, "/api/feedback/diagnostics", report(5))).status, 201);
  });
  await withLimits({ bytes: 1000 }, async () => {
    const env = setup();
    assert.equal((await postTo(env, "/api/feedback/diagnostics", report(1, "x".repeat(600)))).status, 201);
    assert.equal((await postTo(env, "/api/feedback/diagnostics", report(2, "x".repeat(600)))).status, 429);
    assert.equal(env.DB.sqlite.prepare("SELECT COUNT(*) AS n FROM diagnostics").get().n, 1);
  });
  // The totals say nothing about who sent what.
  const env = setup();
  await postTo(env, "/api/feedback/diagnostics", report(1));
  assert.deepEqual(Object.keys(env.DB.sqlite.prepare("SELECT * FROM intake").get()).sort(), ["answers", "bytes", "day", "emails", "reports", "signups"]);
});

test("past the day's emails a report is stored without one, and the last email says so", async () => {
  const sent = [];
  class EmailMessage { constructor(from, to, raw) { Object.assign(this, { from, to, raw }); } }
  const text = (m) => atob(m.raw.split("Content-Transfer-Encoding: base64\r\n\r\n")[1].split("\r\n--")[0].replace(/\r\n/g, ""));
  await withLimits({ emails: 2 }, async () => {
    const env = { ...setup(), EmailMessage, SUPPORT_EMAIL: { send: async (m) => sent.push(m) } };
    const answers = [];
    for (let n = 1; n <= 3; n++) {
      answers.push(await (await postTo(env, "/api/feedback/diagnostics", { game: "Game " + n, alloyVersion: "3.0.2", note: "", body: "report" })).json());
    }
    assert.deepEqual(answers.map((a) => [a.ok, a.emailed]), [[true, true], [true, true], [true, false]]);
    assert.equal(sent.length, 2);
    assert.doesNotMatch(text(sent[0]), /the most this service sends/);
    assert.match(text(sent[1]), /email number 2 today, the most this service sends in a day/);
    assert.deepEqual(env.DB.sqlite.prepare("SELECT emailed FROM diagnostics ORDER BY id").all().map((r) => r.emailed), [1, 1, 0]);
  });
});

test("a day takes only so many answers to \"Did the game work well?\"", async () => {
  await withLimits({ answers: 2 }, async () => {
    const env = setup();
    for (let n = 1; n <= 2; n++) assert.equal((await post(env, { game: "Game " + n, worked: true })).status, 201);
    assert.equal((await post(env, { game: "Game 3", worked: true })).status, 429);
    assert.equal(rows(env).length, 2);
    // What isn't an answer doesn't use up the day.
    const fresh = setup();
    assert.equal((await post(fresh, { game: "", worked: true })).status, 400);
    assert.equal((await post(fresh, { game: "A", worked: true })).status, 201);
    assert.equal((await post(fresh, { game: "B", worked: true })).status, 201);
  });
});

test("made-up version names can't fill the daily count", async () => {
  await withLimits({ versions: 3 }, async () => {
    const env = setup();
    for (const version of ["3.0.1", "3.0.2", "2.1.4", "junk-1", "junk-2", "3.0.2", "junk-1"]) {
      assert.equal((await postTo(env, "/api/feedback/usage", ping({ version }))).status, 201);
    }
    const stored = env.DB.sqlite.prepare("SELECT version, count FROM usage ORDER BY version").all().map((r) => [r.version, r.count]);
    assert.deepEqual(stored, [["2.1.4", 1], ["3.0.1", 1], ["3.0.2", 2], [OTHER_VERSION, 3]]);
  });
});

// MARK: Advanced diagnostics (Settings > Send advanced diagnostics)

/** A database as it was before advanced reports and sign-ups: `diagnostics` and `intake` without the newer columns,
 *  and no `supporters` table. The live database looks like this when the new Worker first runs. */
function olderDatabase() {
  const env = setup();
  env.DB.sqlite.exec(`DROP TABLE diagnostics; DROP TABLE intake; DROP TABLE supporters;
    CREATE TABLE diagnostics (id INTEGER PRIMARY KEY AUTOINCREMENT, created_at TEXT NOT NULL, game TEXT NOT NULL, alloy_version TEXT NOT NULL, note TEXT, body TEXT NOT NULL, emailed INTEGER NOT NULL DEFAULT 0);
    CREATE TABLE intake (day TEXT PRIMARY KEY, reports INTEGER NOT NULL DEFAULT 0, bytes INTEGER NOT NULL DEFAULT 0, emails INTEGER NOT NULL DEFAULT 0, answers INTEGER NOT NULL DEFAULT 0);`);
  return env;
}
const columns = (env, table) => env.DB.sqlite.prepare(`SELECT name FROM pragma_table_info('${table}')`).all().map((c) => c.name);

test("an advanced report may be longer, is marked, and its email stays small", async () => {
  const sent = [];
  class EmailMessage { constructor(from, to, raw) { Object.assign(this, { from, to, raw }); } }
  const env = { ...setup(), EmailMessage, SUPPORT_EMAIL: { send: async (m) => sent.push(m) } };
  const part = (m, n) => new TextDecoder().decode(Uint8Array.from(
    atob(m.raw.split("Content-Transfer-Encoding: base64\r\n\r\n")[n].split("\r\n--")[0].replace(/\r\n/g, "")), (c) => c.charCodeAt(0)));
  const body = "# Advanced report\n" + "a line of the full log, with a path C:\\Games\\x\n".repeat(25_000);
  assert.ok(body.length > 2 * MAX_DIAGNOSTICS && body.length < MAX_ADVANCED_DIAGNOSTICS);

  // Without the flag (or with anything but true) the same body is refused, as it always was.
  for (const flag of [undefined, false, "true", 1]) {
    assert.equal((await postTo(env, "/api/feedback/diagnostics", { game: "Big", alloyVersion: "3.0.2", note: "", body, advanced: flag })).status, 413, String(flag));
  }
  assert.equal(env.DB.sqlite.prepare("SELECT COUNT(*) AS n FROM diagnostics").get().n, 0);

  const response = await postTo(env, "/api/feedback/diagnostics", { game: "Big", alloyVersion: "3.0.2", note: "Stutters", body, advanced: true });
  assert.equal(response.status, 201);
  assert.deepEqual(await response.json(), { ok: true, id: 1, emailed: true, replies: false, advanced: true });
  const stored = env.DB.sqlite.prepare("SELECT advanced, length(body) AS n FROM diagnostics WHERE id = 1").get();
  assert.deepEqual([stored.advanced, stored.n], [1, body.trim().length]);

  // The email: the start of the report, and where the rest is.
  assert.equal(sent.length, 1);
  assert.equal(part(sent[0], 2), body.slice(0, ADVANCED_EMAIL_CHARS));
  assert.match(part(sent[0], 1), /This is an advanced diagnostics report\.\nIt is \d+ characters long\. The first 60000 are attached; the full report is on the admin page\./);
  assert.ok(sent[0].raw.length < 2 * ADVANCED_EMAIL_CHARS, "the email is small");
  assert.ok(atob(sent[0].raw.match(/Subject: =\?UTF-8\?B\?(.*?)\?=/)[1]).startsWith("Alloy advanced diagnostics: Big"));

  // An ordinary report beside it: not marked, emailed whole, answered as before.
  const plain = await postTo(env, "/api/feedback/diagnostics", { game: "Small", alloyVersion: "3.0.2", note: "", body: "short log" });
  assert.deepEqual(await plain.json(), { ok: true, id: 2, emailed: true, replies: false });
  assert.equal(part(sent[1], 2), "short log");
  assert.match(part(sent[1], 1), /The full report is attached\.\n$/);
  assert.doesNotMatch(part(sent[1], 1), /advanced/);
  // A short advanced report is attached whole.
  await postTo(env, "/api/feedback/diagnostics", { game: "Short", alloyVersion: "3.0.2", note: "", body: "short advanced log", advanced: true });
  assert.equal(part(sent[2], 2), "short advanced log");
  assert.match(part(sent[2], 1), /This is an advanced diagnostics report\.\nThe full report is attached\.\n$/);

  // The admin page's list, one report and the export all say which is which.
  const list = (await (await get(env, "/api/feedback/diagnostics")).json()).diagnostics;
  assert.deepEqual(list.map((d) => [d.id, d.advanced]), [[3, true], [2, false], [1, true]]);
  assert.equal(list[2].size, body.trim().length);
  const one = await (await get(env, "/api/feedback/diagnostics/1")).json();
  assert.deepEqual([one.advanced, one.body], [true, body.trim()]);
  assert.equal((await (await get(env, "/api/feedback/diagnostics/2")).json()).advanced, false);
  const exported = await (await postTo(env, "/api/feedback/diagnostics/export", { ids: [1, 2] }, ADMIN)).json();
  assert.deepEqual(exported.reports.map((r) => [r.id, r.advanced, r.body.length]), [[1, true, body.trim().length], [2, false, 9]]);
});

test("an advanced report has its own limits: characters, bytes, and the day's text", async () => {
  const env = setup();
  const send = (body, extra = {}) => postTo(env, "/api/feedback/diagnostics", { game: "G", alloyVersion: "3.0.2", note: "", body, advanced: true, ...extra });
  // Longer than the most characters: the start is kept, like an ordinary report that is too long.
  assert.equal((await send("x".repeat(MAX_ADVANCED_DIAGNOSTICS + 500))).status, 201);
  assert.equal(env.DB.sqlite.prepare("SELECT length(body) AS n FROM diagnostics").get().n, MAX_ADVANCED_DIAGNOSTICS);
  // Within the characters but past the bytes a database row can hold: refused, nothing stored.
  const wide = "\u00e9".repeat(MAX_ADVANCED_BYTES / 2 + 1);
  assert.ok(wide.length < MAX_ADVANCED_DIAGNOSTICS);
  assert.equal((await send(wide)).status, 413);
  assert.equal((await send("\u00e9".repeat(MAX_ADVANCED_BYTES / 2))).status, 201);
  // A request far past anything an advanced report needs is refused before it is read as JSON.
  assert.equal((await send("x".repeat(2_600_000))).status, 413);
  assert.equal((await postTo(env, "/api/feedback/diagnostics", "x".repeat(2_600_000))).status, 413);
  assert.equal(env.DB.sqlite.prepare("SELECT COUNT(*) AS n FROM diagnostics").get().n, 2);
  assert.equal((await send("")).status, 400);
  // The day's text has room for advanced reports, and they count against it.
  assert.equal(DAILY_LIMITS.bytes, 80_000_000);
  await withLimits({ bytes: 1_000_000 }, async () => {
    const fresh = setup();
    const report = { game: "G", alloyVersion: "3.0.2", note: "", body: "x".repeat(600_000), advanced: true };
    assert.equal((await postTo(fresh, "/api/feedback/diagnostics", report)).status, 201);
    assert.equal((await postTo(fresh, "/api/feedback/diagnostics", report)).status, 429);
  });
});

test("a database from before advanced reports gets the new column by itself, and loses nothing", async () => {
  const env = olderDatabase();
  env.DB.sqlite.prepare("INSERT INTO diagnostics (created_at, game, alloy_version, note, body, emailed) VALUES ('2026-12-01T10:00:00.000Z', 'Old', '3.0.1', 'n', 'old log', 1)").run();
  // An ordinary report is stored by the same statement as ever: the table isn't touched for it.
  assert.equal((await postTo(env, "/api/feedback/diagnostics", { game: "Plain", alloyVersion: "3.0.2", note: "", body: "log" })).status, 201);
  assert.ok(!columns(env, "diagnostics").includes("advanced"));
  // The first advanced report adds the column.
  const response = await postTo(env, "/api/feedback/diagnostics", { game: "Adv", alloyVersion: "3.0.2", note: "", body: "full log", advanced: true });
  assert.deepEqual(await response.json(), { ok: true, id: 3, emailed: false, replies: false, advanced: true });
  assert.ok(columns(env, "diagnostics").includes("advanced"));
  const list = (await (await get(env, "/api/feedback/diagnostics")).json()).diagnostics;
  assert.deepEqual(list.map((d) => [d.game, d.advanced, d.emailed]), [["Adv", true, 0], ["Plain", false, 0], ["Old", false, 1]]);
  assert.equal((await (await get(env, "/api/feedback/diagnostics/1")).json()).body, "old log");

  // Reading the list is enough to add it, too (the admin page opened before any advanced report arrived).
  const other = olderDatabase();
  assert.equal((await postTo(other, "/api/feedback/diagnostics", { game: "Plain", alloyVersion: "3.0.2", note: "", body: "log" })).status, 201);
  const first = (await (await get(other, "/api/feedback/diagnostics")).json()).diagnostics;
  assert.deepEqual(first.map((d) => [d.game, d.advanced]), [["Plain", false]]);
  assert.ok(columns(other, "diagnostics").includes("advanced"));
  assert.equal((await (await postTo(other, "/api/feedback/diagnostics/export", { ids: [1] }, ADMIN)).json()).reports[0].advanced, false);
});

// MARK: People to tell when donations open

const signUp = (env, body, headers = {}) => postTo(env, "/api/feedback/supporters", body, { "Content-Type": "application/json", ...headers });
const supporterRows = (env) => env.DB.sqlite.prepare("SELECT * FROM supporters ORDER BY created, email").all().map((r) => ({ ...r }));
const supporter = (env, method, body, token = TOKEN) =>
  worker.fetch(new Request("https://flake.co.in/api/feedback/supporters", {
    method, headers: { "Content-Type": "application/json", ...(token ? { Authorization: "Bearer " + token } : {}) },
    body: body === undefined ? undefined : JSON.stringify(body),
  }), env);

test("a sign-up stores the address and the date, nothing else, and never says whether it knew the address", async () => {
  const env = setup();
  const first = await signUp(env, { email: "  Someone@Example.COM ", name: "x" },
    { "CF-Connecting-IP": "203.0.113.77", "X-Forwarded-For": "203.0.113.77", "User-Agent": "TellTaleBrowser/9" });
  assert.equal(first.status, 201);
  const answer = await first.text();
  assert.equal(answer, JSON.stringify({ ok: true }));
  const [row] = supporterRows(env);
  assert.deepEqual(Object.keys(row).sort(), ["created", "email"]);
  assert.equal(row.email, "someone@example.com");
  assert.ok(Math.abs(Date.parse(row.created) - Date.now()) < 5000);

  // The same address again, however it is typed: the same answer, still one row, the first date kept.
  env.DB.sqlite.prepare("UPDATE supporters SET created = '2026-12-01T00:00:00.000Z'").run();
  const again = await signUp(env, { email: "SOMEONE@example.com" });
  assert.deepEqual([again.status, await again.text()], [201, answer]);
  assert.deepEqual([...again.headers].sort(), [...first.headers].sort());
  assert.deepEqual(supporterRows(env), [{ email: "someone@example.com", created: "2026-12-01T00:00:00.000Z" }]);

  // Nothing about the sender is anywhere in the database.
  const tables = env.DB.sqlite.prepare("SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%'").all().map((t) => t.name);
  const everything = JSON.stringify(tables.map((t) => env.DB.sqlite.prepare(`SELECT * FROM ${t}`).all()));
  assert.ok(tables.includes("supporters") && everything.includes("someone@example.com"));
  assert.ok(!everything.includes("203.0.113") && !everything.includes("TellTale"));
  assert.deepEqual(Object.keys(env.DB.sqlite.prepare("SELECT * FROM intake").get()).sort(), ["answers", "bytes", "day", "emails", "reports", "signups"]);
});

test("refuses what isn't an email address", async () => {
  const env = setup();
  const bad = [undefined, null, 5, "", "   ", "plain", "a@b", "a@@b.co", "a@b@c.co", "@b.co", "a@", "a@.co", "a@b.", "a@b..co", "a@-b.co", "a@b-.co",
               "a b@c.co", "a@b .co", "a\u0007b@c.co", "a\nb@c.co", "a\u00a0b@c.co", "a\u200bb@c.co", "a@b.co,c@d.co", "a@b.co;c@d.co", "<a@b.co>",
               "\"a\"@b.co", "a".repeat(65) + "@b.co", "a@" + "b".repeat(MAX_EMAIL - 5) + ".com"];
  for (const email of bad) {
    assert.equal(validEmail(email), null, JSON.stringify(email));
    assert.equal((await signUp(env, { email })).status, 400, JSON.stringify(email));
  }
  assert.equal((await signUp(env, ["a@b.co"])).status, 400);
  assert.equal((await signUp(env, "not json")).status, 400);
  assert.equal((await signUp(env, { email: "a@b.co", more: "x".repeat(2000) })).status, 413);
  assert.equal((await postTo(env, "/api/feedback/supporters", { email: "a@b.co" }, { "Content-Type": "text/plain" })).status, 415);
  assert.equal((await supporter(env, "PUT", { email: "a@b.co" })).status, 405);
  assert.equal(supporterRows(env).length, 0);
  // What is an address, exactly at the longest allowed.
  const longest = "a".repeat(64) + "@" + "b".repeat(MAX_EMAIL - 69) + ".com";
  assert.equal(longest.length, MAX_EMAIL);
  for (const email of ["a@b.co", "first.last+alloy@mail.example.org", "o'neil_99@sub-domain.example.co.in", "\u00fcser@b\u00fccher.example", longest]) {
    assert.equal(validEmail(" " + email.toUpperCase() + "\n"), email.toLowerCase(), email.slice(0, 40));
    assert.equal((await signUp(env, { email })).status, 201, email.slice(0, 40));
  }
  assert.equal(supporterRows(env).length, 5);
});

test("only the token reads, downloads and removes the addresses", async () => {
  const env = setup();
  for (const email of ["one@example.com", "two@example.org", "three@example.net"]) await signUp(env, { email });
  env.DB.sqlite.exec(`UPDATE supporters SET created = '2026-12-15T08:00:00.000Z' WHERE email LIKE 'one%';
    UPDATE supporters SET created = '2026-12-17T08:00:00.000Z' WHERE email LIKE 'two%';
    UPDATE supporters SET created = '2026-12-16T08:00:00.000Z' WHERE email LIKE 'three%';`);

  for (const token of [null, "wrong-token-0123456789abc"]) {
    assert.equal((await get(env, "/api/feedback/supporters", token)).status, 401);
    assert.equal((await get(env, "/api/feedback/supporters/export", token)).status, 401);
    const refused = await supporter(env, "DELETE", { email: "one@example.com" }, token);
    assert.equal(refused.status, 401);
    assert.ok(!(await refused.text()).includes("example"));
  }
  assert.equal((await get({ DB: env.DB }, "/api/feedback/supporters", "")).status, 503);
  assert.equal(supporterRows(env).length, 3);

  const list = await (await get(env, "/api/feedback/supporters")).json();
  assert.deepEqual(list, { total: 3, supporters: [
    { email: "two@example.org", created: "2026-12-17T08:00:00.000Z" },
    { email: "three@example.net", created: "2026-12-16T08:00:00.000Z" },
    { email: "one@example.com", created: "2026-12-15T08:00:00.000Z" }] });

  const file = await get(env, "/api/feedback/supporters/export");
  assert.equal(file.status, 200);
  assert.match(file.headers.get("Content-Type"), /^text\/plain/);
  assert.match(file.headers.get("Content-Disposition"), /^attachment; filename="alloy-supporters-\d{4}-\d\d-\d\d\.txt"$/);
  assert.equal(file.headers.get("Cache-Control"), "no-store");
  assert.equal(await file.text(), "two@example.org\nthree@example.net\none@example.com\n");
  assert.equal((await postTo(env, "/api/feedback/supporters/export", {}, ADMIN)).status, 405);

  // A removal request: the address goes, however it is typed, and can be given again later.
  assert.equal((await supporter(env, "DELETE", { email: " Three@Example.NET " })).status, 200);
  assert.equal((await supporter(env, "DELETE", { email: "three@example.net" })).status, 404);
  assert.equal((await supporter(env, "DELETE", {})).status, 400);
  assert.deepEqual((await (await get(env, "/api/feedback/supporters")).json()).supporters.map((s) => s.email), ["two@example.org", "one@example.com"]);
  assert.equal((await signUp(env, { email: "three@example.net" })).status, 201);
  assert.equal((await (await get(env, "/api/feedback/supporters")).json()).total, 3);
  // Empty is an empty list and an empty file, not an error.
  const empty = setup();
  assert.deepEqual(await (await get(empty, "/api/feedback/supporters")).json(), { total: 0, supporters: [] });
  assert.equal(await (await get(empty, "/api/feedback/supporters/export")).text(), "");
});

test("a day takes only so many sign-ups, known address or not", async () => {
  await withLimits({ signups: 2 }, async () => {
    const env = setup();
    assert.equal((await signUp(env, { email: "not an address" })).status, 400);   // doesn't use up the day
    assert.equal((await signUp(env, { email: "one@example.com" })).status, 201);
    assert.equal((await signUp(env, { email: "two@example.com" })).status, 201);
    const refused = await signUp(env, { email: "three@example.com" }), known = await signUp(env, { email: "one@example.com" });
    assert.equal(refused.status, 429);
    assert.match((await refused.clone().json()).error, /try again tomorrow, or email support@flake\.co\.in/);
    assert.deepEqual([known.status, await known.text()], [429, await refused.text()]);
    assert.deepEqual(supporterRows(env).map((r) => r.email), ["one@example.com", "two@example.com"]);
    // Sign-ups have their own count: reports and answers still arrive, and tomorrow starts again.
    assert.equal((await post(env, { game: "A", worked: true })).status, 201);
    assert.equal((await postTo(env, "/api/feedback/diagnostics", { game: "G", alloyVersion: "3.0.2", note: "", body: "log" })).status, 201);
    env.DB.sqlite.prepare("UPDATE intake SET day = '2000-01-01'").run();
    assert.equal((await signUp(env, { email: "three@example.com" })).status, 201);
  });
  assert.equal(DAILY_LIMITS.signups, 500);
});

test("a database from before sign-ups needs no step: the table and the day's count are added on first use", async () => {
  const env = olderDatabase();
  // The day already has totals from the Worker that was live before.
  assert.equal((await post(env, { game: "A", worked: true })).status, 201);
  assert.equal((await post(env, { game: "B", worked: false })).status, 201);
  assert.deepEqual(columns(env, "intake"), ["day", "reports", "bytes", "emails", "answers"]);

  assert.equal((await signUp(env, { email: "early@example.com" })).status, 201);
  assert.equal((await signUp(env, { email: "early@example.com" })).status, 201);
  assert.deepEqual(supporterRows(env).map((r) => r.email), ["early@example.com"]);
  assert.deepEqual({ ...env.DB.sqlite.prepare("SELECT reports, answers, signups FROM intake").get() }, { reports: 0, answers: 2, signups: 2 });
  // The older totals keep counting in the same row.
  assert.equal((await post(env, { game: "C", worked: true })).status, 201);
  assert.deepEqual({ ...env.DB.sqlite.prepare("SELECT answers, signups FROM intake").get() }, { answers: 3, signups: 2 });
  assert.equal((await (await get(env, "/api/feedback/supporters")).json()).total, 1);

  // Where intake doesn't exist at all yet (no report since the limits were added), a sign-up makes it.
  const bare = olderDatabase();
  bare.DB.sqlite.exec("DROP TABLE intake");
  assert.equal((await signUp(bare, { email: "first@example.com" })).status, 201);
  assert.equal((await post(bare, { game: "A", worked: true })).status, 201);
  assert.deepEqual({ ...bare.DB.sqlite.prepare("SELECT answers, signups FROM intake").get() }, { answers: 1, signups: 1 });
});

test("the admin page has the sign-up list and marks advanced reports", async () => {
  const html = await (await get(setup(), "/api/feedback/admin")).text();
  for (const text of ["People to tell when donations open", "Copy all addresses", "Download", "Advanced", 'data-tab="supporters"', 'id="tab-supporters"']) {
    assert.ok(html.includes(text), text);
  }
});

// MARK: Messages, cards, the automatic reply and view counts (Alloy 3.0.3)

const CHAT_KEY = (n) => "chat" + String(n).padStart(4, "0") + "y".repeat(36);
const put = (env, path, body) => worker.fetch(new Request("https://flake.co.in" + path, { method: "PUT", headers: ADMIN, body: JSON.stringify(body) }), env);
const admin = (env, path, body) => worker.fetch(new Request("https://flake.co.in" + path, { method: "POST", headers: ADMIN, body: JSON.stringify(body) }), env);

test("a player can write to Flake without a report, and only that Alloy reads the answers", async () => {
  const env = setup();
  assert.equal((await postTo(env, "/api/feedback/chats", { key: "short", body: "hi" })).status, 400);
  assert.equal((await postTo(env, "/api/feedback/chats", { key: CHAT_KEY(1), body: "  " })).status, 400);
  const started = await (await postTo(env, "/api/feedback/chats", { key: CHAT_KEY(1), body: "How do I turn on the HUD?", alloyVersion: "3.0.3 (400)", game: "Hades" })).json();
  assert.equal(started.message.from, "player");
  // Stored: the key's hash, never the key, and nothing about the sender.
  const row = { ...env.DB.sqlite.prepare("SELECT * FROM chats").get() };
  assert.deepEqual(Object.keys(row).sort(), ["alloy_version", "answer_id", "created_at", "game", "id", "key_hash", "kind"]);
  assert.equal(row.kind, "direct");
  assert.ok(!JSON.stringify(row).includes(CHAT_KEY(1)));
  // Flake sees it in the inbox, marked as waiting, and answers with a card.
  assert.equal((await get(env, "/api/feedback/inbox", null)).status, 401);
  const waiting = (await (await get(env, "/api/feedback/inbox")).json()).conversations;
  assert.deepEqual(waiting.map((c) => [c.kind, c.id, c.waiting, c.last_body]), [["direct", started.id, true, "How do I turn on the HUD?"]]);
  const card = { type: "setting", setting: "metalHUD", game: "Hades" };
  assert.equal((await postTo(env, `/api/feedback/chats/${started.id}/messages`, { body: "Here it is." })).status, 401);
  assert.equal((await admin(env, `/api/feedback/chats/${started.id}/messages`, { body: "Here it is.", card })).status, 201);
  assert.equal((await admin(env, "/api/feedback/chats/999/messages", { body: "x" })).status, 404);
  // The Alloy with the key reads both messages; another key gets nothing and is told to stop asking.
  const mine = await (await postTo(env, "/api/feedback/replies", { threads: [{ id: started.id, key: CHAT_KEY(1), kind: "chat" }] })).json();
  assert.deepEqual(mine.threads[0].messages.map((m) => [m.from, m.body, m.card || null]),
    [["player", "How do I turn on the HUD?", null], ["flake", "Here it is.", card]]);
  assert.equal(mine.threads[0].kind, "chat");
  const other = await (await postTo(env, "/api/feedback/replies", { threads: [{ id: started.id, key: CHAT_KEY(2), kind: "chat" }] })).json();
  assert.deepEqual([other.threads, other.closedChats], [[], [started.id]]);
  // The same number as a report's conversation is a different conversation.
  const asReport = await (await postTo(env, "/api/feedback/replies", { threads: [{ id: started.id, key: CHAT_KEY(1) }] })).json();
  assert.deepEqual([asReport.threads, asReport.closed], [[], [started.id]]);
  // The player answers; then Flake removes the conversation and it is gone for both.
  assert.equal((await postTo(env, "/api/feedback/replies/send", { id: started.id, key: CHAT_KEY(1), kind: "chat", body: "Thanks" })).status, 201);
  assert.equal((await (await get(env, `/api/feedback/chats/${started.id}`)).json()).messages.length, 3);
  assert.equal((await get(env, `/api/feedback/chats/${started.id}`, TOKEN, "DELETE")).status, 200);
  assert.equal(env.DB.sqlite.prepare("SELECT COUNT(*) AS n FROM chat_messages").get().n, 0);
  assert.equal((await postTo(env, "/api/feedback/replies/send", { id: started.id, key: CHAT_KEY(1), kind: "chat", body: "Still there?" })).status, 404);
});

test("a \"no\" with a reply key can be answered; a \"yes\" and an older Alloy's answer are stored as before", async () => {
  const env = setup();
  assert.deepEqual(await (await post(env, { game: "Old", worked: false, review: "crash" })).json(), { ok: true });
  assert.deepEqual(await (await post(env, { game: "Fine", worked: true, replyKey: CHAT_KEY(3) })).json(), { ok: true });
  const no = await (await post(env, { game: "Broken", worked: false, review: "black screen", replyKey: CHAT_KEY(4), alloyVersion: "3.0.3" })).json();
  assert.ok(no.chat > 0);
  // What is stored about the answer itself: nothing but the two 3.0.3 columns is new, and never the key.
  assert.deepEqual(Object.keys(rows(env)[0]).sort(), ["alloy_version", "created_at", "engine", "game", "id", "review", "worked"]);
  assert.ok(!JSON.stringify(rows(env)).includes(CHAT_KEY(4)));
  assert.equal(env.DB.sqlite.prepare("SELECT COUNT(*) AS n FROM chats").get().n, 1);
  // The list says which answer can be replied to; nothing shows in the inbox until someone writes.
  const listed = (await (await get(env, "/api/feedback/reports")).json()).reports;
  assert.deepEqual(listed.map((r) => [r.game, r.chat, r.alloy_version]), [["Broken", no.chat, "3.0.3"], ["Fine", null, "3.0.2"], ["Old", null, "3.0.2"]]);
  assert.deepEqual((await (await get(env, "/api/feedback/inbox")).json()).conversations, []);
  assert.equal((await (await get(env, "/api/feedback/chats")).json()).chats.length, 0);
  assert.equal((await (await get(env, "/api/feedback/chats?answers=1")).json()).chats.length, 1);
  assert.equal((await admin(env, `/api/feedback/chats/${no.chat}/messages`, { body: "Which Mac is it?" })).status, 201);
  const one = await (await get(env, `/api/feedback/chats/${no.chat}`)).json();
  assert.deepEqual([one.kind, one.game, one.review, one.messages.length], ["answer", "Broken", "black screen", 1]);
  const mine = await (await postTo(env, "/api/feedback/replies", { threads: [{ id: no.chat, key: CHAT_KEY(4), kind: "chat" }] })).json();
  assert.equal(mine.threads[0].messages[0].body, "Which Mac is it?");
  // Removing the answer removes its conversation.
  const id = listed[0].id;
  assert.equal((await get(env, `/api/feedback/reports/${id}`, TOKEN, "DELETE")).status, 200);
  assert.equal(env.DB.sqlite.prepare("SELECT (SELECT COUNT(*) FROM chats) + (SELECT COUNT(*) FROM chat_messages) AS n").get().n, 0);
});

test("cards: Flake's offer something, a player's only say what was used, and both are checked", async () => {
  assert.deepEqual(validateCard(undefined, "flake"), { card: null });
  assert.equal(validateCard({ type: "engine", backend: "d3dMetal" }, "flake").card, '{"type":"engine","backend":"d3dMetal"}');
  assert.ok(validateCard({ type: "engine" }, "player").error);
  assert.ok(validateCard({ type: "event", action: "applied" }, "player").card);
  assert.ok(validateCard({ type: "event" }, "flake").error);
  assert.ok(validateCard({ type: "run-this" }, "flake").error);
  assert.ok(validateCard("engine", "flake").error);
  assert.ok(validateCard({ type: "settings", changes: { arguments: "x".repeat(MAX_CARD) } }, "flake").error);
  const env = setup();
  const { id } = await (await postTo(env, "/api/feedback/diagnostics", { game: "G", alloyVersion: "3.0.3", body: "log", replyKey: KEY(1) })).json();
  assert.equal((await admin(env, `/api/feedback/diagnostics/${id}/messages`, { body: "Try this.", card: { type: "nope" } })).status, 400);
  assert.equal((await admin(env, `/api/feedback/diagnostics/${id}/messages`, { body: "Try this.", card: { type: "engine", backend: "d3dMetal" } })).status, 201);
  assert.equal((await postTo(env, "/api/feedback/replies/send", { id, key: KEY(1), body: "Switched.", card: { type: "engine", backend: "dxmt" } })).status, 400);
  assert.equal((await postTo(env, "/api/feedback/replies/send", { id, key: KEY(1), body: "Switched G to D3DMetal.", card: { type: "event", action: "applied", about: 1 } })).status, 201);
  const seen = (await (await postTo(env, "/api/feedback/replies", { threads: [{ id, key: KEY(1) }] })).json()).threads[0].messages;
  assert.deepEqual(seen.map((m) => m.card && m.card.type), ["engine", "event"]);
  // An Alloy from before cards reads the same answer: the text is all it needs.
  assert.deepEqual(seen.map((m) => m.body), ["Try this.", "Switched G to D3DMetal."]);
  // One message to many reports can carry a card too.
  const many = await (await admin(env, "/api/feedback/diagnostics/messages", { ids: [id], body: "Please send diagnostics.", card: { type: "diagnostics" } })).json();
  assert.deepEqual(many.sent, [id]);
  assert.equal((await (await get(env, `/api/feedback/diagnostics/${id}`)).json()).messages[2].card.type, "diagnostics");
});

test("diagnostics sent from inside a conversation are noted there, and need its key", async () => {
  const env = setup();
  const chat = await (await postTo(env, "/api/feedback/chats", { key: CHAT_KEY(5), body: "It stutters" })).json();
  const sent = await (await postTo(env, "/api/feedback/diagnostics",
    { game: "Hades", alloyVersion: "3.0.3", body: "log", thread: { id: chat.id, key: CHAT_KEY(5), kind: "chat" } })).json();
  assert.deepEqual([sent.replies, sent.message.card], [false, { type: "report", report: sent.id }]);
  const messages = (await (await get(env, `/api/feedback/chats/${chat.id}`)).json()).messages;
  assert.deepEqual(messages.map((m) => [m.from, m.body]), [["player", "It stutters"], ["player", "Sent diagnostics for Hades."]]);
  // With the wrong key the report is still stored, but no conversation is written in.
  const stray = await (await postTo(env, "/api/feedback/diagnostics",
    { game: "Hades", alloyVersion: "3.0.3", body: "log", thread: { id: chat.id, key: CHAT_KEY(6), kind: "chat" } })).json();
  assert.equal(stray.message, undefined);
  assert.equal((await (await get(env, `/api/feedback/chats/${chat.id}`)).json()).messages.length, 2);
});

test("versions compare by their numbers, and never by guessing", () => {
  assert.deepEqual(versionNumbers("3.0.2 (344)"), [3, 0, 2]);
  assert.equal(versionNumbers("test build"), null);
  assert.ok(olderVersion("3.0.2", "3.0.3") && olderVersion("3.0.2 (344)", "3.0.3") && olderVersion("2.9", "3.0.3") && olderVersion("3.0", "3.0.1"));
  assert.ok(!olderVersion("3.0.3", "3.0.3") && !olderVersion("3.1", "3.0.3") && !olderVersion("3.0.10", "3.0.9"));
  assert.ok(!olderVersion("", "3.0.3") && !olderVersion("dev", "3.0.3") && !olderVersion("3.0.2", ""));
});

test("a report from an older Alloy is answered at once with the update, once the admin page turns that on", async () => {
  const env = setup();
  assert.equal((await get(env, "/api/feedback/settings", null)).status, 401);
  assert.deepEqual((await (await get(env, "/api/feedback/settings")).json()).settings,
    { latestVersion: "", autoReply: false, autoReplyText: "", defaultAutoReplyText: DEFAULT_AUTO_REPLY });
  // Off: nothing is sent.
  const before = await (await postTo(env, "/api/feedback/diagnostics", { game: "A", alloyVersion: "3.0.1", body: "log", replyKey: KEY(1) })).json();
  assert.equal((await put(env, "/api/feedback/settings", { latestVersion: "newest" })).status, 400);
  assert.equal((await put(env, "/api/feedback/settings", { latestVersion: "3.0.3", autoReply: true })).status, 200);
  const old = await (await postTo(env, "/api/feedback/diagnostics", { game: "Hades II", alloyVersion: "3.0.2", body: "log", replyKey: KEY(2) })).json();
  const current = await (await postTo(env, "/api/feedback/diagnostics", { game: "B", alloyVersion: "3.0.3", body: "log", replyKey: KEY(3) })).json();
  const noKey = await (await postTo(env, "/api/feedback/diagnostics", { game: "C", alloyVersion: "2.0", body: "log" })).json();
  const odd = await (await postTo(env, "/api/feedback/diagnostics", { game: "D", alloyVersion: "dev", body: "log", replyKey: KEY(4) })).json();
  const count = (id) => env.DB.sqlite.prepare("SELECT COUNT(*) AS n FROM messages WHERE diagnostic_id = ?").get(id).n;
  assert.deepEqual([before.id, old.id, current.id, noKey.id, odd.id].map(count), [0, 1, 0, 0, 0]);
  const reply = (await (await postTo(env, "/api/feedback/replies", { threads: [{ id: old.id, key: KEY(2) }] })).json()).threads[0].messages[0];
  assert.deepEqual([reply.from, reply.auto, reply.card], ["flake", true, { type: "update", version: "3.0.3" }]);
  assert.ok(reply.body.includes("Alloy 3.0.2") && reply.body.includes("3.0.3") && reply.body.includes("Hades II") && !reply.body.includes("{"));
  // It doesn't count as Flake having answered: the report still shows as unanswered and a first real reply still goes.
  const listed = (await (await get(env, "/api/feedback/diagnostics")).json()).diagnostics.find((d) => d.id === old.id);
  assert.deepEqual([listed.message_count, listed.flake_count], [1, 0]);
  const many = await (await admin(env, "/api/feedback/diagnostics/messages", { ids: [old.id], body: "Looking into it.", skipAnswered: true })).json();
  assert.deepEqual(many.sent, [old.id]);
  // Flake's own wording, with the same blanks.
  assert.equal((await put(env, "/api/feedback/settings", { autoReplyText: "Update to {latest} for {game}." })).status, 200);
  const next = await (await postTo(env, "/api/feedback/diagnostics", { game: "E", alloyVersion: "3.0", body: "log", replyKey: KEY(5) })).json();
  assert.equal(env.DB.sqlite.prepare("SELECT body FROM messages WHERE diagnostic_id = ?").get(next.id).body, "Update to 3.0.3 for E.");
  assert.equal((await put(env, "/api/feedback/settings", { autoReply: false })).status, 200);
  const off = await (await postTo(env, "/api/feedback/diagnostics", { game: "F", alloyVersion: "3.0", body: "log", replyKey: KEY(6) })).json();
  assert.equal(count(off.id), 0);
});

test("Alloy asking about many conversations costs a few queries, not some for each", async () => {
  const env = setup();
  const threads = [];
  for (let n = 1; n <= 20; n++) {
    const { id } = await (await postTo(env, "/api/feedback/diagnostics", { game: "G" + n, alloyVersion: "3.0.3", body: "log", replyKey: KEY(n) })).json();
    await admin(env, `/api/feedback/diagnostics/${id}/messages`, { body: "reply " + n });
    threads.push({ id, key: KEY(n) });
    const chat = await (await postTo(env, "/api/feedback/chats", { key: CHAT_KEY(n), body: "hello " + n })).json();
    threads.push({ id: chat.id, key: CHAT_KEY(n), kind: "chat" });
  }
  let queries = 0;
  const counting = { ...env, DB: { ...env.DB, prepare: (sql) => { queries++; return env.DB.prepare(sql); } } };
  const result = await (await postTo(counting, "/api/feedback/replies", { threads })).json();
  assert.equal(result.threads.length, 40);
  assert.ok(result.threads.every((t) => t.messages.length === 1));
  assert.ok(queries <= 16, `${queries} queries`);
});

test("the notice board counts how often each notice was shown, and nothing about who looked", async () => {
  const env = setup();
  const make = async (title, published = true) => (await (await admin(env, "/api/feedback/notices", { title, body: "text", published })).json()).notice.id;
  const up = await make("Up"), draft = await make("Draft", false);
  assert.equal((await postTo(env, "/api/feedback/notices/views", { ids: [] })).status, 400);
  assert.equal((await postTo(env, "/api/feedback/notices/views", { ids: "all" })).status, 400);
  for (let i = 0; i < 3; i++) assert.equal((await postTo(env, "/api/feedback/notices/views", { ids: [up, draft, up, 999] })).status, 200);
  const shown = (await (await get(env, "/api/feedback/notices", null)).json()).notices;
  assert.deepEqual(shown.map((n) => [n.title, n.views]), [["Up", 3]]);
  const all = (await (await get(env, "/api/feedback/notices/all")).json()).notices;
  assert.deepEqual(all.map((n) => [n.title, n.views]).sort(), [["Draft", 0], ["Up", 3]]);
  // Only numbers are kept.
  assert.deepEqual(Object.keys(env.DB.sqlite.prepare("SELECT * FROM notices").get()).sort(),
    ["body", "created", "id", "pinned", "published", "tag", "title", "updated", "views"]);
  // Past the day's allowance nothing more is counted.
  env.DB.sqlite.prepare("UPDATE intake SET views = ?").run(DAILY_VIEWS);
  await postTo(env, "/api/feedback/notices/views", { ids: [up] });
  assert.equal(env.DB.sqlite.prepare("SELECT views FROM notices WHERE id = ?").get(up).views, 3);
});

test("a database from before 3.0.3 needs no step, and the Worker before it still reads and writes it", async () => {
  const env = setup();
  const columns = (table) => env.DB.sqlite.prepare(`PRAGMA table_info(${table})`).all().map((c) => c.name);
  assert.ok(!columns("messages").includes("card"));
  const { id } = await (await postTo(env, "/api/feedback/diagnostics", { game: "G", alloyVersion: "3.0.2", body: "log", replyKey: KEY(1) })).json();
  assert.equal((await admin(env, `/api/feedback/diagnostics/${id}/messages`, { body: "Hello" })).status, 201);
  assert.ok(columns("messages").includes("card") && columns("messages").includes("auto"));
  // What the Worker before this one runs: it names its columns, so the new ones don't trouble it.
  env.DB.sqlite.prepare("INSERT INTO messages (diagnostic_id, sender, body, created_at) VALUES (?, 'flake', 'old worker', '2026-12-18T00:00:00Z')").run(id);
  assert.deepEqual(env.DB.sqlite.prepare("SELECT id, sender, body, created_at FROM messages WHERE diagnostic_id = ? ORDER BY id").all(id).map((m) => m.body), ["Hello", "old worker"]);
  const seen = (await (await postTo(env, "/api/feedback/replies", { threads: [{ id, key: KEY(1) }] })).json()).threads[0].messages;
  assert.deepEqual(seen.map((m) => [m.body, m.card, m.auto]), [["Hello", undefined, undefined], ["old worker", undefined, undefined]]);
});


test("3.0.3: answers carry Alloy's version and engine, and the Game reports page filters by them", async () => {
  const env = setup();
  await post(env, { game: "Hades", worked: false, review: "Black screen", alloyVersion: "3.0.3", engine: "Alloy Game Engine" });
  await post(env, { game: "Hades", worked: true, alloyVersion: "3.0.3", engine: "D3DMetal" });
  await post(env, { game: "Celeste", worked: false, alloyVersion: "3.0.2", engine: "Alloy Game Engine" });
  await post(env, { game: "Old Game", worked: false, review: "From an older Alloy" });
  await post(env, { game: "Odd", worked: true, alloyVersion: "<script>", engine: "x".repeat(60) });
  const list = async (query) => (await (await get(env, "/api/feedback/reports" + query)).json()).reports;
  assert.equal((await list("")).length, 5);
  assert.deepEqual((await list("?version=3.0.3")).map((r) => [r.game, r.engine]), [["Hades", "D3DMetal"], ["Hades", "Alloy Game Engine"]]);
  assert.deepEqual((await list("?version=3.0.3&engine=D3DMetal")).map((r) => r.worked), [true]);
  assert.deepEqual((await list("?engine=Alloy%20Game%20Engine&worked=0")).map((r) => r.game), ["Celeste", "Hades"]);
  // Answers without a version (before 3.0.3), and one whose version wasn't a version, count by when they were sent:
  // before 17 Dec 2026 8:25 PM IST from 3.0.1, after it from 3.0.2 (flake, 18 Dec).
  assert.deepEqual((await list("?version=none")).map((r) => r.game), []);
  assert.deepEqual((await list("?version=3.0.2")).map((r) => r.game), ["Odd", "Old Game", "Celeste"]);
  await env.DB.prepare("UPDATE reports SET created_at = '2026-12-17T14:54:59.000Z' WHERE game = 'Old Game'").run();
  assert.deepEqual((await list("?version=3.0.1")).map((r) => [r.game, r.alloy_version]), [["Old Game", "3.0.1"]]);
  await env.DB.prepare("UPDATE reports SET created_at = '2026-12-17T14:55:00.000Z' WHERE game = 'Old Game'").run();
  assert.deepEqual((await list("?version=3.0.1")).map((r) => r.game), []);
  assert.deepEqual((await list("?review=1")).map((r) => r.game), ["Old Game", "Hades"]);
  assert.equal((await list("?since=2999-01-01")).length, 0);
  assert.equal((await list("?since=2000-01-01")).length, 5);
  // A filter that isn't one changes nothing and reaches no SQL.
  assert.equal((await list("?version=%27%20OR%201=1")).length, 5);
  const summary = await (await get(env, "/api/feedback/summary?version=3.0.3")).json();
  assert.deepEqual(summary.games.map((g) => [g.game, g.yes, g.no]), [["Hades", 1, 1]]);
  assert.deepEqual(summary.versions.map((v) => [v.value, v.count]).sort(), [["3.0.2", 3], ["3.0.3", 2]]);
  assert.deepEqual(summary.engines.map((v) => v.value).sort(), ["", "Alloy Game Engine", "D3DMetal"]);
});

test("an admin can mark a \"didn't work\" answer as working after an update, and undo it", async () => {
  const env = setup();
  await post(env, { game: "Deadlock", worked: false, review: "Freezes in Settings." });
  await post(env, { game: "Portal", worked: true });
  const put = (id, body, token = TOKEN) => worker.fetch(new Request("https://flake.co.in/api/feedback/reports/" + id,
    { method: "PUT", headers: { Authorization: "Bearer " + token, "Content-Type": "application/json" }, body: JSON.stringify(body) }), env);
  assert.equal((await put(1, { worked: true }, "wrong-token-0123456789")).status, 401);
  assert.equal((await put(1, { worked: "yes" })).status, 400);
  assert.equal((await put(2, { worked: false })).status, 409);   // a player's own "worked" is never turned into "didn't"
  assert.equal((await put(9, { worked: true })).status, 404);

  const changed = await (await put(1, { worked: true })).json();
  assert.equal(changed.worked, true);
  assert.ok(changed.fixed_at);
  let { reports } = await (await get(env, "/api/feedback/reports")).json();
  assert.deepEqual([reports[1].worked, Boolean(reports[1].fixed_at), reports[1].review], [true, true, "Freezes in Settings."]);
  assert.equal((await (await get(env, "/api/feedback/reports?worked=0")).json()).reports.length, 0);
  const { games } = await (await get(env, "/api/feedback/summary")).json();
  assert.deepEqual(games.find((g) => g.game === "Deadlock") && [games.find((g) => g.game === "Deadlock").yes, games.find((g) => g.game === "Deadlock").no], [1, 0]);

  assert.equal((await put(1, { worked: false })).status, 200);
  ({ reports } = await (await get(env, "/api/feedback/reports")).json());
  assert.deepEqual([reports[1].worked, reports[1].fixed_at], [false, null]);
});

// MARK: Who sent it (Alloy 3.1)

test("3.1: answers and diagnostics say whether Alloy sent them by itself, older ones are worked out, and both lists filter by it", async () => {
  const env = olderDatabase();
  // Before 3.1: no field. Alloy's own words tell what it sent by itself.
  await post(env, { game: "Hades", worked: false, review: "Black screen" });
  await post(env, { game: "Hades", worked: false, review: "[Follow-up] The player changed Hades's graphics from Alloy Engine to D3DMetal." });
  await post(env, { game: "Hades", worked: true });
  for (const note of ["Sent automatically: the player answered that Hades didn't run well.", "Crashes in the menu", "",
                      "Sent by itself after a checked test run (advanced diagnostics).",
                      "Sent from Alloy's suggestion after Hades didn't open 3 times in a row."]) {
    assert.equal((await postTo(env, "/api/feedback/diagnostics", { game: "Hades", alloyVersion: "3.0.2", note, body: "log" })).status, 201);
  }
  // Older answers and reports are stored by the statements they always were: neither table gets the column for them.
  assert.ok(!columns(env, "reports").includes("sent_by") && !columns(env, "diagnostics").includes("sent_by"));

  // 3.1 says so, and what it says wins over the words.
  await post(env, { game: "Celeste", worked: false, review: "Stutters", alloyVersion: "3.1", engine: "D3DMetal", sentBy: "player" });
  await post(env, { game: "Celeste", worked: false, review: "[Follow-up] Switched.", alloyVersion: "3.1", sentBy: "automatic" });
  await post(env, { game: "Celeste", worked: true, alloyVersion: "3.1", sentBy: "somebody" });   // not a sender: stored without one
  const sent = await postTo(env, "/api/feedback/diagnostics", { game: "Celeste", alloyVersion: "3.1", note: "Sent automatically: x", body: "log", sentBy: "automatic" });
  assert.deepEqual(await sent.json(), { ok: true, id: 6, emailed: false, replies: false });
  await postTo(env, "/api/feedback/diagnostics", { game: "Celeste", alloyVersion: "3.1", note: "Sent automatically: typed by the player", body: "log", sentBy: "player" });
  assert.ok(columns(env, "reports").includes("sent_by") && columns(env, "diagnostics").includes("sent_by"));
  assert.deepEqual(env.DB.sqlite.prepare("SELECT sent_by FROM reports ORDER BY id").all().map((r) => r.sent_by), [null, null, null, "player", "automatic", null]);

  const reports = async (query = "") => (await (await get(env, "/api/feedback/reports" + query)).json()).reports;
  assert.deepEqual((await reports()).map((r) => [r.id, r.sent_by, r.sent_by_inferred]),
    [[6, "player", true], [5, "automatic", false], [4, "player", false], [3, "player", true], [2, "automatic", true], [1, "player", true]]);
  assert.deepEqual((await reports("?sent=automatic")).map((r) => r.id), [5, 2]);
  assert.deepEqual((await reports("?sent=player&worked=0")).map((r) => r.id), [4, 1]);
  assert.equal((await reports("?sent=%27%20OR%201=1")).length, 6);   // not a sender: no filter, and no SQL
  const summary = await (await get(env, "/api/feedback/summary?sent=player")).json();
  // Only the players' own answers: Hades's follow-up note no longer counts as a "didn't work".
  assert.deepEqual(summary.games.map((g) => [g.game, g.yes, g.no]).sort(), [["Celeste", 1, 1], ["Hades", 1, 1]]);
  assert.deepEqual(Object.fromEntries(summary.sent.map((r) => [r.value, r.count])), { automatic: 2, player: 4 });

  const diagnostics = (await (await get(env, "/api/feedback/diagnostics")).json()).diagnostics;
  assert.deepEqual(diagnostics.map((d) => [d.id, d.sent_by, d.sent_by_inferred]),
    [[7, "player", false], [6, "automatic", false], [5, "player", true], [4, "automatic", true], [3, "player", true], [2, "player", true], [1, "automatic", true]]);
});

test("3.1: the admin page and a database without the column still list everything", async () => {
  // The admin page opened before any 3.1 report: reading adds the column, and every row is worked out.
  const env = olderDatabase();
  await postTo(env, "/api/feedback/diagnostics", { game: "G", alloyVersion: "3.0.2", note: "Sent automatically: y", body: "log" });
  await post(env, { game: "G", worked: false, review: "[Follow-up] z" });
  assert.deepEqual((await (await get(env, "/api/feedback/diagnostics")).json()).diagnostics.map((d) => d.sent_by), ["automatic"]);
  assert.deepEqual((await (await get(env, "/api/feedback/reports?sent=automatic")).json()).reports.map((r) => r.game), ["G"]);
  const html = await (await get(env, "/api/feedback/admin")).text();
  for (const text of ['id="dSent"', 'id="gSent"', "Sent by the player", "Every sender", "<th>Sent</th>"]) assert.ok(html.includes(text), text);
});

// MARK: Privacy: personal details removed on the server
//
// Every name, ID and address below is made up. The home folder is built from parts, so no Mac path is written out here.
const HOME = ["", "Users", "rowan-example"].join("/");

test("privacy: each kind of personal detail an older Alloy left in is removed", () => {
  const cases = [
    // Home folders, the Mac's and Wine's; the shared folder and Wine's own users stay.
    [`Game at ${HOME}/Library/Application Support/Alloy/Games/x.exe`, "Game at ~/Library/Application Support/Alloy/Games/x.exe"],
    [`file://${HOME}/Documents/log.txt`, "file://" + ["", "Users", "<user>"].join("/") + "/Documents/log.txt"],
    ["Z:\\Users\\rowan-example\\AppData\\Local\\Temp", "Z:\\Users\\<user>\\AppData\\Local\\Temp"],
    ["C:\\users\\rowan\\Saved Games C:\\users\\Public\\Documents C:\\users\\crossover\\x", "C:\\users\\<user>\\Saved Games C:\\users\\Public\\Documents C:\\users\\crossover\\x"],
    ["/" + "Users/Shared/Alloy/engine", "/" + "Users/Shared/Alloy/engine"],
    // External drives, often named after their owner.
    ["Library on /Volumes/Rowan Example T7/Games/Hades/Hades.exe", "Library on /Volumes/<drive>/Games/Hades/Hades.exe"],
    ["Z:\\Volumes\\Rowans Drive\\SteamLibrary", "Z:\\Volumes\\<drive>\\SteamLibrary"],
    // Unreal's start of log and crash reporter: computer, user, login, account, machine and crash IDs.
    ["[2026.12.01-10.00.00:000][  0]LogInit: Computer: ROWANS-PC", "[2026.12.01-10.00.00:000][  0]LogInit: Computer: <redacted>"],
    ["[2026.12.01-10.00.00:000][  0]LogInit: User: rowan", "[2026.12.01-10.00.00:000][  0]LogInit: User: <redacted>"],
    ["Computer: ROWAN-WORKSTATION", "Computer: <redacted>"],
    ["LogInit: Display: LoginId:0a1b2c3d4e5f60718293a4b5c6d7e8f9", "LogInit: Display: LoginId:<redacted>"],
    ["EpicAccountId: f9e8d7c6b5a49382716f5e4d3c2b1a09", "EpicAccountId: <redacted>"],
    ["LogCrashReportClient: MachineId=00112233445566778899AABBCCDDEEFF", "LogCrashReportClient: MachineId=<redacted>"],
    ["CrashGUID=UECC-Windows-00112233445566778899AABBCCDDEEFF_0000", "CrashGUID=<redacted>"],
    ["Saved\\Crashes\\UECC-Windows-00112233445566778899AABBCCDDEEFF_0000\\CrashContext.runtime-xml", "Saved\\Crashes\\UECC-Windows-<crash>_0000\\CrashContext.runtime-xml"],
    ["MachineName=ROWAN-DESKTOP UserName=rowan", "MachineName=<redacted> UserName=<redacted>"],
    ["<ComputerName>ROWAN-PC</ComputerName><UserName>rowan</UserName><LoginId>0a1b2c3d</LoginId><EpicAccountId>f9e8d7</EpicAccountId><UserName></UserName>",
     "<ComputerName><redacted></ComputerName><UserName><redacted></UserName><LoginId><redacted></LoginId><EpicAccountId><redacted></EpicAccountId><UserName></UserName>"],
    ['"ComputerName"="ROWAN-PC"', '"ComputerName"="<redacted>"'],
    // An Epic game's command line: the sign-in, the name and the account.
    ['-AUTH_LOGIN=unused -AUTH_PASSWORD=a1b2c3d4e5f6 -AUTH_TYPE=exchangecode -epicusername="Rowan Example" -epicuserid=0a1b2c3d4e5f6071 -epiclocale=en',
     '-AUTH_LOGIN=unused -AUTH_PASSWORD=<redacted> -AUTH_TYPE=exchangecode -epicusername="<redacted>" -epicuserid=<redacted> -epiclocale=en'],
    ["https://example.com/oauth/sessions/kill/eg1~abcDEF123.xyz", "https://example.com/oauth/sessions/kill/<redacted>"],
    ["id eyJhbGciOiJIUzI1.eyJzdWIiOiIxMjM0.c2lnbmF0dXJl", "id <redacted>"],
    // Passwords and tokens.
    ['password: hunter2-example, "api_key": "k-123", Authorization: Bearer abc.def', 'password: <redacted> "api_key": "<redacted>", Authorization: Bearer <redacted>'],
    // E-mail addresses, but not Flake's own nor an image's name.
    ["write to rowan.example@example.org or support@flake.co.in; icon@2x.png", "write to <email> or support@flake.co.in; icon@2x.png"],
    // The names macOS gives a Mac.
    ["Host: Rowans-MacBook-Pro.local, ROWANS-MACBOOK-P, Rowans-Mac-mini, Rowans-Mac.local", "Host: <computer>, <computer>, <computer>, <computer>"],
    ["Sent from Rowan's MacBook Air", "Sent from <computer>"],
    // Steam's account and signed-in name, Wine's sound devices.
    ["SteamID 76561198000000001", "SteamID <steamid>"],
    ["User running is Rowan Example", "User running is <redacted>"],
    ["[Software\\\\Wine\\\\Drivers\\\\winecoreaudio.drv\\\\devices\\\\0,ROWAN-HEADSET-0A1B] 1700000000", "[Software\\\\Wine\\\\Drivers\\\\winecoreaudio.drv\\\\devices\\\\0,<device>] 1700000000"],
  ];
  for (const [before, after] of cases) assert.equal(redact(before), after, before);
  assert.equal(redact(null), null);
  assert.equal(redact(""), "");
});

test("privacy: removing is idempotent, and game names and ordinary log lines stay as they were", () => {
  const ordinary = [
    "# Alloy diagnostic report", "Game: Cyberpunk 2077", "Game: Baldur's Gate 3", "Game: Hogwarts Legacy", "Game: Grand Theft Auto V",
    "Game: Marvel's Spider-Man Remastered", "Game: Assassin's Creed Mirage", "Game: The Witcher 3: Wild Hunt",
    "Mac: MacBook Pro (MacBookPro18,3), Apple M1 Pro, 16 GB; also seen on a Mac Studio and a Mac mini", "macOS 15.2 (24C101)",
    "Engine: Alloy Game Engine DirectX 1-12 (3.0.2-4)", "C:\\Program Files (x86)\\Steam\\steamapps\\common\\Cyberpunk 2077\\bin\\x64\\Cyberpunk2077.exe",
    "~/Library/Application Support/Alloy/Steam/steamapps/common/Hades/x64/Hades.exe",
    "LogD3D12RHI: Display: Adapter: Apple M1 Pro, DeviceId: 0x1234, VendorId: 0x106b",
    "[2026.12.01-10.00.00:000][  0]LogInit: Build: ++UE5+Release-5.1-CL-23901901", "err:module:import_dll Library vcruntime140_1.dll not found",
    "Sent automatically: the player said the game ran badly", "[Follow-up] switched engine", "Users can't click Play after the update",
    "C:\\users\\Public\\Documents\\My Games\\Elden Ring",
  ].join("\n");
  assert.equal(redact(ordinary), ordinary);

  const report = [ordinary, `Log: ${HOME}/Library/Logs/Alloy/x.log`, "LogInit: Computer: ROWANS-PC", "MachineId=00112233445566778899AABBCCDDEEFF",
                  "/Volumes/Rowan Example/Games", "rowan@example.net", "token=abc", "Rowans-MacBook-Air.local", '"UserName": "rowan"'].join("\n");
  const once = redact(report);
  assert.notEqual(once, report);
  assert.equal(redact(once), once);
  assert.ok(once.startsWith(ordinary), "every game name and ordinary line is still there");
  for (const gone of ["rowan", "Rowan", "ROWANS", "00112233445566778899AABBCCDDEEFF", "abc"]) assert.ok(!once.split(ordinary)[1].includes(gone), gone);
});

test("privacy: reports from any Alloy are stored, and emailed, without personal details", async () => {
  const sent = [];
  class EmailMessage { constructor(from, to, raw) { Object.assign(this, { from, to, raw }); } }
  const env = { ...setup(), EmailMessage, SUPPORT_EMAIL: { send: async (m) => sent.push(m) } };
  const body = `# Alloy diagnostic report\nGame: Hogwarts Legacy\n[  0]LogInit: Computer: ROWANS-MBP\nLogin: LoginId:0a1b2c3d4e5f60718293a4b5c6d7e8f9\n` +
               `${HOME}/Library/Application Support/Alloy\n/Volumes/Rowan Example/Games\n`;
  assert.equal((await postTo(env, "/api/feedback/diagnostics", { game: "Hogwarts Legacy", alloyVersion: "3.0.2", note: "crash, mail rowan@example.com", body })).status, 201);
  const [row] = env.DB.sqlite.prepare("SELECT game, note, body FROM diagnostics").all();
  assert.equal(row.game, "Hogwarts Legacy");
  assert.equal(row.note, "crash, mail <email>");
  assert.equal(row.body, "# Alloy diagnostic report\nGame: Hogwarts Legacy\n[  0]LogInit: Computer: <redacted>\nLogin: LoginId:<redacted>\n" +
                         "~/Library/Application Support/Alloy\n/Volumes/<drive>/Games");
  const attached = sent[0].raw.split("Content-Transfer-Encoding: base64\r\n\r\n")[2].split("\r\n--")[0].replace(/\r\n/g, "");
  assert.equal(new TextDecoder().decode(Uint8Array.from(atob(attached), (c) => c.charCodeAt(0))), row.body);

  assert.equal((await post(env, { game: "Hades", worked: false, review: `Crashes from /Volumes/Rowan Drive/Hades, I'm rowan@example.com` })).status, 201);
  assert.deepEqual(rows(env).map((r) => [r.game, r.review]), [["Hades", "Crashes from /Volumes/<drive>/Hades, I'm <email>"]]);
});

test("privacy: the admin page cleans stored reports in batches, never deletes one, and a second run changes nothing", async () => {
  const env = setup();
  const insertDiag = env.DB.sqlite.prepare("INSERT INTO diagnostics (created_at, game, alloy_version, note, body) VALUES ('2026-12-10T00:00:00Z', ?, '3.0.2', ?, ?)");
  const dirty = (i) => `Game: Cyberpunk 2077\nLogInit: Computer: ROWAN-PC-${i}\n${HOME}/Library/Logs\nMachineId=00112233445566778899AABBCCDDEE${String(i).padStart(2, "0")}`;
  const clean = "Game: Cyberpunk 2077\nerr:module:import_dll Library vcruntime140_1.dll not found";
  // More dirty rows than one request writes, clean ones between, and one row larger than a request's text budget.
  for (let i = 0; i < REDACT_BATCH.writes + 7; i++) { insertDiag.run("Cyberpunk 2077", "", dirty(i)); insertDiag.run("Hades", "it froze", clean); }
  insertDiag.run("Elden Ring", "rowan@example.com", "x".repeat(REDACT_BATCH.chars) + "\n/Volumes/Rowan Example/Games");
  env.DB.sqlite.prepare("INSERT INTO reports (created_at, game, worked, review) VALUES ('2026-12-10T00:00:00Z', 'Hades', 0, ?)").run(`slow from ${HOME}/Games`);
  env.DB.sqlite.prepare("INSERT INTO reports (created_at, game, worked, review) VALUES ('2026-12-10T00:00:00Z', 'Portal', 1, NULL)").run();
  const before = env.DB.sqlite.prepare("SELECT id, game FROM diagnostics ORDER BY id").all().map((r) => ({ ...r }));

  const redactCall = (body, token = TOKEN) => worker.fetch(new Request("https://flake.co.in/api/feedback/privacy/redact", {
    method: "POST", headers: { "Content-Type": "application/json", ...(token ? { Authorization: "Bearer " + token } : {}) }, body: JSON.stringify(body) }), env);
  assert.equal((await redactCall({ table: "diagnostics", after: 0 }, null)).status, 401);
  assert.equal((await redactCall({ table: "supporters", after: 0 })).status, 400);
  assert.equal((await get(env, "/api/feedback/privacy/redact")).status, 405);

  const run = async (table) => {
    let after = 0, scanned = 0, changed = 0, calls = 0;
    for (;;) {
      const r = await (await redactCall({ table, after })).json();
      calls++; scanned += r.scanned; changed += r.changed; after = r.next;
      if (r.done) return { scanned, changed, calls };
      assert.ok(calls < 50, "it ends");
    }
  };
  const first = await run("diagnostics");
  assert.equal(first.scanned, before.length);
  assert.equal(first.changed, REDACT_BATCH.writes + 7 + 1);
  assert.ok(first.calls >= 3, "split into batches: " + first.calls);
  assert.deepEqual(await run("reports"), { scanned: 2, changed: 1, calls: 1 });

  // Nothing deleted, games' names unchanged, the details gone, and the clean rows exactly as they were.
  assert.deepEqual(env.DB.sqlite.prepare("SELECT id, game FROM diagnostics ORDER BY id").all().map((r) => ({ ...r })), before);
  const stored = env.DB.sqlite.prepare("SELECT game, note, body FROM diagnostics ORDER BY id").all();
  assert.equal(stored[0].body, "Game: Cyberpunk 2077\nLogInit: Computer: <redacted>\n~/Library/Logs\nMachineId=<redacted>");
  assert.equal(stored[1].body, clean);
  assert.ok(!stored.some((r) => /ROWAN|rowan|Rowan Example|00112233/.test(r.note + r.body)));
  assert.equal(stored.at(-1).note, "<email>");
  assert.ok(stored.at(-1).body.endsWith("\n/Volumes/<drive>/Games"));
  assert.deepEqual(rows(env).map((r) => r.review), ["slow from ~/Games", null]);

  // Idempotent: a second run reads everything again and writes nothing.
  const again = await run("diagnostics");
  assert.deepEqual([again.scanned, again.changed], [before.length, 0]);
  assert.equal((await run("reports")).changed, 0);
  // An empty table is done at once.
  assert.deepEqual(await (await redactCall({ table: "reports", after: 99 })).json(), { table: "reports", scanned: 0, changed: 0, next: 99, done: true });

  const html = await (await get(env, "/api/feedback/admin")).text();
  for (const text of ['id="pRun"', "Remove personal details from stored reports", "No report is deleted", "/privacy/redact"]) assert.ok(html.includes(text), text);
});

// Cloudflare's database refuses any LIKE or GLOB pattern longer than 50 bytes ("LIKE or GLOB pattern too complex"),
// which a local SQLite allows: the Diagnostics list once failed live this way. No query may hold a longer one.
test("no LIKE or GLOB pattern is longer than Cloudflare's database allows", async () => {
  const { readFileSync } = await import("node:fs");
  const source = readFileSync(new URL("./worker.js", import.meta.url), "utf8");
  const long = [...source.matchAll(/\b(?:LIKE|GLOB)\s+'((?:[^']|'')*)'/g)]
    .map((m) => m[1]).filter((pattern) => Buffer.byteLength(pattern) > 50);
  assert.deepEqual(long, []);
  const built = [...source.matchAll(/\b(?:LIKE|GLOB)\s+'\$\{/g)];
  assert.deepEqual(built.map((m) => m[0]), [], "a LIKE pattern built from a list; check its length by hand");
});
