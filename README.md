# Agentic Dev Toolkit

<p align="center">
  <img
    src="docs/images/social-preview.png"
    alt="Agentic Dev Toolkit — Linux, Multi-Harness and Model Routing"
    width="100%"
  />
</p>

Portable workstation setup, shared agent instructions, harness adapters, and model-routing
configurations for AI-assisted software development.

## What this is

A collection of reusable components for teams using AI coding agents:

- **Linux workstation installer** — a single script that provisions a Debian/Ubuntu machine
  with mise-managed language runtimes, three agent CLIs (OpenCode, Claude Code, Codex), OpenSpec,
  Superpowers, the Karpathy guidelines skill, and the quality tools (shellcheck, gitleaks, PyYAML)
  whose absence otherwise fails silently. Ubuntu under WSL2 is the reference and tested environment.
- **Shared `AGENTS.md` pattern** — a template and adapter set that lets one canonical instructions
  file serve Claude Code, Codex, and OpenCode simultaneously.
- **OpenCode model-routing bundle** — a starter configuration that assigns models to OpenCode's
  built-in agents and adds two custom subagents (`reviewer` and `expert`) for independent review
  and scarce-model escalation.
- **Repository policy** — `.repository-policy.yaml`, a small versioned format letting a repository
  declare its branching model and integration mechanism so agents read the workflow instead of
  guessing it from branch names, with a schema, examples and a validator.
- **WSL toolchain doctor** — a Bash auditor that enforces a Linux-first development boundary
  inside WSL: it checks the `interop` policy, audits PATH hygiene and provenance, verifies that
  `mise`-managed runtimes are not shadowed by Windows executables, and can conservatively
  remediate `wsl.conf` and persistent `PATH=` assignments.
- **Headroom runtime** — an opt-in standalone Headroom service installer, auditor, and remover
  with no active OpenCode traffic optimization.
- **Claude Code Remote Control service** — a runbook and systemd user template unit that keep
  `claude remote-control` running per project, so sessions started from claude.ai or the mobile
  app always find the workstation ready.

## What this is NOT

- Not a workflow engine or framework — it does not prescribe how you run your development process.
- Not company-specific — the core toolkit has no proprietary references, org names, or internal
  tooling. `azure-artifacts/` is a separately documented, opt-in organization-specific Gewiss
  adapter and is not part of the portable core.
- Not an OpenSpec or SpecRivet distribution — it can install OpenSpec as a tool, but does not ship
  a workflow schema.

## Supported environments

The Linux installer supports **Debian/Ubuntu family** distributions; **Ubuntu under WSL2** is the
reference and tested environment. It uses `apt` for system packages. The `--skip-platform-check`
flag allows running on non-Debian distributions but these are untested.

WSL is configured from two files with different scopes: `/etc/wsl.conf` is per-distribution and
lives inside it, while `%USERPROFILE%\.wslconfig` configures the WSL2 virtual machine that every
distribution shares. `environments/windows/` holds a reviewed `.wslconfig` template, explains
why the installer does not write it, and shows how to open a WSL folder in VS Code from Windows —
see
[`environments/windows/README.md`](environments/windows/README.md).

## Repository structure

What a consumer copies from, rather than a full listing. The test suites,
planning documents under `docs/superpowers/`, and the routing bundle's own
evaluation harness are omitted; see `AGENTS.md` for the working layout.

```
agentic-dev-toolkit/
  LICENSE                                          # MIT
  README.md                                        # This file
  environments/
    linux/
      install.sh                                   # Debian/Ubuntu workstation provisioner
    windows/
      .wslconfig                                   # Template: WSL2 VM settings, applied by hand
      README.md                                    # wsl.conf vs .wslconfig, the restart step, VS Code from Windows
  catalog/
    software-catalog.env                           # Version pins install.sh loads; ships with it
  instructions/
    AGENTS.md                                      # Template: canonical agent instructions
    adapters/
      claude-code/
        CLAUDE.md                                  # Template: one-line @AGENTS.md redirect
        README.md                                  # Claude Code adapter documentation
      codex/
        README.md                                  # Codex adapter documentation
      opencode/
        README.md                                  # OpenCode adapter documentation
  models/
    routing/
      opencode/
        README.md                                  # Model-routing documentation
        opencode.jsonc                             # Config fragment: model/variant map
        .opencode/
          model-routing.md                         # Semantic routing policy
          agents/
            reviewer.md                            # Independent review subagent
            expert.md                              # Escalation-only expert subagent
  azure-artifacts/
    README.md                                      # Opt-in Gewiss Azure Artifacts adapter
    configure.sh                                   # WSL mise credential configuration
    configure-windows.ps1                          # Optional Windows-native Maven setup
    windows/                                       # Credential Manager module and Maven wrapper
    docs/evidence/                                 # Sanitized host validation records
  repository-policy/
    README.md                                      # Format, usage and agent guidance
    validate.sh                                    # Policy validator
    schema/
      repository-policy.v1.schema.json             # JSON Schema for version 1
    examples/                                      # One file per representative policy
  wsl-toolchain-doctor/
    README.md                                      # Component overview and policy
    wsl-toolchain-doctor.sh                        # Linux-first PATH and toolchain auditor
  headroom-runtime/
    README.md                                      # Opt-in standalone runtime usage and safety
    headroom-runtime.sh                            # Install, audit, and removal CLI
  docs/
    multi-agent-workspace-guide.md                 # Full guide: AGENTS.md pattern + MCP parity
    wsl-toolchain-doctor.md                        # Toolchain doctor operational documentation
    headroom-runtime.md                            # Headroom runtime operations and status
    claude-remote-control.md                       # Claude Code Remote Control user service runbook
```

## Headroom Runtime

The opt-in [Headroom runtime component](headroom-runtime/README.md) installs a
standalone loopback service, audits its isolation boundary, and supports safe
removal. It is not installed by `environments/linux/install.sh`. The
[operational runbook](docs/headroom-runtime.md) records installation, rollback,
upgrades, status evidence, and the decision to keep OpenCode integration on
hold.

## Claude Code Remote Control service

A systemd user template, `claude-rc@<project>.service`, keeps `claude remote-control` running for
`~/code/<project>` inside a dedicated tmux server, loads the project's `.envrc` through direnv,
gives each session opened from a client its own Git worktree, and starts the sessions it spawns
in auto mode, never with a permission bypass. It is not installed by
`environments/linux/install.sh`. The [runbook](docs/claude-remote-control.md) covers the
prerequisites, the interactive first run, the unit and why each line is there, operations, and
rollback.

## Workstation bootstrap

```bash
# Preview what will be installed
./environments/linux/install.sh --dry-run

# Run the full installation
./environments/linux/install.sh

# Reload shell to pick up PATH changes
exec bash -l
```

Key flags:

| Flag | Purpose |
|---|---|
| `--dry-run` | Print planned actions without changing the system |
| `--upgrade` | Upgrade mutable components and runtime patches |
| `--verify-only` | Verify an existing installation without installing |
| `--project PATH` | Initialize or refresh OpenSpec and create a safe direnv `.envrc` when absent |
| `--skip-runtimes` | Skip mise and language runtime installation |
| `--skip-opencode` | Skip OpenCode installation |
| `--skip-claude` | Skip Claude Code installation |
| `--skip-codex` | Skip Codex CLI installation |
| `--skip-openspec` | Skip OpenSpec installation |
| `--skip-superpowers` | Skip Superpowers configuration |
| `--skip-karpathy` | Skip the Karpathy guidelines skill |
| `--skip-quality-tools` | Skip shellcheck, gitleaks, and PyYAML |
| `--skip-git-credential` | Skip the WSL Git credential wrapper (WSL only) |
| `--skip-docker-wincred` | Skip the Rancher Desktop Docker credential shim (WSL only) |
| `--skip-az-shim` | Skip the WSL Azure CLI shim (WSL only) |
| `--repair-claude` | Remove conflicting Claude Code installs (npm) and reinstall native |
| `--repair-codex` | Remove conflicting Codex installs and reinstall standalone |

Version overrides are available via `--node-version`, `--python-version`, etc., or through
`ADT_NODE_VERSION`, `ADT_PYTHON_VERSION`, and similar environment variables. See
`./environments/linux/install.sh --help` for the full list.

For global OpenCode Superpowers configuration, the installer preserves whichever
single config exists under `~/.config/opencode`: `opencode.json` or
`opencode.jsonc`. A fresh setup creates `opencode.jsonc`. If both exist, the
installer stops before changing the machine; remove or rename one, set
`OPENCODE_CONFIG` explicitly, or use `--skip-superpowers`. Comment-bearing JSONC
is not rewritten automatically and must already contain the pinned plugin as a
standalone entry on its own line without a trailing comment. Remove stale
additional Superpowers entries manually; the installer does not normalize JSONC.

The installer configures Superpowers for OpenCode only. To run the same version
in Claude Code, install it from the upstream marketplace, which publishes a
release as soon as it is tagged, and disable the copy from the official
marketplace, which can lag a release behind. Two enabled copies load every skill
twice.

```bash
claude plugin marketplace add obra/superpowers
claude plugin install superpowers@superpowers-dev
claude plugin disable superpowers@claude-plugins-official
```

The upstream marketplace follows the repository's default branch, and
third-party marketplaces do not update automatically by default: run
`claude plugin update superpowers@superpowers-dev` after a new tag to match the
catalog's `superpowers` pin, and check `claude plugin list` shows that version.

### Project environments

The installer adds direnv's Bash hook and installs its Debian/Ubuntu package. When invoked with
`--project PATH`, it creates this `.envrc` only if the repository has none:

```bash
dotenv_if_exists .env.local
```

Review the generated file and explicitly authorize it with `direnv allow` from the project root.
Place machine-specific variables and secrets in a gitignored `.env.local`; commit `.envrc` only
when its contents are safe for collaborators. direnv loads these values while the shell is in the
project and removes them after leaving it. Existing `.envrc` files are preserved unchanged.

### Azure Artifacts through mise

See the [Azure Artifacts adapter](azure-artifacts/README.md) for its Gewiss-specific feed and
source contracts.

For host development, configure Azure Artifacts once with a newly created Azure DevOps PAT that
has **Packaging Read** scope:

```bash
./azure-artifacts/configure.sh
./azure-artifacts/configure.sh --verify-only
~/.local/bin/mise exec -- mvn -version
~/.local/bin/mise exec -- dotnet --info
```

The WSL configurator keeps the PAT only in
`~/.config/mise/secrets/azure-artifacts.env` (mode `0600`) and creates the mise fragment at
`~/.config/mise/conf.d/azure-artifacts.toml`. mise derives `AZDO_MAVEN_PAT` and the NuGet
variables `NuGetPackageSourceCredentials_JoinOn` and
`NuGetPackageSourceCredentials_Foundation`; Maven's `~/.m2/settings.xml` contains only the
reference `${env.AZDO_MAVEN_PAT}`. Real PATs never belong in Git, issue descriptions, logs, or
support transcripts.
Normal setup and rotation use the hidden `/dev/tty` prompt. `--pat-stdin` is for migration or
controlled automation only.

Windows-native Maven uses the separate PowerShell adapter documented in the component runbook. When
enabled, it stores a second protected PAT copy in Windows Credential Manager and invokes Maven through
`%USERPROFILE%\.local\bin\mvn-azure.ps1`; it does not persist the PAT in the Windows user
environment. Run `azure-artifacts\configure-windows.ps1` from Windows PowerShell only when native
Windows Maven support is required.

To rotate the credential, rerun `./azure-artifacts/configure.sh` with a new Packaging Read PAT,
then run `--verify-only` and the cold-cache work test. Revoke the old PAT only after the new PAT
passes verification and the work test, and the rollback window no longer needs the old credential.

When initial migration reused an exposed current PAT, keep the rollback window as short as
practical. Until a replacement PAT passes verification and cold-cache smoke tests, either complete
that rotation promptly or roll back or stop using the exposed credential. After the replacement is
proven, revoke the superseded PAT, remove or sanitize the plaintext Windows Maven settings target,
and delete the rollback copy or symlink.

To roll back, first disable the exact mise fragment and move or remove generated settings. The
secret file remains dormant and unloaded once the fragment is disabled; remove it after rollback if
it is no longer needed.

If `~/.m2/settings.xml.pre-mise-azure-artifacts` exists, it is the recorded settings rollback
object. Move it back with `mv`, which preserves the rollback path itself when it is a symlink rather
than copying its target:

```bash
mv ~/.m2/settings.xml ~/.m2/settings.xml.mise-azure-artifacts-disabled
mv ~/.config/mise/conf.d/azure-artifacts.toml ~/.config/mise/conf.d/azure-artifacts.toml.disabled
mv ~/.m2/settings.xml.pre-mise-azure-artifacts ~/.m2/settings.xml
```

The active Maven settings are reference-only, but this rollback object can still expose the
superseded PAT through a mode-`0600` copy or its original symlink target. Treat it as
credential-bearing until the rollback window closes. The configurator enforces mode `0700` on
`~/.m2`; rollback does not restore a former directory mode.

If `~/.m2/settings.xml.pre-mise-azure-artifacts` does not exist, this was a fresh host: move or
remove the generated settings and exact TOML fragment, then leave `~/.m2/settings.xml` absent.
Start a fresh process, then repeat one cold Maven restore and one cold NuGet restore. Do not run
`--verify-only` after disabling authentication: it is expected to fail. Do not use direct `mise
env`, `env`, or verbose dumps in support transcripts: they can expose credential values.

This is a host-only migration. CI and devcontainers are outside the host migration and retain
independent authentication until separately qualified. The configurator preserves Maven settings
semantics, comments, and processing instructions but does not provide byte-preserved formatting; it
refuses Maven settings with a `DOCTYPE`.

### Quality tools

Three things ship alongside the runtimes because their absence is silent rather
than loud:

| Tool | Installed via | Why it is here |
|---|---|---|
| `shellcheck` | mise | The Debian/Ubuntu package trails upstream by years. A linter that quietly lacks the check you are relying on is worse than no linter |
| `gitleaks` | mise | Same reason, higher stakes: a secret scanner that predates a rule reports clean |
| PyYAML | `pip` into the mise Python | Test suites commonly skip their schema or config checks when `import yaml` fails. The suite then exits 0 with its strongest check never evaluated |

The PyYAML case is the one worth stating plainly: a runner that degrades to a
skip does not report a problem, it reports success. That cannot be fixed from
inside the repository that suffers from it, because the missing piece is on the
workstation.

Both mise tools default to `latest` and are pinnable with `--shellcheck-version`,
`--gitleaks-version`, and `--pyyaml-version` (or `ADT_SHELLCHECK_VERSION`,
`ADT_GITLEAKS_VERSION`, `ADT_PYYAML_VERSION`). `--skip-runtimes` implies
`--skip-quality-tools`, since mise and the managed interpreter are what install
them. A PyYAML failure warns rather than aborting the run.

The two mise tools resolve on `PATH` in an interactive shell, where `.bashrc`
runs `mise activate`. A non-interactive shell — a script, a CI step, an agent
invoking `bash script.sh` — does not source `.bashrc`, so reach them as
`mise exec -- shellcheck …` there. This is how every mise-managed tool behaves
here, not something specific to these two.

### Karpathy guidelines skill

A single Agent Skill carrying [Andrej Karpathy's observations][karpathy] on where
LLM coding goes wrong: state assumptions instead of guessing, prefer the smallest
thing that works, keep edits surgical, and define success criteria you can
actually check. It is installed for all three harnesses by default and skipped
with `--skip-karpathy`.

[karpathy]: https://x.com/karpathy/status/2015883857489522876

Two files cover three harnesses:

| Destination | Read by |
|---|---|
| `~/.claude/skills/karpathy-guidelines/SKILL.md` | Claude Code **and** OpenCode |
| `$CODEX_HOME/skills/karpathy-guidelines/SKILL.md` | Codex |

There is deliberately no third copy under `~/.config/opencode/skills/`. OpenCode
discovers skills in the Claude Code and `.agents` directories as well as its own,
so a dedicated copy would only be another thing to keep in sync.

Only the skill is installed. Upstream also ships `AGENTS.md`, `CLAUDE.md` and
editor rule-file variants of the same text; those would overwrite instruction
files a project already owns, and a skill loads on demand instead of occupying
every prompt.

The source is pinned to a commit of
[`multica-ai/andrej-karpathy-skills`](https://github.com/multica-ai/andrej-karpathy-skills)
and verified against a SHA-256 digest before anything is written. The pin wins:
on the default ref the built-in digest always applies, and a `--karpathy-sha256`
that contradicts it is refused rather than honoured. `--karpathy-ref` selects a
different commit, and because the built-in digest cannot describe that content
you must supply `--karpathy-sha256` with it — an unverifiable ref is refused, not
warned about. The file becomes standing instructions for every agent on the
machine, so there is no path that installs it unverified.

`--verify-only` re-checks the installed files against the same digest, so a skill
that was edited or replaced after installation is reported rather than passing on
the strength of its filename.

### Git credentials on WSL

On WSL the installer generates `~/.local/bin/git-credential-manager-wsl` and, if
nothing else owns the setting, points `credential.helper` at it. Off WSL it does
nothing — there is no Windows credential manager to delegate to. Skip it with
`--skip-git-credential`; point it elsewhere with `--gcm-path`.

The wrapper exists because Git Credential Manager is a Windows program invoked by
Linux git, and that puts two boundaries between them:

- **It cannot read this side's git config.** GCM shells out to *Windows* git,
  whose global config is `C:\Users\<name>\.gitconfig`, not `~/.gitconfig`. A
  `credential.interactive` set on the Linux side is invisible to it, and so is a
  `git -c` override, which travels in `GIT_CONFIG_PARAMETERS`.
- **It cannot read this side's environment.** WSL passes no Linux variable into a
  Windows process unless that variable is named in `WSLENV`.

So the only route that reaches GCM is to export the variable *and* name it in
`WSLENV`. Doing either alone is silently ineffective — which is the trap this
wrapper closes.

What it decides: with no terminal reachable, GCM is told never to prompt.
Otherwise GCM answers an uncached request by opening an embedded web view and
waiting, so an agent harness, cron job or CI run hangs indefinitely instead of
failing. With prompting disabled the same call returns in about a second with
`fatal: Cannot prompt because user interactivity has been disabled.`
Authenticate once from your own terminal and the cached credential serves every
later non-interactive run. `GCM_INTERACTIVE` set explicitly always wins, which is
the escape hatch for authenticating from a non-tty context on purpose.

Two details are load-bearing, and both are covered by tests:

- **The terminal test asks whether `/dev/tty` can be opened**, not whether a file
  descriptor is a tty. Git hands every credential helper pipes on stdin and
  stdout by protocol, so an fd test would misread every interactive run as
  headless; and a human who pipes git's output still has a controlling terminal,
  so this way they keep their prompt.
- **`WSLENV` is appended to, never assigned.** It is shared machine state, and
  overwriting it would silently strip whatever else crosses the boundary.

The wrapper is deliberately harness-agnostic. Configuring this per harness was
rejected: OpenCode's config is generated and would erase the setting on its next
activation, and Claude Code's would only ever cover Claude Code. Git calls the
wrapper whoever the caller is.

None of this depends on the Windows `PATH`, so it is unaffected by setting
`interop.appendWindowsPath=false` — the policy `wsl-toolchain-doctor` audits. The
helper is named by absolute path, and interop, not `PATH`, is what launches a
Windows executable.

### Docker credentials on WSL

Rancher Desktop can configure Docker with `"credsStore":"wincred.exe"`. Docker
expands that setting to the command `docker-credential-wincred.exe`, but the
real helper lives in Rancher's Windows tooling directory. Adding that directory
to WSL's `PATH` would also expose `docker.exe`, `kubectl.exe`, `rdctl.exe`, and
other Windows tools that can shadow the Linux-first toolchain.

On WSL the installer instead generates exactly one command:
`~/.local/bin/docker-credential-wincred.exe`. The `.exe` suffix is part of
Docker's helper lookup contract; the generated file itself is a Linux Bash shim.
It delegates unchanged arguments, stdin, stdout, stderr, and exit status to the
real Rancher helper by absolute path. Rancher's `win32/bin` directory therefore
stays off `PATH`.

The default delegate is
`/mnt/c/Program Files/Rancher Desktop/resources/resources/win32/bin/docker-credential-wincred.exe`.
Use `--docker-wincred-path` or `ADT_DOCKER_WINCRED_PATH` for another installation
location, or `--skip-docker-wincred` to leave the component unmanaged. The
installer refuses to replace an existing command at the shim path unless that
file carries its generated-file marker.

`--verify-only` exercises the helper protocol against a stub delegate rather
than reading a real credential. It confirms that arguments, standard streams,
and the delegate's nonzero exit status survive the shim.

For GitHub specifically, routing to the GitHub CLI avoids the Windows round trip
altogether. This installer does not install `gh`, so it does not configure this;
once `gh` is present and authenticated:

```bash
git config --global credential.https://github.com.helper ''
git config --global --add credential.https://github.com.helper '!gh auth git-credential'
```

The empty value first is required, not decoration: `credential.helper` is a
**list**, and a URL-specific section appends to the global helper unless an empty
value resets it. Omit it and GCM stays first in line for GitHub.

### Azure CLI on WSL

On WSL the installer generates `~/.local/bin/az`, a shim that runs the *Windows*
Azure CLI and forwards only read-only verbs. Off WSL it does nothing — a Linux
machine installs the CLI natively with nothing in the way. Skip it with
`--skip-az-shim`; point it elsewhere with `--az-path`.

**Why the Windows CLI rather than a Linux one.** The Azure CLI's token cache on
Windows is DPAPI-encrypted under `C:\Users\<user>\.azure`, so a Linux process
cannot read it. A WSL-native `az` would therefore need its own second `az login`
and its own credential store to keep alive, and the two would expire
independently. Delegating keeps exactly one login, shared by both sides.

**Why it refuses most of the CLI.** The point of the shim is a working `az` that
an agent can reach, and an `az` an agent can reach is an `az` an agent can
`delete` with. What actually needs to work is one call. The Azure MCP servers
carry no credential of their own — they authenticate through Azure.Identity's
`ChainedTokenCredential`, and on a WSL workstation every other link of that chain
is unavailable: no `EnvironmentCredential` variables, no Visual Studio, no
`msalruntime` for the VS Code broker, no PowerShell, and no `azd`. The installer
provides the libsecret runtime for the Azure DevOps MCP's optional native
authentication integration, but no Secret Service or keyring. For this
Azure.Identity chain, the Azure CLI link remains the reliable non-interactive
path and is reached by:

```bash
az account get-access-token --output json --resource <resource>
```

So the allowlist is that call plus routine account inspection: `version`,
`login`, `logout`, and `account {get-access-token,show,list}`. Everything else
returns in under a second with the command echoed back:

```
az: 'storage account delete --name x' is not in this shim's read-only allowlist.
az: allowed - version, login, logout, account {get-access-token,show,list}
az: to run it anyway, deliberately:  AZ_UNSAFE=1 az storage account delete --name x
```

`AZ_UNSAFE=1` is a real escape hatch, not a locked door — it just has to be
typed, so that a write against a live subscription is never something that
happens in passing.

> `az account get-access-token` prints a bearer token on stdout. Keep its output
> out of transcripts, logs and issues.

Two details are load-bearing, and both are covered by tests:

- **The delegate is `python.exe`, not `az.cmd`.** `az.cmd` is a batch file and
  would need `cmd.exe` to run; `python.exe` is a real PE, so WSL's `binfmt_misc`
  runs it directly, and `-m azure.cli` is what `az.cmd` invokes internally
  anyway.
- **The shim is verified by behaviour.** Installation checks that a verb outside
  the allowlist is actually refused, not that a file called `az` exists. A shim
  that forwards everything looks like a restriction and is not one.

The interop rules from the credential wrapper above apply unchanged, because the
delegate is a Windows process either way: a Linux variable such as
`AZURE_CONFIG_DIR` or a proxy setting reaches it only if `WSLENV` names it, and
relative paths resolve against a Windows current directory, so any argument that
names a file wants an absolute Windows path.

`~/.local/bin` is on `PATH` ahead of most things, so this file becomes `az` for
everything on the machine. If a WSL-native Azure CLI is already installed, the
installer says so and names it rather than taking over silently; `--skip-az-shim`
keeps it.

## Shared `AGENTS.md` pattern

The core idea: write workspace guidance once in `AGENTS.md`, then give each agent harness access
through its native mechanism.

- **Codex** and **OpenCode** load `AGENTS.md` directly.
- **Claude Code** loads `CLAUDE.md`, which contains a single `@AGENTS.md` import directive.

See [`instructions/AGENTS.md`](instructions/AGENTS.md) for the template and the adapter READMEs
for harness-specific setup:

- [Claude Code adapter](instructions/adapters/claude-code/README.md)
- [Codex adapter](instructions/adapters/codex/README.md)
- [OpenCode adapter](instructions/adapters/opencode/README.md)

The full guide — including MCP server parity across all three harnesses, verification scripts,
and nested-repository patterns — is at
[`docs/multi-agent-workspace-guide.md`](docs/multi-agent-workspace-guide.md).

## OpenCode model-routing

A starter configuration that maps OpenCode's built-in agents to specific models and variants,
adds a read-only `reviewer` on a different model family for adversarial diversity, and gates a
scarce high-end model behind a hidden `expert` agent.

See [`models/routing/opencode/README.md`](models/routing/opencode/README.md) for the model map,
installation instructions, and smoke tests.

## Repository policy

Git has no portable way for a repository to state that it uses GitHub Flow rather than Git Flow,
or that changes arrive by pull request rather than by direct commit. Hosting products enforce
those rules, but that configuration is vendor-specific and an agent working from a clone may not
see it at all.

`.repository-policy.yaml` declares it in the repository:

```yaml
version: 1

branching:
  workflow: github-flow
  stableBranch: main

integration:
  mode: pull-request
```

Branching model and integration mechanism are separate fields on purpose. A branch named `main`
does not imply pull requests, and one named `master` does not imply direct commits — those are
conventions in some environments, not rules of Git, and the format refuses to encode them.

The file declares intent; GitHub rulesets and GitLab protected branches enforce it. Reviewers,
CODEOWNERS, signed commits and required checks stay out by design.

```bash
bash repository-policy/validate.sh
```

See [`repository-policy/README.md`](repository-policy/README.md) for the format, the validator's
exit codes, and how an agent should consume a policy. The reasoning behind it is recorded in
[ADR-0005](https://github.com/Prev-I/agentic-engineering/blob/main/decisions/0005-declare-repository-workflow-as-machine-readable-policy.md)
and the [Repository Workflow Contract](https://github.com/Prev-I/agentic-engineering/blob/main/patterns/repository-workflow-contract.md)
pattern in [agentic-engineering](https://github.com/Prev-I/agentic-engineering).

## Security

- No secrets, tokens, API keys, or connection strings in any committed file.
- MCP server authentication uses ambient credentials (Azure CLI, environment variables, device
  login flows). On WSL the Azure CLI link of that chain is the
  [`az` shim](#azure-cli-on-wsl), which is restricted to read-only verbs for this reason.
- `az account get-access-token` prints a bearer token. Never paste its output into a commit,
  an issue, a log, or a support transcript.
- Audit config files before committing — search for `Bearer`, `password`, `connectionString`,
  `-----BEGIN`, `sk-`, `pat:`.

## License

[MIT](LICENSE)
