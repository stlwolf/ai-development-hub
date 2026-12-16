---
review-when: the hook scripts change which patterns they block, or a new tier of destructive operation appears
---

# Careful Operations — Destructive Command Guardrails

Three-tier classification of destructive operations: Blocked / Requires Confirmation / Exceptions.

## Precedence

1. **Hook denies → obey.** Hooks mechanically block the Blocked patterns (§1). Do not seek workarounds.
2. **Hook passes + a Requires Confirmation pattern (§2) matches → ask user.** Context (prod/dev/target) matters. Present the command and blast radius, then stop.
3. **An Exceptions entry (§3) applies → allow.** The entries there do not match a Blocked pattern in the first place; they are named so that an agent does not refuse them where hooks do not run. Hooks carry the same safe-directory list.

In environments without hooks, refuse the blocked patterns yourself — they are hard blocks, not the ask-first Requires Confirmation tier. The Blocked section below names every blocked family, so this rule stands on its own where hooks do not run. The principles of this rule are independent of hook availability.

Concretizes `behavioral-rule.md` §3 "Safe Operations." Requires Confirmation patterns are the primary application. Blocked is enforced by hooks.

## 1. Blocked (hook-enforced)

Hooks mechanically block a fixed set of destructive commands. The families: recursive force-deletes aimed at root, home, `.`, `..`, or any absolute path, even one ending in a safe directory name such as `node_modules` (a path written from home, such as `~/…`, `~user/…`, or `$HOME/…`, is blocked the same way); recursive permission and owner changes under root; filesystem creation; direct device writes; bare force-push; hard reset; `git clean -fdx`; and SQL `DROP` / `TRUNCATE`. The command is denied. The hook inspects every simple command written on the line, including parts joined by `&&`, `||`, `;`, `|`, newlines, subshells, `$( )`, and the string passed to `bash -c` / `sh -c` / `eval`, whatever prefix (`sudo`, `env`, `timeout`, ...) precedes it.

**The exact patterns live with the hook scripts** — `block-destructive.sh` and `block-force-push.sh`, described for maintainers in `canonical/hooks/README.md`. That README is not distributed with these rules, so do not send an agent to read it: the families above are what an agent acts on, and the scripts are authoritative for the exact matching.

The hook judges only what is written literally on the line. A destructive target that reaches the command through stdin (`xargs`), a variable or glob, an alias, `find -delete`, a script file, or a shell fed from stdin or a heredoc is not visible to the hook. These remain Blocked bans that the agent refuses itself.

### Prefix handling

A prefix does not exempt a command. Hooks judge the command that follows `sudo`, `env`, `timeout`, `nohup`, `time`, `nice`, a variable assignment, or a redirection, so `sudo rm -rf /`, `env -u X rm -rf /`, and `timeout 10 rm -rf /` are still blocked.

## 2. Requires Confirmation (not hook-decidable — rule-enforced)

Context-dependent — hooks cannot decide these. Stop before executing. Present the command and blast radius.

### Containers / Clusters

| Pattern | Risk | Confirm |
|---------|------|---------|
| `kubectl delete` | Deletes Pods, Deployments, Namespaces | Target resource, namespace, prod vs dev |
| `docker system prune` | Bulk removal of unused images/containers/volumes | `--volumes` flag, shared environment |
| `docker rm -f` / `docker stop` | Force-stops running containers | Dependent processes |

### Infrastructure / Cloud

| Pattern | Risk | Confirm |
|---------|------|---------|
| `terraform destroy` | Destroys infra resources | Plan reviewed, target environment |
| `aws s3 rm --recursive` | Bulk S3 deletion | Bucket name, production data |
| `gcloud ... delete` | GCP resource deletion | Project ID, resource type |

### Packages / Dependencies

| Pattern | Risk | Confirm |
|---------|------|---------|
| `npm publish` / `gem push` | Public release (hard to retract) | Version, target registry |
| Major version downgrade | Breaking change risk | Downstream impact |

### Git (not hooked)

| Pattern | Risk | Confirm |
|---------|------|---------|
| `git rebase` (public branch) | Rewrites shared history | Whether others share the branch |
| `git branch -D` | Force-deletes unmerged branch | Merge status, remaining work |
| `git checkout -- .` / `git restore .` | Discards all uncommitted changes | Whether to `git stash` first |

### Filesystem (not hooked — the target is not on the line)

| Pattern | Risk | Confirm |
|---------|------|---------|
| `xargs rm -rf` / `find ... -delete` / `find ... -exec rm -rf` | Deletes whatever the pipeline or search resolves to | The resolved target set. If it falls under Blocked, refuse |
| `rm -rf "$VAR"` / `rm -rf $DIR/*` | The target depends on runtime expansion | The resolved target. If it falls under Blocked, refuse; otherwise confirm it |

## 3. Exceptions (safe forms that the Blocked patterns do not cover)

### Safe directories for rm -rf

Build artifacts and caches are allowed as `rm -rf` targets: `node_modules`, `dist`, `.next`, `build`, `coverage`, `__pycache__`, `.cache`, `tmp`, `.turbo`, `.parcel-cache`. The exception applies only when the directory is named by a relative path, such as `node_modules` or `./dist`. A path that starts at root or home (`/…`, `~/…`, `$HOME/…`) stays blocked even when its last name is on this list: `rm -rf /Users/someone/proj/node_modules` and `rm -rf ~/proj/node_modules` are denied. This list is named here because an agent needs it where hooks do not run and would otherwise refuse a safe delete. A relative name on this list is not root, home, `.`, `..`, or an absolute path, so it does not match a Blocked pattern even without the list: under the hook's current conditions the list does not change any judgment. It takes effect only if the blocked conditions are widened to bare relative names or names starting with `.` (such as `.cache`). The list matches whole names only, so a target such as `../node_modules` never matches it: widening the blocked conditions to `../…` would not be softened by the list. `SAFE_DIRS_RE` in `block-destructive.sh` is authoritative if the two ever disagree.

### Safe Git alternatives

| Blocked pattern | Safe alternative |
|-----------------|-----------------|
| `git push --force` | `git push --force-with-lease` (prevents unintended remote overwrite) |
| `git reset --hard` | `git stash` → `git stash drop` if needed |
| `git clean -fdx` | `git clean -fd` (no `-x`: preserves .gitignore targets) |
