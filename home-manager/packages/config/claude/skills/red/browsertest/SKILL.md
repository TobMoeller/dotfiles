---
name: browsertest
description: Browser test of a ticket's change against the running app of its worktree — `wt app up` brings the app up (own database, simple, --full behind traefik or --workers with queues), playwright-cli runs the cases derived from the DoD, every result is checked from the page's own evidence (URL, requests, status codes, text), screenshots and protokoll.md go into the ticket's work-log folder, `wt app down` cleans up. Optional and expensive; /work offers it when the change shows only in a browser and runs it on Tobias' `browsertest`. Use when Tobias asks for a browser test, a click-through or screenshots of a change (e.g. "browsertest", "teste das im Browser", "mach Screenshots vom Login-Link", "/work RTM-1234 browsertest").
argument-hint: "[<TICKET>] [--full|--workers] [--data <snapshot>]"
model: opus
effort: medium
allowed-tools: Read Grep Glob Write Edit Bash(wt app:*) Bash(playwright-cli:*) Bash(php artisan tinker:*) Bash(env MAIL_MAILER=log php artisan tinker:*) Bash(git status:*) Bash(git diff:*) Bash(git log:*) Bash(git rev-parse:*) Bash(mkdir:*)
---

# Browser test (red / work)

A real browser against the ticket's own running app, so that what only the
browser shows (start order of the SPA, redirects, what a dialog does with
the backend's answer) is seen before the PR. It found a real bug in
RTM-4224 (a guest start that raced the first navigation). Everything that
can be a script is `wt app`; this skill is the part that cannot.

**It is expensive** — a PHP server or a compose stack, a frontend build, a
browser per case — and the machine is not fast. Run it only on Tobias'
word, keep the cases few and sharp, and always end with `wt app down`.

Store: `~/code/knowledge/work-log/<repo>/<TICKET>/browsertest/` (screenshots,
`protokoll.md`, seed scripts). Nothing of it goes into the repo.

## 1. Pick the mode and the data

| Mode | Command | When |
|---|---|---|
| simple | `wt app up` | default: pages, forms, redirects, login by password or link. No websocket, no Keycloak login. |
| full | `wt app up --full` | the case needs live updates (websocket), the Keycloak login or the real host name. Needs the service-router running; Keycloak only when the worktree's redirect URI is registered in the realm — otherwise say so and test without it. |
| workers | `wt app up --workers` | the case needs a job, the scheduler or the RabbitMQ listener to run. Exclusive across all stacks: refused while another stack runs workers (`--wait` queues up). Only when Tobias asked for it or the case cannot be seen otherwise. |

Data:
- `wt app dumps` lists the snapshots. A snapshot that fits the case (for
  example one with organisations, connector and card terminals) →
  `--data <name>`: it replaces the app database and runs the branch's newer
  migrations on top. Otherwise the default seeds an empty database.
- Ticket-specific records (a user, an organisation in a certain state, a
  login link) come from a tinker script you write to
  `browsertest/seed.php`, built from the same actions or factories the
  ticket's code and tests use, deleting its own earlier records first so a
  rerun gives the same state. Run it with `env MAIL_MAILER=log php artisan
  tinker <path>`. Values that expire (a link valid for 60 s) are created
  right before the case that uses them, by a second small script that
  prints the value.
- `--fresh` only when the database is in a state you cannot repair with the
  seed script.

Never let a case change a shared external system: Keycloak users, S3
buckets, RabbitMQ, the CRM, the remote dev namespace. Such a case is not
run; name it in the protocol as „nicht im Browser geprüft, weil …".

## 2. Cases

From the ticket's DoD and `## Gleichlaufende Pfade` (in /work from
`ticket.md`), each as one sentence of what the user does and what they
must see. Add the edges a browser shows and a test does not: the second
click, the back button, a slow script (`run-code` with a delayed route),
a guest versus a logged-in user. Three to eight cases; each extra case
costs a browser.

## 3. Run each case

One playwright-cli session per case, named `<ticket>-<n>` (`-s=rtm4224-1`):
a fresh profile like a private window, and no collision with another
worker's browser. **Never `close-all` or `kill-all`** — they close other
sessions' browsers too.

- `playwright-cli -s=<s> open <url>`; wait for the SPA with
  `eval "new Promise(r => setTimeout(() => r(location.href), 2000))"` or
  until `find "<text>"` matches, never a blind fixed sleep alone.
- **Decide pass or fail from evidence, not from the look**: `eval
  "location.href"`, `requests` (method, path, status), `eval "fetch('/api/…',
  {headers:{Accept:'application/json'}}).then(r => r.status)"`, `find
  "<text>"`, `cookie-list`, `console`. Write the evidence into the
  protocol row.
- Screenshot where the result is visible to a person:
  `playwright-cli -s=<s> screenshot --filename=<store>/browsertest/<n>-<kurz>.png`,
  then look at it with Read before you cite it.
- `playwright-cli -s=<s> close` at the end of the case.

Expected noise, not findings: `userinfo` 401 when the app starts as a guest;
in simple mode the blocked websocket connection (no websocket server, CSP).

A probe in the code to confirm a cause (one line, rebuilt with `wt app
down` and `up`) is allowed; revert it with `git checkout -- <file>`
before you go on, and say so in the protocol. The fix itself is the
loop's work, not yours.

## 4. Protocol

`browsertest/protokoll.md`, in German, Schreibregeln of the work skill's
`kriterien.md`:

```
# <TICKET> · Browser-Test · <YYYY-MM-DD>

Stand: <Branch-Kopf sha> · Modus <simple|full|workers> · Daten <Seed | Snapshot <name> | seed.php> · Adresse <url>.

| # | Fall | Netzwerk | Ergebnis | Screenshot |
|---|---|---|---|---|
| 1 | <was der Nutzer tut> | <Anfragen mit Status> | <was zu sehen ist, ok/Fehler> | `1-<kurz>.png` |

Nicht im Browser geprüft: <Fall, weil …>   ← nur wenn es solche gibt

## Funde
**<Titel>.** Hergang von außen nach innen mit `file:line`, was falsch abbiegt, Folge.
```

## 5. Finish

`wt app down` (also after a failure). In /work every failed case becomes a
Befund with Quelle `Browser` (the work skill says how); outside /work give
Tobias the findings in the chat, Hergang first, and the path of the
protocol.
