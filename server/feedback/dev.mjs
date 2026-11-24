// Runs the Worker on this Mac for trying it out: http://127.0.0.1:8787/api/feedback/admin
//
//   ADMIN_TOKEN=<16+ characters> node server/feedback/dev.mjs [database file]
//
// Reports go into the given SQLite file (default: in memory, gone when it stops). Point a test build of Alloy at it
// with ALLOY_FEEDBACK_URL=http://127.0.0.1:8787/api/feedback. Listens on 127.0.0.1 only.
import { createServer } from "node:http";
import worker from "./worker.js";
import { localD1 } from "./local-d1.mjs";

const env = { DB: localD1(process.argv[2] || ":memory:"), ADMIN_TOKEN: process.env.ADMIN_TOKEN || "" };
const port = Number(process.env.PORT || 8787);

createServer(async (incoming, outgoing) => {
  const chunks = [];
  for await (const chunk of incoming) chunks.push(chunk);
  const body = chunks.length ? Buffer.concat(chunks) : undefined;
  const request = new Request(`http://127.0.0.1:${port}${incoming.url}`, {
    method: incoming.method, headers: incoming.headers, body: ["GET", "HEAD"].includes(incoming.method) ? undefined : body,
  });
  const response = await worker.fetch(request, env);
  outgoing.writeHead(response.status, Object.fromEntries(response.headers));
  outgoing.end(Buffer.from(await response.arrayBuffer()));
  console.log(incoming.method, incoming.url, response.status);
}).listen(port, "127.0.0.1", () => console.log(`Alloy game reports on http://127.0.0.1:${port}/api/feedback/admin`));
