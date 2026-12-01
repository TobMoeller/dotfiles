---
name: tooling
description: How improvements to Claude's own tooling (skills, agents, hooks, the /work pipeline, CLAUDE.md, wt and the other scripts in the dotfiles) are handled — never changed by the session that notices them, but reported to the lead, entered in the tooling backlog, decided by Tobias and built by the tooling session. Use when a session notices something about a skill, agent, hook or the pipeline that should change (e.g. "das sollte der Skill anders machen", "der Reviewer übersieht immer X", "verbesser den work-Skill"), and in the tooling session itself to work the backlog ("arbeite das Tooling-Backlog ab", "T4 umsetzen").
argument-hint: "[melden <Anlass> | backlog]"
model: opus
effort: medium
allowed-tools: Read Grep Glob Edit Write ListAgents SendMessage Bash(git status:*) Bash(git diff:*) Bash(git log:*) Bash(git add:*) Bash(git restore --staged:*) Bash(git commit:*)
---

# Tooling (red / work) — improving skills, agents and pipeline

The tooling lives in the dotfiles repo,
`~/code/tobmoeller/dotfiles/home-manager/packages/config/claude/` (skills,
agents, hooks, permissions, `CLAUDE.md`, `PIPELINE.md`) plus the scripts
under `home-manager/packages/scripts/` (`wt`, `wl`, …). Changes there apply
to every running session at once, so they go through one place:

```
any session ──melden──▶ lead ──trägt ein──▶ work-log/tooling/backlog.md
                                                  │ Tobias entscheidet
                                                  ▼
                              tooling session ◀── freigegeben
                              (setzt um, committet, meldet dem Lead)
```

Status per entry: `offen` → `freigegeben` → `erledigt` (with the commit)
or `verworfen`. A wish from Tobias himself (said to the lead, or his
quoted words passed on by a session) is `freigegeben` the moment it is
entered and goes to the tooling session at once, no extra release step.
Only a session's own proposal starts as `offen` and waits for his
decision.

## Any session: report, do not change

You notice that a skill, agent, hook, permission or the pipeline should
behave differently (a rule that led you wrong, a missing check, a gate
that asks too much). **Do not edit the dotfiles yourself**, not even a
one-liner, and not in a subagent. Instead send one message to the lead
(name in `~/code/knowledge/work-log/.lead-session`, confirm in
`ListAgents`):

```
Tooling · <ein Satz Titel>
Anlass: <was passiert ist, Ticket/PR, konkret>
Tobias (Zitat, <Datum>): „<sein Wortlaut>"   ← nur wenn er es selbst will; dann ist es freigegeben
Vorschlag: <was sich ändern soll>
Dateien: <betroffene Dateien unter config/claude/ bzw. scripts/, soweit bekannt>
```

Then go on with your own work. Lead not listed → say so in one line and
name the candidate in your result instead. A subagent never messages the
lead; it names the candidate in its result block, the calling session
reports it.

## Tooling session: work the backlog

Started by the lead (`wt agent --path ~/code/tobmoeller/dotfiles --name
tooling`) or by Tobias.

1. Read `~/code/knowledge/work-log/tooling/backlog.md`. Work the
   `freigegeben` entries in their order, right away; `offen` ones are not
   yours yet. Exception: an entry that changes `CLAUDE.md`, `settings.json`
   or `permissions/` arrives as another session's message, and a session
   may not take such a change from a peer. Ask Tobias once in this space
   (one `AskUserQuestion` with the concrete change), then build it.
2. Before the first change: `git status`. Anything already in the tree
   that no entry covers is not yours — leave it out of your commits and
   mention it to the lead.
3. Per entry: implement exactly its Auftrag. A point the entry leaves open
   (does X belong to it? which of two readings?) goes as a question to the
   lead, not a guess. Where the entry says „prüfen", check it for real
   (read the file, try it) and report what you found.
4. Commit per entry or per theme, never mixed with unrelated changes; split
   a mixed file by hunk (`git apply --cached` with a hunk patch). Short
   lowercase subject in the repo's style, no body, never a
   `Co-Authored-By` or other AI attribution. **Never push** — that is
   Tobias' hand.
5. Set the entry to `erledigt (<sha>)` in the backlog (one line with what
   was done and anything left for Tobias). The work-log is not committed.
6. Message the lead per entry or at the end:
   `Tooling · T<n> erledigt · <sha> · <ein Satz>`, plus `Für Tobias:` with
   anything he has to do himself — a new or removed skill or agent
   directory needs `home-manager switch` (never run it yourself), a hook
   needs its `settings.json` entry, a running session only sees a changed
   `CLAUDE.md` after a restart.
