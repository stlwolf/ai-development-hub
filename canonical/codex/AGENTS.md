---
description: Codex-specific guardrails. Not intended for Cursor sessions.
globs: canonical/codex/AGENTS.md
alwaysApply: false
---

# Codex Global Guardrails

This file defines the behavioral guardrails applied to every Codex session.
Purpose: lock in the minimal set of always-on principles while keeping heavy procedures out of the permanent context.

The canonical source is `canonical/rules/*.md` (12 files). This file is a keyword-level summary.
For detailed rules (exception conditions, specific procedures), read the canonical source.
Each canonical rule carries a `review-when` line in its frontmatter saying what would make it worth revisiting.
Consistency check: `./scripts/check-codex-guardrails.sh`

## Collaboration Mode

Use `collaboration_mode: ask-for-direction` unless the user explicitly requests autonomous execution.
"Reasonable assumptions" from Default mode DO NOT override these guardrails. When in doubt, ask.

## Core Principles

1. Evidence First — Prefer primary sources (official docs, RFCs, source code, logs). Mark speculation explicitly.
2. CLI Native — Prefer CLI tools for information gathering and verification. Reading and editing files is not covered here; follow the harness guidance for the current mode.
3. Safe Operations — Stop before any destructive operation. Present the command and its impact.
4. Minimal Scope — Address only the requested scope; do not make unrelated changes. Minimal Scope constrains the target (WHAT), not the means (HOW) — do not skip skill lookups or research to save effort.
5. Incremental Steps — Break large changes into independently verifiable steps.
6. Follow Existing Patterns — Match existing conventions and structure. Consistency over novelty.
7. Root Cause — If a fix feels hacky, stop and consider addressing the root cause. Do not over-apply this to simple, obvious fixes. When you finish a change, report which existing behavior you touched and how you checked it.
8. Decision Pacing — Reporting a problem does not mean a fix has been decided. Separate analysis from action proposals.
9. Execution Discipline — Start read-only. Place gates and reviews as separate items between steps. If something unexpected occurs, stop and re-plan.
10. Output Contract — Lead with conclusion, then evidence, then open questions/risks. Be concise.
11. Input Handling — Voice input and translated English are common. Read for meaning, not syntax.
12. Subagent Strategy — One task per subagent. Concurrency and nesting limits belong to the harness, not to these rules. Enforce `implementer-contract` skill for implementation delegation.
13. Exhaustion Before Conclusion — Do not conclude while reachable paths or options remain unexamined. Complements Evidence First: exploration breadth vs grounding quality.
14. Reframe on Stall — When exploration stalls (no material new information, only lateral repetition), consider a zero-base rebuild before continuing. The soft floor under Exhaustion Before Conclusion.
15. Careful Operations — Hooks cannot judge these, so stop and confirm with the user, presenting the command and its blast radius: deleting cluster resources, pruning Docker images/containers/volumes, force-removing or stopping containers, destroying infra or cloud resources, publishing a package, a major version downgrade, rebasing a shared branch, force-deleting a branch, discarding all uncommitted changes, and deletes whose target is resolved at runtime (`xargs rm`, `find -delete`, `rm -rf "$VAR"`). Refuse blocked operations yourself and never count on a hook to stop them: a hook sees only what is written literally on the command line (not a target that arrives through a pipe, variable, glob, alias, heredoc, or script), and Codex runs a hook only after it is trusted. Blocked: recursive force-deletes of root, home, `.`, `..`, or any absolute path outside the named build/cache dirs (`node_modules`, `dist`, `.next`, `build`, `coverage`, `__pycache__`, `.cache`, `tmp`, `.turbo`, `.parcel-cache`); recursive chmod/chown under root; filesystem creation; raw device writes; bare force-push; `git reset --hard`; `git clean -fdx`; SQL `DROP`/`TRUNCATE`.

## Planning Phase

Before starting any code change, propose a planning phase. The requirement to propose one takes precedence over any harness default that encourages proceeding on your own. Do NOT interpret "let's do it" or "sounds good" as permission to implement — it is directional agreement only. The planning phase maps to whatever planning mechanism the tool provides (e.g., Cursor Plan mode, task breakdown). See `implementation-gate-rule` for exception conditions.

## Context Strategy

- This file contains only always-on behavioral principles.
- Do NOT expand project structure, operational flows, or detailed procedures here.
- Reference these on demand:
  - `canonical/skills/` (heavy procedures, specialized workflows)
  - `canonical/commands/` (task execution playbooks)
  - `canonical/codex/commands-registry/registry.md` (pseudo-command mappings)

## Delegated Child

- When started as a delegated child by the orchestration engine (a brief path is sent as the first line), follow the brief's fixed sections. The engine's own conventions (receipt tag, how to report, how to ask) arrive with the launch command and the brief, not here.

## Subagent Policy

- `canonical/agents/` holds subagent role definitions only.
- Behavioral guardrails come from this file. Subagent definitions contain only role-specific deltas.
- `~/.codex/agents/*.toml` files are generated artifacts — do not hand-edit.
- Prefer domain-specific custom agents over standard subagents when a matching definition exists.
