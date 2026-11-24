// node --test server/feedback/worker.test.mjs
import test from "node:test";
import assert from "node:assert/strict";
import worker, { MAX_GAME, MAX_REVIEW } from "./worker.js";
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
    assert.ok(html.includes("Alloy game reports") && !html.includes("Secret Game"));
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
