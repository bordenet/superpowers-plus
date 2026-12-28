# glab command reference

> Companion to `skill.md`. Install walkthrough, auth, and command reference.

---

## Install glab

Check your host's CLI installation guide for the supported packages. After
installation, reopen the terminal and run `glab version`.

### Linux

Use the package manager for your distribution. The first two commands require
a configured repository that supplies `glab`. Choose one install method.

| Environment | Command |
|-------------|---------|
| Debian or Ubuntu | `sudo apt install glab` |
| Fedora or RHEL | `sudo dnf install glab` |
| Snap | `sudo snap install glab` |

If no package is available, download the matching binary from the upstream CLI
release page, verify the published checksum, and place it on your `PATH`.
Avoid piping remote installation scripts into a root shell.

### macOS

**Recommended (Homebrew):**

```bash
brew install glab
glab version
```

Update later: `brew upgrade glab`

**No Homebrew:** download a macOS binary from the upstream CLI release page, put it on your `PATH`, and run `glab version`.

**Apple Silicon vs Intel:** Homebrew and release binaries handle both; use the arch that matches the machine if downloading manually.

### Windows

Pick **one** shell context and stick to it (PowerShell, Git Bash, or WSL). Install `glab` into that environment's `PATH`.

**Option A — winget (PowerShell, native Windows):**

```powershell
winget install -e --id GLab.GLab
```

Open a **new** terminal, then `glab version`. If `glab` is not recognized, the installer may not have updated `PATH` — add the install directory to the user Path (or use Scoop/binary). Do not use bare `winget install glab` (wrong package).

**Option B — Scoop (PowerShell):**

```powershell
scoop install glab
glab version
```

**Git Bash:** install via winget/scoop on the Windows side; Git Bash inherits `PATH` if the installer updated it (restart Git Bash after install).

---

## Authenticate

For the hosted service, accept the default host at login. For a self-managed
instance, use the hostname from the clone URL, such as `forge.example.org`.

### 1. Confirm the host

Use `glab config get host` to check the current default. For a one-off login
to another host, pass `--hostname` directly. Set a new default only on request.

### 2. Create a personal access token (PAT) — or use OAuth device flow

**OAuth device flow (no PAT required):** For interactive setup, `glab auth login` can authenticate via browser-based OAuth if your instance has configured OAuth application support:

```bash
glab auth login --hostname "<hostname>" --device
glab auth status
```

Use PAT if: you need non-interactive (CI) auth, the instance doesn't support OAuth, or you need fine-grained scope control. Use OAuth device flow if: you prefer not to manage a PAT or the instance supports it.

**PAT (non-interactive / CI):**

Create a PAT in the target instance's user settings at
`https://<hostname>/-/user_settings/personal_access_tokens`.

**Minimum required scopes:** `api` for write operations (MR creation, CI triggers, variable writes); `read_api` for read-only work. Do **not** list both — `api` is a superset of `read_api`. Granting both is redundant and misleads users toward over-privileged tokens.

User copies the token once (starts with `glpat-` on many instances). **Never paste tokens into chat logs** if avoidable; prefer interactive login on their machine.

**SAML SSO:** If `glab auth status` succeeds but API calls return 403, authorize the token for SSO in the access token settings. Older self-managed instances may use `/-/profile/personal_access_tokens`.

### 3. Log in

**Interactive (easiest in a clone with a configured remote):** `glab` can suggest hosts from `git remote`.

```bash
cd /path/to/project
glab auth login
```

**Non-interactive:** Supply the token via standard input. Use a secret file
that only the current user can read. Keep the token out of command arguments,
logs and shell history.

```bash
glab auth login --hostname forge.example.org --stdin < /path/to/token.txt
```

```powershell
Get-Content token.txt | glab auth login --hostname forge.example.org --stdin
```

Run `glab auth login --help` to check the keyring options for your version.
Prefer the operating system's secure credential store.

### 4. Verify

```bash
glab auth status
glab auth status --hostname forge.example.org
glab api user
```

For all configured hosts: `glab auth status --all`

### 5. Environment variables (CI / automation)

Run `glab help` to see the host and token variables for your installed
version. Store tokens in the CI secret store. Confirm the intended host with
`glab auth status --hostname <hostname>` before submitting a job.

### Re-auth / logout

```bash
glab auth logout --hostname "<hostname>"
glab auth login
```

### Troubleshooting auth

| Symptom | What to try |
|---------|-------------|
| `glab: command not found` | Reinstall; open new terminal; confirm `PATH` (Windows winget: often need new terminal or manual Path entry) |
| `401` / `403` / invalid token | New PAT with correct scopes; `glab auth login` again |
| `403` after valid `glab auth status` (SAML instances) | Authorize the PAT for SAML at `https://<host>/-/user_settings/personal_access_tokens` then retry — this is separate from auth login |
| SSL/TLS errors on self-hosted instance | The instance may use an internal CA. Options: (a) add the CA cert to your system trust store (recommended); (b) ask the administrator to fix the certificate chain. |
| Wrong instance | `glab config get host`; set with `glab config set host <host> --global` |
| Works in terminal, fails in AI agent | Agent sandbox blocked network — rerun with network enabled |
| `glab repo view` fails outside clone | Use `-R group/subgroup/repo` or `cd` into a clone with the expected `origin` |

---

## AI agent / restricted shell environments

Many IDE agents run shell commands in a **network-restricted sandbox**. `glab` uses HTTPS for almost everything (`auth status`, `mr`, `ci`, `api`, etc.). Sandbox failures often look like **403 Forbidden**, timeouts, or connection errors even when the user's PAT and config are valid.

**When running `glab` from an agent:**

1. Use a shell with **outbound network** enabled when the host supports it.
2. If auth or API calls fail only inside the agent, **re-run `glab auth status` with network enabled** before telling the user to log in again.
3. Do not assume auth is broken based on a single sandboxed attempt.

Interactive terminals (user's own shell) are unaffected.

---

## Targeting a repository

Inside a clone, glab infers the project from **`git remote`** (usually `origin`). From any directory, target explicitly:

```bash
glab mr list -R group/subgroup/repo-name
glab ci status -R group/repo-name

glab mr list -R https://forge.example.org/group/repo-name
```

**Listing projects:** `glab repo list` shows the authenticated user's accessible repos. For faster, filterable results:

```bash
glab api "projects?membership=true&per_page=50"
```

---

## Merge requests

```bash
glab mr list [--state opened|closed|merged|all]
glab mr view "{<id> | <branch>}"
glab mr create [--fill]
glab mr create --title "T" --description "D" --label bugfix
glab mr create --draft
glab mr create --reviewer "<username>"
glab mr create --target-branch "<branch>"
glab mr approve "{<id> | <branch>}"
glab mr merge "{<id> | <branch>}" [--squash] [--rebase] [--remove-source-branch]
glab mr checkout "{<id> | <branch>}"
glab mr diff "{<id> | <branch>}"
glab mr update "{<id> | <branch>}" --title "new title"
glab mr close "{<id> | <branch>}"
glab mr note "<id>" -m "comment text"
```

---

## CI/CD pipelines

```bash
glab ci list
glab ci status
glab ci view [branch]
glab ci run
glab ci lint
glab ci trace "[<job-id>|<job-name>]"
glab ci retry "<job-id>"
glab ci cancel "<job-id>"
glab ci artifact "<refName>" "<jobName>"
glab api "projects/:id/jobs/<job-id>/play" -X POST
```

---

## CI/CD variables

> ⚠️ **`glab variable set` silently overwrites existing values with no confirmation.** Run `glab variable get <key>` first.

```bash
glab variable list
glab variable get "<key>"
glab variable set "<key>" "<value>"
glab variable set "<key>" "<value>" --masked --protected
glab variable delete "<key>"          # ⚠️ PERMANENT
glab variable list --group "<group-path>"
glab variable set "<key>" "<value>" --group "<group-path>"
```

> ⚠️ `--masked` does NOT protect secrets at the API layer — masked only suppresses output in CI job logs.

---

## Repositories / projects

```bash
glab repo view [repo]
glab repo clone [group/repo] [dir]
glab repo list
glab repo create [path]
```

---

## Releases

```bash
glab release list
glab release create "<tag>" --name "Release name" --notes "description"
glab release create "<tag>" --ref "<branch-or-commit>"
glab release view "<tag>"
glab release upload "<tag>" "<file>"
glab release delete "<tag>"   # ⚠️ PERMANENT — does NOT delete the git tag
```

---

## Issues

```bash
glab issue list [--state opened|closed|all]
glab issue view "<id>"
glab issue create --title "T" --description "D"
glab issue close "<id>"
glab issue note "<id>" -m "comment"
glab issue update "<id>" --label bug
```

---

## API (raw)

```bash
glab api "<endpoint>"
glab api "projects?membership=true&per_page=50" --paginate
```

> ⚠️ `--paginate` issues synchronous page-by-page requests; may trigger rate limits on large instances. Add `sleep 1` between pages for large-scale automation.

**POST with JSON body:**

```bash
printf '%s' '{"key":"val"}' | glab api <endpoint> -X POST --input -
```

---

## Useful flags

| Flag | Meaning |
|------|---------|
| `-R <repo>` | Target project (`namespace/project`, `group/subgroup/project`, or full project URL) |
| `--web` | Open in browser |
| `--fill` | MR title/description from branch and commits |
| `--masked` | Mask a CI variable |
| `--protected` | Protect a CI variable |

---

## Confirm the project remote

```bash
git remote -v
glab repo view
```

If `glab repo view` succeeds, the current directory is linked to a project that glab recognizes.
