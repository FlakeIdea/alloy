// Puts admin.html into worker.js, between the ADMIN_HTML markers, as an ASCII-only template literal:
//
//   node server/feedback/embed-admin.mjs           writes worker.js
//   node server/feedback/embed-admin.mjs --check   exits 1 when worker.js doesn't match admin.html
//
// The Worker has to stay one file (it can be pasted into the Cloudflare dashboard), and plain ASCII so a paste
// can't garble it. So the page is written here as an ordinary HTML file and escaped by this script.
import { readFileSync, writeFileSync } from "node:fs";

const BEGIN = "// ADMIN_HTML:begin (made from admin.html by embed-admin.mjs; edit that file, not this block)\n";
const END = "// ADMIN_HTML:end\n";

/** The page as the source of a template literal: backslashes, backticks and ${ escaped, everything else ASCII. */
export function literal(html) {
  let out = "";
  for (let i = 0; i < html.length; i++) {
    const c = html[i], code = html.charCodeAt(i);
    if (c === "\\") out += "\\\\";
    else if (c === "`") out += "\\`";
    else if (c === "$" && html[i + 1] === "{") out += "\\$";
    else if (code > 0x7e || (code < 0x20 && c !== "\n")) out += "\\u" + code.toString(16).padStart(4, "0");
    else out += c;
  }
  return out;
}

export function embedded(worker, html) {
  const from = worker.indexOf(BEGIN), to = worker.indexOf(END);
  if (from < 0 || to < from) throw new Error("worker.js has no ADMIN_HTML markers");
  return worker.slice(0, from) + BEGIN + "const ADMIN_HTML = `" + literal(html.replace(/\r\n?/g, "\n").trimEnd()) + "`;\n" + worker.slice(to);
}

if (import.meta.url === new URL(process.argv[1], "file:").href) {
  const here = (name) => new URL("./" + name, import.meta.url);
  const worker = readFileSync(here("worker.js"), "utf8");
  const next = embedded(worker, readFileSync(here("admin.html"), "utf8"));
  if (process.argv.includes("--check")) {
    if (next !== worker) { console.error("worker.js is out of date: run node server/feedback/embed-admin.mjs"); process.exit(1); }
    console.log("worker.js matches admin.html");
  } else if (next !== worker) {
    writeFileSync(here("worker.js"), next);
    console.log("worker.js updated from admin.html");
  } else console.log("worker.js already matches admin.html");
}
