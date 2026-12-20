# WSL Toolchain Doctor

`wsl-toolchain-doctor.sh` enforces a Linux-first development boundary inside WSL, audits PATH hygiene, validates `mise`-managed tool bindings, and can conservatively remediate persistent PATH sources.

Current tool version: `0.5.2`.

## Policy

The expected WSL configuration is:

```ini
[interop]
enabled=true
appendWindowsPath=false
```

Windows processes can still be invoked explicitly, while the Windows PATH is not automatically appended to the Linux PATH.

The effective development PATH must otherwise be Linux-backed. A Windows-backed DrvFs entry is a failure unless its directory is on the launcher allowlist — Rancher Desktop's `resources/resources/linux/bin` and `resources/resources/linux/docker-cli-plugins`, VS Code's `bin`, plus anything added through `WTD_PATH_ALLOW`. The allowlist governs the PATH entry only: tool classification runs independently, so a PE/MZ target still fails, only known container tooling may resolve from the Rancher directories, the final target must be ELF or a Linux script, and managed language runtimes never receive any exception.

## Tool ownership: mise is authoritative

The doctor does **not** require a static global installation of Java, .NET, Python, Maven, or uv.

If `mise` is available, it becomes the toolchain source of truth for the current directory context:

```text
mise ls --current --no-header
        -> which watched tools are configured here

mise which <primary-binary>
        -> executable selected by mise

current PATH
        -> executable this shell would resolve directly
```

The watched mise tool mapping is intentionally small:

| mise tool | Primary binding checked |
| --- | --- |
| `java` | `java` |
| `maven` | `mvn` |
| `python` | `python` |
| `uv` | `uv` |
| `dotnet` | `dotnet` |

The larger command list remains a **collision watchlist**, not a required-tool matrix:

- .NET: `dotnet` plus Windows variant;
- Java/JDK: `java`, `javac`, `jar` plus Windows variants;
- Maven: `mvn`, `mvnDebug`, `.cmd` and `.bat` variants;
- Python: `python`, `python3`, `pip`, `pip3` plus Windows variants;
- uv: `uv`, `uvx` plus Windows variants;
- containers: `docker`, `docker-compose`, `nerdctl`, `kubectl`, `helm` plus Windows variants.

Consequences:

- a tool not configured by mise is not reported as missing;
- a tool configured by mise but not exposed in the current PATH is informational when `mise which` resolves it; this is valid for non-activated shells using `mise exec`;
- if mise itself is Windows-backed, the audit fails and its answers are not trusted;
- if `mise which` selects a Windows-backed target, the audit fails;
- if the current PATH resolves a watched primary binary to a Windows-backed target before the mise target, the audit fails;
- if mise activation is detected and a different Linux binary shadows the mise target, the audit fails;
- if activation is not detected and a different Linux binary is present, the mismatch is informational and explicitly recommends `mise exec` or activation.

The implementation does not need `jq`; it uses the stable first column of `mise ls --current --no-header` and the path returned by `mise which`.

## Layout in this repository

```text
agentic-dev-toolkit/
|-- wsl-toolchain-doctor/
|   |-- README.md
|   `-- wsl-toolchain-doctor.sh
|-- tests/
|   `-- wsl-toolchain-doctor.sh
`-- docs/
    |-- wsl-toolchain-doctor.md
    `-- superpowers/
        |-- plans/2026-09-05-wsl-toolchain-doctor.md
        `-- specs/2026-09-05-wsl-toolchain-doctor-design.md
```

The tool is tracked executable (`100755`); the suite entry point under `tests/`
is `100644` and is always run as `bash tests/wsl-toolchain-doctor.sh`.

The production script requires Bash and normal Linux base utilities such as `grep`, `head`, `od`, `readlink`, `stat`, `install`, `cp`, `mv`, and `mktemp`. It does not require Python, Java, .NET, Node.js, Go, or `jq`.

## Usage

### Audit

```bash
./wsl-toolchain-doctor/wsl-toolchain-doctor.sh audit
./wsl-toolchain-doctor/wsl-toolchain-doctor.sh audit --json
./wsl-toolchain-doctor/wsl-toolchain-doctor.sh audit --probe
```

The audit checks:

1. execution inside WSL;
2. the current `WSLInterop` binfmt handler;
3. effective `[interop]` policy;
4. PATH raw syntax before POSIX colon segmentation;
5. every PATH entry and its backing mount;
6. textual and canonical duplicate entries;
7. nonexistent entries and entries that are files instead of directories;
8. relative and current-directory entries;
9. leaked Windows `C:\...` syntax and `;` separators;
10. literal quotes, unexpanded variable tokens, CR/LF/TAB, and suspicious excessive escaping;
11. all matching candidates in the collision watchlist, including shadowed candidates;
12. symlink final targets, PE/ELF/script magic, and shebang interpreters;
13. suspicious managed-tool wrappers containing explicit Windows executable references;
14. mise ownership and binding for tools configured in the current mise context;
15. startup/environment files that can reintroduce generic Windows paths;
16. the software catalog and install receipt, if one exists: requested-configuration
    and catalog-staleness drift on every audit, plus installed-machine drift
    against a fresh probe when `--probe` is given.

Startup files are parsed as text. They are never sourced or evaluated.

### Explain one command

```bash
./wsl-toolchain-doctor/wsl-toolchain-doctor.sh explain java
./wsl-toolchain-doctor/wsl-toolchain-doctor.sh explain dotnet
./wsl-toolchain-doctor/wsl-toolchain-doctor.sh explain docker
```

`explain` enumerates every candidate for that exact command name in the scanned PATH and reports each final target and format.

It intentionally does not interpret mise configuration. Use `audit` for mise-aware ownership checks.

## PATH hygiene findings

Important effective-PATH codes include:

- `PATH_EMPTY_ENTRY` - warning;
- `PATH_DUPLICATE` - textual duplicate warning;
- `PATH_DUPLICATE_CANONICAL` - distinct spellings resolving to the same existing directory;
- `PATH_ENTRY_MISSING` - warning by default;
- `PATH_ENTRY_NOT_DIRECTORY` - failure;
- `PATH_CURRENT_DIRECTORY` - failure;
- `PATH_RELATIVE_ENTRY` - warning;
- `PATH_WINDOWS_DRVFS` - failure;
- `PATH_WINDOWS_SYNTAX` - Windows drive syntax such as `C:\...`;
- `PATH_WINDOWS_SEPARATOR` - `;` in a WSL PATH;
- `PATH_LITERAL_QUOTE` - quote character leaked into the effective PATH;
- `PATH_LITERAL_VARIABLE` - unexpanded `$HOME`, `${HOME}`, `%USERPROFILE%`, or `%SystemRoot%`;
- `PATH_CONTROL_CHAR` - CR/LF/TAB;
- `PATH_EXCESSIVE_ESCAPE` - suspicious backslash escaping.

The raw-syntax pass runs before colon segmentation, so malformed Windows input is not silently reduced to misleading Linux-looking fragments.

## mise findings

Important codes include:

- `MISE_NOT_AVAILABLE` - informational; no static required-tool matrix is substituted;
- `MISE_LINUX` - mise itself is Linux-backed;
- `MISE_WINDOWS_BACKED` - failure; mise cannot be trusted as source of truth;
- `MISE_QUERY_FAILED` - mise context could not be queried;
- `MISE_TOOL_CONFIGURED` - watched tool present in the current mise context;
- `MISE_TOOL_UNRESOLVED` - configured tool has no resolvable primary executable;
- `MISE_TOOL_LINUX` - mise selected a Linux-backed target;
- `MISE_TOOL_WINDOWS_BACKED` - mise selected a Windows-backed target;
- `MISE_BINDING_OK` - current PATH and mise resolve the same executable;
- `MISE_TOOL_NOT_EXPOSED` - mise resolves the tool but this shell does not expose it;
- `MISE_TOOL_NOT_ACTIVATED` - a different Linux executable is visible and shell activation is not detected;
- `MISE_TOOL_SHADOWED` - active mise context is shadowed by a different Linux executable;
- `MISE_TOOL_SHADOWED_WINDOWS` - current PATH shadows the mise selection with Windows-backed tooling.

## Software catalog and install receipt

`install.sh` loads its version pins from `catalog/software-catalog.env` and, after
a verified install, writes an install receipt recording what it requested and
what it observed installed. The doctor reads both, when present, to run three
comparisons under the `TOOLKIT_` finding domain — none of which is ever a
`FAIL`, because a machine behind on a version is not the same kind of defect
as a Windows PE on `PATH`:

- **A — requested-configuration drift.** Receipt `requested.*` versus the
  toolkit-managed `mise` configuration file. Runs on every `audit`.
- **B — installed-machine drift.** Receipt `installed.*` versus a fresh probe
  of the machine (`mise exec`, `dotnet --list-sdks`, `openspec --version`, each
  bounded by `timeout`). Opt-in via `audit --probe`, because it launches
  subprocesses; without the flag the doctor reports `TOOLKIT_INSTALLED_NOT_PROBED`
  and skips it.
- **C — catalog staleness.** The current catalog versus receipt `requested.*`,
  over the intersection of their keys, so a component the catalog has since
  added or dropped produces no finding either way. A component is reported
  stale only when it is not `skipped=`, not `overridden=`, and neither side is
  `latest`.

Preconditions: no receipt at all yields `TOOLKIT_NOT_PROVISIONED` and all three
comparisons are skipped — a normal state for any machine this toolkit did not
provision. A receipt that fails `adt-kv` validation yields
`TOOLKIT_RECEIPT_UNREADABLE`, likewise skipping all three. No catalog yields
`TOOLKIT_CATALOG_UNAVAILABLE`; comparison C is then skipped, and comparison A
still runs since it does not need the catalog.

`TOOLKIT_*` codes:

- `TOOLKIT_NOT_PROVISIONED` - info; no install receipt found;
- `TOOLKIT_RECEIPT_UNREADABLE` - info; the receipt failed `adt-kv` validation;
- `TOOLKIT_RECEIPT_UNKNOWN_KEY` - info; the receipt names a component the
  catalog no longer pins. That component is excluded from catalog staleness
  (C), but the receipt stays readable and every still-pinned component is
  still compared. Either the pin was retired or the receipt was edited by
  hand; the two are indistinguishable from the receipt alone. Rejecting
  such a receipt would take all three comparisons dark on every provisioned
  machine the moment a pin is retired;
- `TOOLKIT_CATALOG_UNAVAILABLE` - info; the catalog is absent or unreadable, so
  catalog staleness (C) was not checked;
- `TOOLKIT_CONFIG_UNAVAILABLE` - info; the toolkit-managed `mise` configuration
  is absent or unreadable, so requested-configuration drift (A) was not checked;
- `TOOLKIT_CONFIG_OK` - info; comparison A, one or more requested components
  match the `mise` configuration;
- `TOOLKIT_CONFIG_DRIFT` - warn; comparison A, a requested value differs from
  what the `mise` configuration has;
- `TOOLKIT_CONFIG_MISSING` - warn; comparison A, a requested key is absent from
  the `mise` configuration entirely;
- `TOOLKIT_INSTALLED_NOT_PROBED` - info; `audit` ran without `--probe`, so
  installed-machine drift (B) was not checked;
- `TOOLKIT_PROBE_UNAVAILABLE` - info; a probe dependency (`timeout`, `mise`,
  `openspec`) is unusable, or a probe's output could not be parsed into a
  version; that one component was not measured;
- `TOOLKIT_PROBE_TIMEOUT` - info; a bounded probe hit its timeout;
- `TOOLKIT_INSTALLED_OK` - info; comparison B, one or more components match a
  fresh probe of the machine;
- `TOOLKIT_DRIFT_INSTALLED` - warn; comparison B, the machine now reports a
  different version than the receipt recorded as installed;
- `TOOLKIT_PINS_CURRENT` - info; comparison C, one or more components match
  the current catalog;
- `TOOLKIT_STALE_PIN` - warn; comparison C, the catalog now pins a different
  value than was requested;
- `TOOLKIT_NOT_COMPARABLE` - info; comparison C, one or more components were
  excluded from staleness comparison because they are `skipped=`,
  `overridden=`, or pinned to `latest` on either side — named rather than
  silently dropped.

See `docs/superpowers/specs/2026-09-09-software-catalog-design.md`, "Doctor:
three comparisons", for the normative rules.

## Remediation

### WSL configuration only

```bash
./wsl-toolchain-doctor/wsl-toolchain-doctor.sh fix
```

Only `/etc/wsl.conf` may be modified. An existing file is backed up, unrelated sections/comments are preserved, duplicate ambiguous `[interop]` sections/keys are refused, and the replacement is staged then renamed into place.

If it changes, run from Windows:

```powershell
wsl.exe --shutdown
```

then reopen the distro and rerun `audit`.

### Persistent PATH only

Preview:

```bash
./wsl-toolchain-doctor/wsl-toolchain-doctor.sh fix --path --dry-run
```

Apply safe fixes:

```bash
./wsl-toolchain-doctor/wsl-toolchain-doctor.sh fix --path
```

Optionally remove explicit static entries whose resolved target does not exist:

```bash
./wsl-toolchain-doctor/wsl-toolchain-doctor.sh fix --path --drop-missing
```

Missing source entries are preserved by default because they may represent optional tools installed later.

The rewrite grammar is deliberately narrow. A typical safe assignment is:

```bash
export PATH="$HOME/.local/bin:$HOME/.local/bin:/mnt/c/Tools:$PATH"
```

For a safe assignment the fixer can:

- remove empty segments;
- remove textual duplicates, preserving the first occurrence;
- remove canonical duplicates among existing directories;
- remove generic Windows-backed DrvFs segments;
- preserve allowlisted Windows-backed launcher directories, so remediation does not undo the reason the allowlist exists;
- remove entries that exist but are not directories;
- preserve missing entries by default, or drop them with `--drop-missing`;
- preserve `$PATH`, `${PATH}`, `$HOME`, `${HOME}`, and `~/...` expressions without evaluating shell code.

Each modified profile receives a sibling backup:

```text
.profile.bak.YYYYMMDD-HHMMSS.PID
```

The preliminary rewrite is rendered in `/tmp`. A same-directory candidate is created only when a real modification is needed, then renamed over the original. This avoids requiring write access to `/etc` merely to inspect system profiles.

The PATH fixer does **not** escalate privileges for shell/profile files. A file that needs modification but is not writable is reported as `PATH_PROFILE_NOT_WRITABLE`.

### Dynamic or ambiguous assignments

The fixer refuses expressions such as:

```bash
export PATH="$(some-command):$PATH"
export PATH="${SDKMAN_CANDIDATES_DIR}/java/current/bin:$PATH"
export PATH="/some/path:$PATH" # trailing comment
```

They produce `PATH_AUTO_FIX_UNSAFE` when `fix --path` is requested and remain byte-for-byte unchanged.

A normal mise activation line is not a PATH assignment and is left untouched:

```bash
eval "$(mise activate bash)"
```

The doctor never uses `eval` or `source` to interpret profile code.

### WSL + PATH

```bash
./wsl-toolchain-doctor/wsl-toolchain-doctor.sh fix --all
```

This combines WSL remediation and safe persistent-PATH remediation. If both layers change, WSL restart code `10` takes precedence over new-shell code `11`. A remaining blocking finding still returns `1`.

### Dry-run

`--dry-run` can also be combined with the default WSL fix or `--all`. It reports proposed persistent changes without writing them.

## Persistent sources scanned

By default the checker considers readable files among:

```text
~/.profile
~/.bash_profile
~/.bash_login
~/.bashrc
~/.zprofile
~/.zshrc
~/.config/environment.d/*.conf
/etc/environment
/etc/profile
/etc/bash.bashrc
/etc/profile.d/*.sh
```

`WTD_PROFILE_FILES` is available as a test/controlled-invocation override.

## The Windows-backed launcher allowlist

The policy exists to stop a Linux build binding to a Windows PE where a Linux binary was meant. It does not follow that every directory on a Windows mount is dangerous: an `sh` script or a Linux ELF binary that merely lives on DrvFs executes correctly, only slower across the 9p filesystem.

Two such directories are load-bearing on a WSL development machine, and disabling `interop.appendWindowsPath` removes both, because neither is added by any Linux-side PATH source:

| Directory | Provides | File kind |
| --- | --- | --- |
| `Rancher Desktop/resources/resources/linux/bin` | `docker`, `kubectl`, `helm`, `nerdctl` | Linux ELF |
| `Rancher Desktop/resources/resources/linux/docker-cli-plugins` | `docker-compose` | Linux ELF |
| `Microsoft VS Code/bin` | `code` | `sh` script |

Without the editor entry, `code .` works only inside VS Code's own integrated terminal, where the server exports `VSCODE_IPC_HOOK_CLI` and its bundled `remote-cli/code` shim resolves. From a plain WSL terminal there is no such shim, and the version-hashed server path is not stable enough to put on `PATH`.

### Putting an allowlisted directory back on PATH

The allowlist decides what the audit tolerates; it does not add anything. Nothing on the Linux side puts these directories on `PATH` once `appendWindowsPath` is off — Rancher Desktop's WSL integration mounts the daemon socket and writes `~/.docker/config.json` but never touches `PATH`, and VS Code only injects its shim inside its own integrated terminal. That step is the machine's, and its shape is the same for both:

```bash
# >>> vscode >>>
__vscode_bin='/mnt/c/Program Files/Microsoft VS Code/bin'
if [ -d "$__vscode_bin" ]; then
  case ":$PATH:" in
    *":$__vscode_bin:"*) ;;
    *) PATH="$PATH:$__vscode_bin" ;;
  esac
fi
unset __vscode_bin
export PATH
# <<< vscode <<<
```

Three properties are deliberate, and all three are what the audit expects to see:

- **appended, never prepended** — a DrvFs segment early in `PATH` slows every command lookup in the shell, and a launcher is not worth that;
- **guarded on `-d`** — an uninstall, or a per-user install at a different location, leaves no dangling entry and no `PATH_ENTRY_MISSING`;
- **idempotent** — the `case` re-source guard keeps a second `source ~/.bashrc` from growing `PATH`, which would otherwise show up as `PATH_DUPLICATE`.

Keep such a block *outside* any installer-managed region of the profile: `environments/linux/install.sh` rewrites its own `# >>> agentic-dev-toolkit >>>` block wholesale and does not own these paths, so a block placed inside it is lost on the next install.

From Windows, `wsl.exe <command>` starts Bash neither as a login shell nor interactively, so it reads none of these files and the block does not run. [`environments/windows/README.md`](../environments/windows/README.md), "Opening a WSL folder in VS Code from Windows", gives the form that does.

The profile audit reads these lines as text and reports `SHELL_PROFILE_ALLOWLISTED_PATH` when it can see an allowlisted directory literally on a `PATH=` line. A block like the one above assigns through a variable, so no finding is emitted for it either way — the entry is still checked, on the live `PATH`, as `PATH_ALLOWLISTED_WINDOWS`.

Extend the list for a single machine with `WTD_PATH_ALLOW`, colon-separated, matched as case-insensitive path substrings so a non-default install location still matches:

```bash
WTD_PATH_ALLOW='/program files/jetbrains/bin' wsl-toolchain-doctor.sh audit
```

### What the allowlist does not do

It governs the PATH entry only. Tool classification is independent and unchanged, so widening the list cannot smuggle in a Windows binary:

- a PE/MZ final target still fails;
- a Windows-backed shebang interpreter still fails;
- only known container tooling may resolve from the Rancher directories, and the target must be ELF or a Linux script;
- managed language runtimes — Java, .NET, Python, Maven, uv — never receive any exception, wherever they resolve from.

A pathname merely containing `Rancher Desktop` has never been enough, and still is not.

### What the allowlist does not fix

The Docker CLI is not the Docker daemon. Tools that speak the Docker API over `/var/run/docker.sock` — Testcontainers, for instance — are unaffected by PATH policy entirely, because that socket is served from a Linux `tmpfs` mount rather than DrvFs. Tools that shell out to the `docker` binary, such as the devcontainer CLI, need the CLI on `PATH` and therefore need the allowlist entry.

## Container runtime reachability

The split above has a failure mode the allowlist cannot express, because it is about a directory that is *absent* from PATH rather than one that is present.

Rancher Desktop's WSL integration mounts the daemon socket into the distro and writes `~/.docker/config.json`, but it does not touch `PATH`; adding its Linux bin directory is left to a shell profile. Skip that step and the distro reaches a state where the daemon is running and serving — Testcontainers works, containers start — while `docker` reports `command not found` in every shell.

Every other toolchain check inspects names it finds on PATH, so this state produces no finding at all and the audit exits clean. `CONTAINER_TOOL_UNREACHABLE` closes that gap:

- `CONTAINER_TOOL_UNREACHABLE` — warning; a container runtime is reachable but no CLI on the scanned PATH can drive it.

It is reported once, with the evidence as its subject, and it is a warning rather than a failure so that a machine which deliberately runs no container CLI does not start failing its audit.

The check is evidence-gated. "No container CLI" is not a defect on its own — a machine that runs no containers is not drifting, and recommending an install would be provisioning advice, which this tool does not give. Something must first show a runtime is actually reachable:

| Signal | Default | Override |
| --- | --- | --- |
| Runtime socket | `/var/run/docker.sock`, tested with `-S` | `WTD_DOCKER_SOCKET` |
| Daemon address | unset | `DOCKER_HOST`, honoured when non-empty |

`WTD_DOCKER_SOCKET` is expanded with `-` rather than `:-`, so setting it to the empty string asserts that the machine has no socket instead of falling back to the default.

Only `docker` and `nerdctl` — plus their Windows spellings — count as able to drive a runtime. `kubectl` and `helm` address a Kubernetes API server, and `docker-compose` orchestrates through a client that must already be present, so none of the three suppresses the finding even though all three appear on the container collision watchlist.

Both signals are vendor-neutral by design. Probing for Rancher Desktop's installation directory instead was considered and rejected: Rancher also installs per-user under `%LOCALAPPDATA%\Programs`, which a `Program Files` probe misses, and an installed-but-stopped Rancher offers no runtime to reach, so reporting it would again be provisioning rather than drift.

## JSON mode

Examples:

```bash
./wsl-toolchain-doctor/wsl-toolchain-doctor.sh audit --json
./wsl-toolchain-doctor/wsl-toolchain-doctor.sh fix --json
./wsl-toolchain-doctor/wsl-toolchain-doctor.sh fix --path --json
./wsl-toolchain-doctor/wsl-toolchain-doctor.sh explain java --json
```

Schema version remains `1`:

```json
{
  "schemaVersion": 1,
  "toolVersion": "0.5.2",
  "action": "audit",
  "status": "PASS",
  "findings": []
}
```

Possible status values include `PASS`, `WARN`, `FAIL`, `ERROR`, `RESTART_REQUIRED`, and `NEW_SHELL_REQUIRED`.

## Exit codes

| Code | Meaning |
| ---: | --- |
| `0` | Completed with no `FAIL`; warnings may remain. |
| `1` | One or more policy violations remain. |
| `2` | Unsupported environment, invalid arguments, ambiguous configuration, or remediation error. |
| `10` | `wsl.conf` changed; restart WSL and rerun `audit`. |
| `11` | Persistent PATH source changed; start a new login shell and rerun `audit`. |

## Tests

Run:

```bash
bash -n wsl-toolchain-doctor/wsl-toolchain-doctor.sh tests/wsl-toolchain-doctor.sh
bash tests/wsl-toolchain-doctor.sh
```

The suite uses synthetic mount/config/tool/profile/mise fixtures and does not mutate the host.

If ShellCheck is available:

```bash
shellcheck wsl-toolchain-doctor/wsl-toolchain-doctor.sh tests/wsl-toolchain-doctor.sh
```

## Design constraints

- Do not hard-code `/mnt/c`; mount provenance is authoritative.
- Do not replace all-candidate enumeration with `which`.
- Do not turn the collision watchlist into a static required-tool matrix.
- Do not trust a Windows-backed mise executable.
- Do not treat a non-activated shell as equivalent to an activated mise shell.
- Do not broaden the PATH rewrite grammar casually; refusal is safer than rewriting valid dynamic shell code incorrectly.
- Do not source or eval profile files during diagnostics/remediation.

## References

- Microsoft WSL advanced settings: <https://learn.microsoft.com/windows/wsl/wsl-config>
- mise CLI: <https://mise.jdx.dev/cli/>
- mise dev tools: <https://mise.jdx.dev/dev-tools/>
- `mise ls`: <https://mise.jdx.dev/cli/ls.html>
- `mise which`: <https://mise.jdx.dev/cli/which.html>
- Rancher Desktop: <https://github.com/rancher-sandbox/rancher-desktop>
