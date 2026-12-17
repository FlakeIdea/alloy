# Alloy game reports

After a game closes, Alloy asks **"Did the game work well?"** along the bottom of the Games page. If the player
answers, Alloy sends three things to `https://flake.co.in/api/feedback`:

| Field    | What it is                                        |
| -------- | ------------------------------------------------- |
| `game`   | The game's name in the player's library (≤ 200)    |
| `worked` | `true` for Yes, `false` for No                     |
| `review` | What went wrong, only with No, optional (≤ 2000)   |

The server stores those with the time they arrived. It stores no IP address, no User-Agent and nothing else.

Since Alloy 2.0 the same Worker also takes two more things, both described in Alloy's privacy page:

- **A daily count** (`POST /api/feedback/usage`). Once a day, when Alloy opens, it sends four yes/no answers and its
  version: is this its first count today, this week, this month, ever. The Worker adds 1 to that day's totals and
  stores nothing else: no id, no address, no hardware. Settings › Count my Mac turns it off.
- **Diagnostics the person chooses to send** (`POST /api/feedback/diagnostics`). After Diagnostics runs, Alloy asks
  "Send these details to Alloy?". Only after they click Send does it post the report (Mac model and chip, macOS,
  Alloy's version, the game's settings, engine and environment, findings and the end of the log, with home folders
  and anything like a password removed). The Worker stores it and emails it to support@flake.co.in.
- **Advanced diagnostics.** With Settings › Send advanced diagnostics turned on (it is off unless the
  person turns it on), a report carries `"advanced": true` and much more text: up to 1,500,000 characters and
  1,800,000 bytes, where an ordinary report stops at 450,000 characters. The Worker stores all of it and marks it
  Advanced on the admin page. Its email carries only the first 60,000 characters and says the full report is on the
  admin page, so the mailbox doesn't fill up.
- **Replies** (Alloy 2.1). A report from Alloy 2.1 or later carries a random key that only that Mac keeps; the Worker
  stores the key's SHA-256 hash in `threads`. On the admin page, open a report and write a reply under "Conversation
  in their Alloy". Their Alloy asks for replies (`POST /api/feedback/replies` with the report's number and key) when
  it opens and every 3 hours while a conversation is open, shows them under Messages, and can answer
  (`POST /api/feedback/replies/send`). "They replied" in the Replies column means the player wrote last. Reports from
  older Alloy versions have no key and can't be answered in Alloy. Deleting a report deletes its conversation.

The same Worker also serves two things on flake.co.in itself, described in the site's privacy page:

- **The notice board** on the home page (`GET /api/feedback/notices`).
- **"Tell me when donations open"** on the Support us page (`POST /api/feedback/supporters` with `{"email": "…"}`).
  The Worker stores the address, trimmed and in lower case, with the time it arrived, and nothing else: no IP
  address, no User-Agent. It sends no email; you write to these people yourself, once, when donations open. An
  address that is already on the list gets the same answer as a new one, so nobody can use the form to find out
  whether someone signed up.

This folder is a Cloudflare Worker (`worker.js`) with a D1 database (`schema.sql`). The Worker also serves the page
where you read the reports, `https://flake.co.in/api/feedback/admin`, which is locked with a password.

## Who can see what

| Address                               | Who can use it                                    |
| ------------------------------------- | ------------------------------------------------- |
| `POST /api/feedback`                  | Anyone (that's how Alloy sends answers)            |
| `GET /api/feedback/admin`             | Only with the password. Everyone else gets 401 and sees nothing of the page |
| `GET /api/feedback/reports`, `/summary` | Only with the password                          |
| `DELETE /api/feedback/reports/<id>`   | Only with the password (to remove spam)            |
| `POST /api/feedback/usage`            | Anyone (Alloy's daily count)                       |
| `GET /api/feedback/usage`             | Only with the password: people using Alloy today, this week, this month, Macs counted, downloads |
| `POST /api/feedback/diagnostics`      | Anyone (a report someone chose to send, ≤ 450 KB; ≤ 1.5 MB with `"advanced": true`) |
| `GET /api/feedback/diagnostics`, `GET`/`DELETE …/diagnostics/<id>` | Only with the password       |
| `POST …/diagnostics/<id>/messages`    | Only with the password (your reply)                |
| `POST …/diagnostics/export`           | Only with the password (many reports with their text, for the page's downloads) |
| `POST …/diagnostics/messages`         | Only with the password (one message to many reports) |
| `POST /api/feedback/replies`, `…/replies/send` | Anyone with a report's key (the Mac that sent it) |
| `GET /api/feedback/notices`           | Anyone (the notice board on flake.co.in: published notices only) |
| `GET …/notices/all`, `POST …/notices`, `PUT`/`DELETE …/notices/<id>` | Only with the password (the page's Notice board section: write, edit, take down, remove) |
| `POST /api/feedback/supporters`       | Anyone (the Support us page: an email address to tell when donations open) |
| `GET /api/feedback/supporters`        | Only with the password: `{total, supporters: [{email, created}]}`, newest first |
| `GET /api/feedback/supporters/export` | Only with the password: the addresses as a text file, one on each line |
| `DELETE /api/feedback/supporters`     | Only with the password, with `{"email": "…"}` (someone asked to be taken off) |

The password is the Worker secret `ADMIN_TOKEN`. It must be at least 24 characters; if it is missing or shorter,
the locked addresses refuse everyone (503). When you open the page, your browser asks you to sign in: type anything
as the user name and the token as the password. Scripts can send `Authorization: Bearer <token>` instead.

## The admin page

`https://flake.co.in/api/feedback/admin` has five sections: **Diagnostics**, **Game reports**, **People using Alloy**,
**Notice board** and **Supporters**. Each loads when you open it.

**Diagnostics** lists every report, newest first, with a tick box on each row.

- **Choosing.** Tick rows one by one, hold Shift and tick another to take everything in between, or use the box in the
  bar above the list to tick every report shown. Search (game or "what happened"), Alloy version, replies and "Since"
  narrow the list; the five numbers at the top are shortcuts for the replies filter. Ticks stay when you change the
  filters. **With nothing ticked, the buttons act on every report shown.**
- **Download (.zip)** saves one Markdown file per report (number, date, game, version, what they wrote, the report and
  the conversation) and an `index.csv`. **Download (one file)** puts the same reports into a single Markdown file,
  which is the easier one to paste somewhere. The page fetches the reports in as few requests as possible (about 8 MB
  of report text each) and builds the files in the browser.
- **Message … people** sends one message to every chosen report that can be answered. It tells you how many people get
  it, and how many are left out because their report came from an Alloy before 2.1. "Leave out people I've already
  written to" keeps it to conversations you haven't written in. `{game}` and `{version}` in the text become each
  report's own (there are buttons for both), and a preview shows how it reads for the first person. A message can be
  saved under a name; saved messages stay in that browser only. Send asks once more before it sends. Nobody gets the
  exact same text twice, so sending again after an error is safe. It is one message per report: Alloy keeps no id, so
  someone who sent three reports gets it three times.
- Click a game's name to read one report, answer it, download it or delete it.
- A report sent with advanced diagnostics has an **Advanced** label beside the game's name, in the report's title and
  in the downloads. Type `advanced` in the search to see only those.

**Supporters** is headed "People to tell when donations open": how many people left their address on the Support us
page, and each address with the date. **Copy all addresses** puts them on the clipboard with commas between them,
ready to paste into Bcc; **Download** saves them as a text file, one on each line. **Remove** takes one address off the
list for good, which is how to honour a request sent to support@flake.co.in; it asks once more first. When donations
open, write to them once, in Bcc, and that is all these addresses are for.

The rate limit in step 7 below blocks a network for 10 minutes after 20 requests in a minute, so the page limits itself to
15 a minute and says "Pausing…" at the top when it has to wait.

### Changing the page

The page's source is `admin.html`. The Worker has to stay a single ASCII-only file (it can be pasted into the dashboard),
so after editing `admin.html` run this, which writes the page into `worker.js`; a test fails if you forget:

```bash
node server/feedback/embed-admin.mjs
```

## Setting it up (Cloudflare dashboard, about 10 minutes)

1. **Make the password.** In Terminal:

   ```bash
   openssl rand -hex 24
   ```

   Keep the 48 characters it prints in your password manager. Don't put it in the repository.

2. **Create the database.** Storage & Databases → D1 → Create → name it `alloy-feedback`. Open it → Console, paste
   the one line in `schema.sql`, and press Execute. Then type `/tables` and Execute: `reports` should be listed.
   (`schema.sql` has no comments on purpose: the console joins a paste into one line, so a `--` comment would hide
   everything after it.) `/tables` should list `reports`, `usage`, `diagnostics`, `threads`, `messages`, `notices`,
   `intake` and `supporters`. Already set up before? There is nothing to do: the Worker makes the tables it finds
   missing (`notices`, `intake`, `supporters`) and adds the columns that came later (`diagnostics.advanced`,
   `intake.signups`) the first time it needs them. Pasting the line again does no harm, but it only adds missing
   tables, never a column to a table that is already there. The `reports` table holds `id`, `created_at` (UTC, ISO 8601), `game`, `worked` (1 or 0) and
   `review` (only when `worked` is 0). `usage` holds one total per day, kind and Alloy version; `diagnostics` holds the
   reports people sent.

3. **Create the Worker.** Workers & Pages → Create → Create Worker → name it `alloy-feedback` → Deploy. Then Edit code,
   replace everything with `worker.js`, and Deploy again.

4. **Connect the database.** In the Worker: Settings → Bindings → Add → D1 database. Variable name `DB`, database
   `alloy-feedback`.

5. **Add the password.** Settings → Variables and Secrets → Add → type **Secret**, name `ADMIN_TOKEN`, value: the
   password from step 1.

5b. **Email diagnostics to support** (Alloy 2.0). flake.co.in → Email → Email Routing → enable it, and add
   support@flake.co.in as a verified destination address (Cloudflare can only send to verified addresses). Then in the
   Worker: Settings → Bindings → Add → **Send email**, variable name `SUPPORT_EMAIL`, destination
   `support@flake.co.in`. Optional variables: `SUPPORT_TO` (default support@flake.co.in) and `SUPPORT_FROM` (default
   alloy@flake.co.in, which must be on flake.co.in). Without the binding, reports are still kept and shown on the admin
   page; they just aren't emailed.

5c. **Downloads on the admin page** (optional). The engine download count comes from GitHub's public release counts.
   GitHub refuses many requests from Workers without a login, so add a secret `GITHUB_TOKEN`: on GitHub, Settings →
   Developer settings → Fine-grained tokens → Generate, "Public repositories (read-only)", no permissions needed. For the website's download clicks too, add the variables `GOATCOUNTER_SITE` (e.g. `flake`) and the
   secret `GOATCOUNTER_TOKEN` (GoatCounter → Settings → API, read-only "statistics" permission).

6. **Put it on flake.co.in.** Settings → Domains & Routes → Add → Route: `flake.co.in/api/feedback*`, zone
   `flake.co.in`. The website itself keeps coming from Pages; only addresses under `/api/feedback` go to the Worker.

7. **Slow down guessing and spam** (recommended). flake.co.in → Security → WAF → Rate limiting rules → Create:
   - "Feedback": URI path starts with `/api/feedback`, 20 requests per 1 minute per IP, action Block for 10 minutes.

   The free plan allows one rule, which covers both sending and the admin page.

8. **Turn off request logs** if they're on: in the Worker, Settings → Observability. Logs would hold IP addresses,
   which the privacy page says Flake doesn't keep.

9. **Check it.** Open `https://flake.co.in/api/feedback/admin` in a private window: you should get a sign-in prompt,
   and Cancel should show only "Sign in to see Alloy game reports." Then sign in with the password to see the page.
   From Terminal, a test report:

   ```bash
   curl -i -X POST https://flake.co.in/api/feedback -H 'Content-Type: application/json' -d '{"game":"Test","worked":true}'
   ```

   It should answer `201`. Delete it from the page afterwards.

### Stronger: Cloudflare Access (optional)

For a sign-in with a code sent to your email on top of the password, put Cloudflare Access in front of the page:
Zero Trust → Access → Applications → Add → Self-hosted, domain `flake.co.in`, paths `api/feedback/admin`,
`api/feedback/reports` and `api/feedback/summary` (not `api/feedback` itself, or Alloy can't send). Policy: Allow,
Emails, your address. The free plan covers up to 50 people.

## Changing the password

Workers → `alloy-feedback` → Settings → Variables and Secrets → `ADMIN_TOKEN` → Edit. The old one stops working at once.
To sign out of the page in a browser, close all of its private windows (browsers keep this kind of sign-in until they
close).

## Trying it on this Mac

```bash
node --test server/feedback/worker.test.mjs
```

```bash
ADMIN_TOKEN=$(openssl rand -hex 24) node server/feedback/dev.mjs /tmp/alloy-reports.db
```

The second runs the same Worker with Node's built-in SQLite on `http://127.0.0.1:8787` (this Mac only). A debug build
of Alloy started with `ALLOY_FEEDBACK_URL=http://127.0.0.1:8787/api/feedback` sends its answers there.

Release builds send to `https://flake.co.in/api/feedback`; `scripts/build-app.sh` takes `ALLOY_FEEDBACK_URL` to change
that (empty: the build keeps answers on the Mac and sends nothing).

## Daily limits

The addresses Alloy posts to are open to anyone, so each day (UTC) has a budget, kept as totals in the `intake` table
(made on first use, no database step): 2,000 diagnostics reports, 80 MB of report text (advanced reports count in
full), 200 emails, 5,000 answers to "Did the game work well?", 500 sign-ups on the Support us page (repeats of an
address count too), and 30 different version names in the daily count. Past the reports, text, answers or sign-ups
budget the service answers 429 until the next day; past the emails budget reports are still stored and listed on the
admin page, and the last email of the day says so; past the version names budget further names are counted as
`other`. The numbers are in `DAILY_LIMITS` in `worker.js`. Nothing about the sender is looked at or stored.

