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
- **Replies** (Alloy 2.1). A report from Alloy 2.1 or later carries a random key that only that Mac keeps; the Worker
  stores the key's SHA-256 hash in `threads`. On the admin page, open a report and write a reply under "Conversation
  in their Alloy". Their Alloy asks for replies (`POST /api/feedback/replies` with the report's number and key) when
  it opens and every 3 hours while a conversation is open, shows them under Messages, and can answer
  (`POST /api/feedback/replies/send`). "They replied" in the Replies column means the player wrote last. Reports from
  older Alloy versions have no key and can't be answered in Alloy. Deleting a report deletes its conversation.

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
| `POST /api/feedback/diagnostics`      | Anyone (a report someone chose to send, ≤ 450 KB)   |
| `GET /api/feedback/diagnostics`, `GET`/`DELETE …/diagnostics/<id>` | Only with the password       |
| `POST …/diagnostics/<id>/messages`    | Only with the password (your reply)                |
| `POST /api/feedback/replies`, `…/replies/send` | Anyone with a report's key (the Mac that sent it) |

The password is the Worker secret `ADMIN_TOKEN`. It must be at least 24 characters; if it is missing or shorter,
the locked addresses refuse everyone (503). When you open the page, your browser asks you to sign in: type anything
as the user name and the token as the password. Scripts can send `Authorization: Bearer <token>` instead.

## Setting it up (Cloudflare dashboard, about 10 minutes)

1. **Make the password.** In Terminal:

   ```bash
   openssl rand -hex 24
   ```

   Keep the 48 characters it prints in your password manager. Don't put it in the repository.

2. **Create the database.** Storage & Databases → D1 → Create → name it `alloy-feedback`. Open it → Console, paste
   the one line in `schema.sql`, and press Execute. Then type `/tables` and Execute: `reports` should be listed.
   (`schema.sql` has no comments on purpose: the console joins a paste into one line, so a `--` comment would hide
   everything after it.) `/tables` should list `reports`, `usage`, `diagnostics`, `threads` and `messages`. Already set
   up before? Paste the line again: it only adds what's missing. The `reports` table holds `id`, `created_at` (UTC, ISO 8601), `game`, `worked` (1 or 0) and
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
