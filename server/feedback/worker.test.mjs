// node --test server/feedback/worker.test.mjs
import test from "node:test";
import assert from "node:assert/strict";
import worker, { MAX_GAME, MAX_REVIEW, MAX_NOTICE_TITLE, MAX_NOTICE_TEXT, MAX_NOTICE_TAG, DAILY_LIMITS, OTHER_VERSION,
                MAX_DIAGNOSTICS, MAX_ADVANCED_DIAGNOSTICS, MAX_ADVANCED_BYTES, ADVANCED_EMAIL_CHARS, MAX_EMAIL, validEmail } from "./worker.js";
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

test("stores only the game, the answer, the review and the time", async () => {
  const env = setup();
  const response = await post(env, { game: "  Half-Life 2 ", worked: false, review: " Crashes on loading.\r\nEvery time. ", extra: "x" });
  assert.equal(response.status, 201);
  const [row] = rows(env);
  assert.deepEqual(Object.keys(row).sort(), ["created_at", "game", "id", "review", "worked"]);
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

test("a conversation takes at most 30 messages from the player", async () => {
  const env = setup();
  const key = "Z".repeat(43);
  const { id } = await (await postTo(env, "/api/feedback/diagnostics", { game: "G", body: "log", replyKey: key })).json();
  for (let i = 0; i < 30; i++) assert.equal((await postTo(env, "/api/feedback/replies/send", { id, key, body: "m" + i })).status, 201);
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
  assert.deepEqual(Object.keys(shown[0]).sort(), ["body", "created", "id", "pinned", "tag", "title", "updated"]);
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
