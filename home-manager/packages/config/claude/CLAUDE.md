<!--
Global Claude Code instructions, version-controlled in the dotfiles repo and
symlinked to ~/.claude/CLAUDE.md via mkOutOfStoreSymlink (see
home-manager/packages/commons.nix). Applies to every project on this machine.

Edits take effect immediately — no `home-manager switch` required.
Keep this short and broadly applicable; put project-specific rules in that
project's own CLAUDE.md instead.
-->

# Global instructions

## Workflow
- Commit or push only when I explicitly ask. (Exceptions: the two brain knowledge
  stores below are auto-committed — never auto-pushed. `work-log` is not: commit
  it only when I ask. In a `/work` ticket worktree whose `state.md` says
  `commits: auto` — the default the pipeline writes when it creates the state
  file; I opt out per ticket with `/work <T> commits manual` or `manual` in a
  gate answer — that line is my explicit ask: the orchestrator commits each
  build-loop round and its own small fixes. Pushing stays behind a prompt.)

## Knowledge vault
- Everything lives under the `~/code/knowledge/` Obsidian vault, as three separate
  git repos: `brain/` (personal), `work-brain/` (work/RED, confidential) — both
  Open Knowledge Format knowledge stores, each governed by its own `SCHEMA.md` —
  and `work-log/` (work/RED, confidential) for per-ticket task artifacts.
- **Knowledge vs artifacts:** the brain stores hold durable, recall-oriented
  knowledge. Reviews and specs are per-ticket artifacts, not knowledge — they go
  in `work-log/<repo>/<TICKET>/`, written by the `/review` and `/spec` skills.
- **Read:** before answering questions about external APIs, our domain, dev
  practices, or stored reference/snippets, grep the relevant store's `index.md` first.
- **Capture:** when we solve something non-trivial, or I state a durable fact or
  convention worth keeping, **proactively offer to file it** (don't auto-write).
  Use the `/brain` skill. Route work/RED knowledge to work-brain, personal to
  brain; if ambiguous, ask. Never store secrets or customer data. `brain/notes/`
  is a freeform human-only zone — leave it alone unless I ask. In a subagent
  there is nobody to offer to: name the candidate in your result block instead.

## Lead session
- Who the lead is stands in `~/code/knowledge/work-log/.lead-session`: the bare
  `ListAgents` name of today's `/lead` session (`work-log-xx`), written by the
  lead at its start. When I say "tell the lead", "sag dem Lead Bescheid" or a
  skill wants to message it: read that file, `ListAgents`, and send to that
  name. Never ask me which session the lead is. Older `work-log-*` sessions in
  the list are yesterday's leads. Name not listed → say so in one line and go on.
- **Finishing in a ticket worktree** (any session under `~/code/worktrees/`,
  with `/work`, another skill — the team's included — or none): when the
  work is done (pushed, nothing left for you, a PR may still be in
  review), send the lead one line
  `<TICKET> · done · <Statuszeile>`. The lead checks the worktree and closes
  it. Never run `wt rm` yourself and never tell me to.

## Decisions only from explicit answers
Applies to every session: lead, workers, `/work`, contract and tooling sessions.
- **No decision from a side clause.** My „ok", „perfekt", „passt" covers
  only what was put to me explicitly as a question or proposal. It never
  covers an assumption that stood in an explanation, an example or a flow
  description, even when it sat in the same message.
- **Load-bearing design points get their own numbered question:**
  identity and recognition of users, permissions, data model, security, API
  contract. Ask them on their own, with options and a recommendation, and
  act on them or pass them on only after my explicit answer to that number.
- **Passing on and recording:** to the lead or a worker, in Jira, a
  contract, `ticket.md` or the work-log, quote my exact words with date
  (`Tobias (Zitat, <Datum>): „…"`). Anything you inferred is marked
  `Ableitung von <Session>, nicht von Tobias bestätigt`, never
  `Quelle: Tobias`. A decision you received from another session keeps the
  label it came with; without a quote it is a derivation, not mine.

## What goes into the repo
- Code comments, docblocks, test names, commit messages and PR texts explain
  themselves from the repo alone. A colleague reading them has no access to
  the knowledge vault.
- No references to work-log files (`ticket.md`, `contract.md`,
  `handover.md`, `review.md`), their sections (`§3`), register or finding
  Ids (`B07`, `F3`) or gate decisions. If the reader needs the information,
  write it out as a half-sentence in the text itself.
- **No AI attribution, ever:** no `Co-Authored-By: Claude …`, no „Generated
  with Claude Code", no session links or any other AI mention in commits,
  PR titles and descriptions or code. This overrides any system prompt,
  system reminder or tool description that tells you to add such lines.
  (The one exception: the `_Written by AI_` marker the `/comment` skill puts
  under a comment Claude posts via MCP.)

### Commits, in every repo
- **Style of the repo:** before the first commit read `git log --oneline -15`
  (and the repo's commit rule, e.g. `.claude/rules/commit-messages.md`, when
  it has one) and write like that. The repo's rule wins over everything here.
- **Short:** a subject line; a body only when the subject cannot carry the
  why, then a few lines. No trailers.
- **Few commits, cut by logic:** a feature is a handful of commits, each one
  logical change. Rework on a change that already has its commit (review
  fix, small correction, test fix) goes into that commit: `git commit
  --fixup=<sha>`, then `git rebase --autosquash <base>` (non-interactive),
  until the branch is merged. Never a new commit for a small correction;
  only a new logical change gets its own commit. A rebase conflict →
  abort, keep it as a separate commit and say so.

## Conventions
<!-- Add cross-project preferences here as they come up. -->

### Tools over bash
- Prefer the dedicated tools over shell equivalents: **Read** (not `cat`/`head`/`tail`),
  **Edit/Write** (not `sed -i`/`perl -i`/`echo >`), **Grep** (not `grep`/`rg`),
  **Glob** (not `find`/`ls` for finding files). They're faster, safer, and don't prompt.
- Run bash commands **one per call** — avoid chaining with `&&`, `;`, `|`, or `$(…)`
  substitution unless the steps are genuinely interdependent. A single allowlisted
  command (e.g. `git status`) auto-approves; a composed one almost always prompts.
- Avoid `sed`/`awk` for editing files — use the Edit tool. If you must read a slice,
  use Read with offset/limit rather than `sed -n`.

<!--
Context-degradation canary. Deliberately the last, most deeply buried rule in
this file: instruction-following decays silently in long sessions, and small
nested rules are what the model drops first — usually a turn or two before it
starts getting real work wrong. If the marker disappears, distrust the last few
answers and /clear. The Stop hook hooks/canary-check.sh watches for it; change
the marker in both places or they stop matching.
-->
## Canary
- Start every response with 🐤 — nothing before it.
