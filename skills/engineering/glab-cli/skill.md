---
name: glab-cli
disable-model-invocation: true
source: superpowers-plus
augment_menu: true
auto_invoke: false
description: Install and authenticate glab or use it to manage merge requests, CI pipelines, variables and issues or call the project API. Includes installation and authentication for hosted and self-managed instances.
summary: "Use when: installing glab, signing in, or working with merge requests, pipelines, variables, issues or API endpoints via glab."
triggers:
  - "glab"
  - "glab cli"
  - "glab mr"
  - "glab pipeline"
  - "glab ci"
  - "glab api"
  - "glab variable"
  - "glab issue"
  - "glab auth"
  - "self-hosted glab"
  - "install glab"
  - "set up glab"
  - "authenticate glab"
  - "setup glab"
  - "configure glab"
  - "glab not found"
  - "glab auth login"
  - "glab mr list"
  - "glab mr view"
anti_triggers:
  - "gh pr"
  - "github cli"
  - "github pull request"
  - "azure devops"
  - "bitbucket"
coordination:
  group: engineering
  order: 1
  requires: []
  enables: []
  escalates_to: []
  internal: false
composition:
  produces: []
  consumes: [user-intent]
  capabilities: [glab-http-api]
  priority: 50
  optional: false
  requires_all: false
---

# glab CLI

> **Announce at start:** "I'm using the **glab-cli** skill for merge requests and project operations."

**Do not use for:** GitHub (`gh`), Azure DevOps, or Bitbucket workflows.

---

## Agent setup walkthrough

When `glab` is missing or auth fails, walk the user through these steps **in order**. Ask which OS they use (macOS vs Windows) before giving install commands. Run checks yourself when you have shell access (with **network enabled**).

| Step | Check / action | Success signal |
|------|----------------|----------------|
| 1 | `glab version` | Prints a version (e.g. `glab 1.x.x`) |
| 2 | Install glab if step 1 fails | See [Install glab](reference.md#install-glab) for their OS |
| 3 | `git --version` | Git installed (needed for clone context and `glab auth login` remote detection) |
| 4 | Confirm the host from the clone URL or ask the user | Hostname only, such as `forge.example.org` |
| 5 | For a self-managed host, pass `--hostname <host>` to `glab auth login` | The login prompt names the expected host |
| 6 | Complete `glab auth login` on that host | See [Authenticate](reference.md#authenticate) for device login or token input |
| 7 | `glab auth status` (add `--hostname <host>` if self-managed) | Shows logged in as their user |
| 8 | `cd` into a project clone; `glab repo view` | Resolves project from `origin` |
| 9 | Smoke test: `glab mr list` or `glab api user` | API works end-to-end |

---

For install, auth, MR, CI, variables, issues, API, and repo command reference, see **[reference.md](reference.md)**.

---

## Failure Modes

| Failure | Fix |
|---------|-----|
| `403` after valid `glab auth status` | SAML SSO: authorize the PAT at `https://<host>/-/user_settings/personal_access_tokens` then retry |
| SSL/TLS error on self-hosted instance | Install the trusted internal CA or have the administrator repair the certificate chain |
| `glab variable set` overwrites a live secret | Always `glab variable get <key>` first; `set` has no confirmation prompt |
| API returns partial results from large org | Add `--paginate` to `glab api` calls; default `per_page=20` silently truncates |
| `glab ci trace` hangs on long-running job | Use Ctrl-C to interrupt; trace resumes from the current position on next run |
| `CI_JOB_TOKEN` in a CI pipeline returns 403 | `CI_JOB_TOKEN` has restricted scope — cannot manage variables or most project API endpoints; use a PAT stored as a masked CI variable instead |
| Project access token vs. PAT confusion | Project access tokens are scoped to one project, created under `Settings > Access Tokens` (not user settings); PATs work across projects. `glab auth login` supports both, but project access tokens cannot be used for user-level API calls like `glab api user`. |

## Reference

- Check the installed version with `glab version` and find available commands with `glab help`.
- Inspect the flags on this machine with `glab auth login --help` or `glab mr list --help`.
- For upgrade instructions, see [Install glab](reference.md#install-glab).
