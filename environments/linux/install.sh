#!/usr/bin/env bash
set -Eeuo pipefail
IFS=$'\n\t'

readonly SCRIPT_NAME="${0##*/}"
readonly MISE_INSTALL_URL="https://mise.run"
readonly OPENCODE_INSTALL_URL="https://opencode.ai/v2/install"
readonly CLAUDE_INSTALL_URL="https://claude.ai/install.sh"
readonly CODEX_INSTALL_URL="https://chatgpt.com/codex/install.sh"
readonly SUPERPOWERS_PLUGIN_BASE='superpowers@git+https://github.com/obra/superpowers.git'
readonly KARPATHY_RAW_BASE='https://raw.githubusercontent.com/multica-ai/andrej-karpathy-skills'
readonly KARPATHY_SKILL_PATH='skills/karpathy-guidelines/SKILL.md'
# The installer's own version, declared with the other constants for parity
# with the repository's other versioned scripts. Printed verbatim by --version.
readonly SCRIPT_VERSION="0.5.3"

log() {
  printf '\n==> %s\n' "$*"
}

info() {
  printf '    %s\n' "$*"
}

warn() {
  printf 'WARNING: %s\n' "$*" >&2
}

die() {
  printf 'ERROR: %s\n' "$*" >&2
  exit 1
}

TEMP_PATHS=()
DOWNLOADED_INSTALLER=""
# Zero-invocation provenance for the install receipt: the SHA-256 that was
# actually verified by install_karpathy_skill before it wrote the file. Empty
# unless Karpathy was installed on this run; never recomputed by the receipt
# writer, which is the whole point of recording it here instead.
INSTALLED_KARPATHY_SHA256=""

quote_command() {
  printf '+'
  printf ' %q' "$@"
  printf '\n'
}

run() {
  quote_command "$@"
  if (( DRY_RUN == 0 )); then
    "$@"
  fi
}

run_sudo() {
  quote_command sudo "$@"
  if (( DRY_RUN == 0 )); then
    sudo "$@"
  fi
}

cleanup() {
  local path
  for path in "${TEMP_PATHS[@]:-}"; do
    [[ -n "$path" ]] && rm -f -- "$path" 2>/dev/null || true
  done
}

on_error() {
  local exit_code=$?
  local line_no="${BASH_LINENO[0]:-unknown}"
  printf '\nERROR: setup failed near line %s (exit code %s).\n' "$line_no" "$exit_code" >&2
  exit "$exit_code"
}

trap cleanup EXIT
trap on_error ERR

# Diagnostics and traps are defined above this point on purpose: resolving the
# root is I/O and can fail, and a failure there must be reportable.
ADT_INSTALL_ROOT="$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../.." && pwd)" ||
  die "cannot resolve the toolkit root from ${BASH_SOURCE[0]}"
readonly ADT_INSTALL_ROOT
ADT_INSTALL_SCRIPT_DIR="$(CDPATH='' cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)" ||
  die "cannot resolve the installer directory from ${BASH_SOURCE[0]}"
readonly ADT_INSTALL_SCRIPT_DIR
ADT_REPOSITORY_LAYOUT=0
if [[ "$ADT_INSTALL_SCRIPT_DIR" == "$ADT_INSTALL_ROOT/environments/linux" ]]; then
  ADT_REPOSITORY_LAYOUT=1
fi
readonly ADT_REPOSITORY_LAYOUT
if [[ -z "${ADT_CATALOG_FILE:-}" ]]; then
  ADT_CATALOG_FILE="$ADT_INSTALL_SCRIPT_DIR/software-catalog.env"
  if (( ADT_REPOSITORY_LAYOUT == 1 )) &&
    [[ -r "$ADT_INSTALL_ROOT/catalog/software-catalog.env" ]]; then
    ADT_CATALOG_FILE="$ADT_INSTALL_ROOT/catalog/software-catalog.env"
  fi
fi

# CATALOG_LINES, CATALOG_ORDER and CATALOG_ERROR are populated by name
# through load_kv_file's namerefs; shellcheck cannot trace that indirection.
# shellcheck disable=SC2034
declare -gA CATALOG=() CATALOG_LINES=()
# shellcheck disable=SC2034
declare -ga CATALOG_ORDER=()
# shellcheck disable=SC2034
CATALOG_ERROR=""

# REQUESTED_VALUE and REQUESTED_SOURCE record, per catalog key, the effective
# value in play and which layer it came from: `the catalog`, `ADT_<NAME>`, or
# `--<flag>` once parse_args overrides it. validate_requested_values reads
# both to build its diagnostic. Declared -g because tests/install.sh sources
# this file's body from inside a shell function; a plain `declare` here would
# be function-local and leave both arrays empty once the loader returns.
declare -gA REQUESTED_VALUE=()
declare -gA REQUESTED_SOURCE=()

# OVERRIDDEN_SET records SET MEMBERSHIP, not append history: it answers only
# "was this catalog key's effective value replaced by an ADT_* variable or a
# CLI flag", never how many times or which layer. resolve_pin marks it for the
# environment layer, record_flag_override for the CLI layer, and both are
# idempotent -- marking an already-marked key is a no-op. Declared -g for the
# same sourcing reason as REQUESTED_VALUE above.
# shellcheck disable=SC2034 # read by serialize_catalog_set through a nameref
declare -gA OVERRIDDEN_SET=()

load_kv_file() {
  local file=$1
  # kv_* prefixes: a nameref whose identifier equals the caller's name is a
  # circular reference. No caller may pass kv_values, kv_lines, kv_order or
  # kv_errname.
  local -n kv_values=$2
  local -n kv_lines=$3
  local -n kv_order=$4
  local kv_errname=$5
  local line key value lineno=0

  printf -v "$kv_errname" '%s' ''

  if [[ ! -r "$file" ]]; then
    printf -v "$kv_errname" '%s' "cannot read $file"
    return 1
  fi

  while IFS= read -r line || [[ -n "$line" ]]; do
    lineno=$(( lineno + 1 ))
    line="${line%$'\r'}"
    if [[ -z "${line//[[:space:]]/}" || "${line#"${line%%[![:space:]]*}"}" == '#'* ]]; then
      continue
    fi
    if [[ "$line" != *=* ]]; then
      printf -v "$kv_errname" '%s' "$file:$lineno: missing '=' separator"
      return 1
    fi
    key="${line%%=*}"
    value="${line#*=}"
    value="${value%"${value##*[![:space:]]}"}"
    if [[ ! "$key" =~ ^[a-z0-9][a-z0-9.-]*$ ]]; then
      printf -v "$kv_errname" '%s' "$file:$lineno: malformed key: $key"
      return 1
    fi
    if [[ -n "${kv_values[$key]+set}" ]]; then
      printf -v "$kv_errname" '%s' \
        "$file:$lineno: duplicate key: $key (first seen at line ${kv_lines[$key]})"
      return 1
    fi
    kv_values["$key"]="$value"
    kv_lines["$key"]="$lineno"
    kv_order+=("$key")
  done < "$file"
}

validate_kv() {
  local file=$1
  local -n v_values=$2 v_lines=$3 v_order=$4
  local -n v_required=$5 v_listkeys=$6 v_members=$7
  local key value element
  local -a elements
  local -A seen

  for key in "${v_required[@]}"; do
    if [[ -z "${v_values[$key]+set}" ]]; then
      die "$file: missing required key: $key"
    fi
  done

  for key in "${v_order[@]}"; do
    value="${v_values[$key]}"

    if [[ -n "${v_listkeys[$key]+set}" ]]; then
      if [[ -z "$value" ]]; then
        continue
      fi
      if [[ ! "$value" =~ ^[a-z0-9][a-z0-9.-]*(,[a-z0-9][a-z0-9.-]*)*$ ]]; then
        die "$file:${v_lines[$key]}: malformed list for key: $key"
      fi
      IFS=, read -ra elements <<<"$value"
      seen=()
      for element in "${elements[@]}"; do
        if [[ -n "${seen[$element]+set}" ]]; then
          die "$file:${v_lines[$key]}: duplicate element in $key: $element"
        fi
        seen["$element"]=1
        if (( ${#v_members[@]} > 0 )) && [[ -z "${v_members[$element]+set}" ]]; then
          die "$file:${v_lines[$key]}: unknown catalog key in $key: $element"
        fi
      done
      continue
    fi

    if [[ -z "$value" ]]; then
      die "$file:${v_lines[$key]}: empty value for key: $key"
    fi
    if [[ ! "$value" =~ ^[A-Za-z0-9][A-Za-z0-9._:+@/-]*$ ]]; then
      die "$file:${v_lines[$key]}: malformed value for key: $key"
    fi
  done
}

catalog_value() {
  printf '%s' "${CATALOG[$1]:?missing catalog key: $1}"
}

# resolve_pin OUT_VAR CATALOG_KEY ENV_NAME ENV_VALUE
# Assigns OUT_VAR, by nameref, to ENV_VALUE when it is non-empty, else to the
# catalog's value for CATALOG_KEY, and records the winning value and its
# source layer in REQUESTED_VALUE/REQUESTED_SOURCE. rp_* local names: no
# caller may pass a variable named rp_target, rp_key, rp_envname or
# rp_envvalue as OUT_VAR, which would alias the nameref to itself.
#
# Called directly in this shell, never inside a command substitution: the
# nameref assignment and the two associative-array writes would land in a
# subshell and vanish with it.
resolve_pin() {
  local -n rp_target="$1"
  local rp_key="$2" rp_envname="$3" rp_envvalue="$4"
  if [[ -n "$rp_envvalue" ]]; then
    rp_target="$rp_envvalue"
    REQUESTED_SOURCE["$rp_key"]="$rp_envname"
    OVERRIDDEN_SET["$rp_key"]=1
  else
    rp_target="$(catalog_value "$rp_key")"
    REQUESTED_SOURCE["$rp_key"]="the catalog"
  fi
  REQUESTED_VALUE["$rp_key"]="$rp_target"
}

# Called directly in this shell. Never inside a command substitution, pipeline
# or subshell: the arrays are populated through namerefs and would die with it,
# leaving an empty catalog behind a zero exit status.
if ! load_kv_file "$ADT_CATALOG_FILE" CATALOG CATALOG_LINES CATALOG_ORDER CATALOG_ERROR; then
  die "$CATALOG_ERROR"
fi

# validate_kv reads these three by name through its namerefs.
# shellcheck disable=SC2034
CATALOG_REQUIRED=(
  java-17 java-21 dotnet-10 dotnet-8 python node bun maven
  dotnet-ef uv shellcheck gitleaks pyyaml openspec opencode superpowers
  karpathy-ref karpathy-sha256
)
# shellcheck disable=SC2034
declare -gA CATALOG_NO_LISTS=() CATALOG_NO_MEMBERS=()
validate_kv "$ADT_CATALOG_FILE" CATALOG CATALOG_LINES CATALOG_ORDER \
  CATALOG_REQUIRED CATALOG_NO_LISTS CATALOG_NO_MEMBERS

resolve_pin JAVA_21_VERSION java-21 ADT_JAVA_21_VERSION "${ADT_JAVA_21_VERSION:-}"
resolve_pin JAVA_17_VERSION java-17 ADT_JAVA_17_VERSION "${ADT_JAVA_17_VERSION:-}"
resolve_pin DOTNET_10_VERSION dotnet-10 ADT_DOTNET_10_VERSION "${ADT_DOTNET_10_VERSION:-}"
resolve_pin DOTNET_8_VERSION dotnet-8 ADT_DOTNET_8_VERSION "${ADT_DOTNET_8_VERSION:-}"
resolve_pin PYTHON_VERSION python ADT_PYTHON_VERSION "${ADT_PYTHON_VERSION:-}"
resolve_pin NODE_VERSION node ADT_NODE_VERSION "${ADT_NODE_VERSION:-}"
resolve_pin BUN_VERSION bun ADT_BUN_VERSION "${ADT_BUN_VERSION:-}"
resolve_pin MAVEN_VERSION maven ADT_MAVEN_VERSION "${ADT_MAVEN_VERSION:-}"
resolve_pin DOTNET_EF_VERSION dotnet-ef ADT_DOTNET_EF_VERSION "${ADT_DOTNET_EF_VERSION:-}"
resolve_pin UV_VERSION uv ADT_UV_VERSION "${ADT_UV_VERSION:-}"
resolve_pin OPENSPEC_VERSION openspec ADT_OPENSPEC_VERSION "${ADT_OPENSPEC_VERSION:-}"
resolve_pin OPENCODE_VERSION opencode ADT_OPENCODE_VERSION "${ADT_OPENCODE_VERSION:-}"
resolve_pin SUPERPOWERS_REF superpowers ADT_SUPERPOWERS_REF "${ADT_SUPERPOWERS_REF:-}"
OPENSPEC_TOOLS="${ADT_OPENSPEC_TOOLS:-opencode,claude,codex}"
resolve_pin SHELLCHECK_VERSION shellcheck ADT_SHELLCHECK_VERSION "${ADT_SHELLCHECK_VERSION:-}"
resolve_pin GITLEAKS_VERSION gitleaks ADT_GITLEAKS_VERSION "${ADT_GITLEAKS_VERSION:-}"
resolve_pin PYYAML_VERSION pyyaml ADT_PYYAML_VERSION "${ADT_PYYAML_VERSION:-}"

# The mapping is deliberately asymmetric. The catalog digest is the default of
# KARPATHY_DEFAULT_SHA256 only: KARPATHY_SHA256, the user override, still
# defaults to empty. Were the digest its default, a custom ref would silently
# acquire the digest of a different artefact and the refusal to install an
# unverified ref would never fire.
KARPATHY_DEFAULT_REF="$(catalog_value karpathy-ref)"
readonly KARPATHY_DEFAULT_REF
KARPATHY_DEFAULT_SHA256="$(catalog_value karpathy-sha256)"
readonly KARPATHY_DEFAULT_SHA256
resolve_pin KARPATHY_REF karpathy-ref ADT_KARPATHY_REF "${ADT_KARPATHY_REF:-}"
# karpathy-sha256 is deliberately NOT resolved through resolve_pin: it is not
# a requested value, defaults to empty by design, and install_karpathy_skill
# already holds it to ^[0-9a-f]{64}$. validate_requested_values skips it too.
KARPATHY_SHA256="${ADT_KARPATHY_SHA256:-}"

DRY_RUN=0
UPGRADE=0
VERIFY_ONLY=0
SKIP_PLATFORM_CHECK=0
REMOVE_APT_NODE=0
REPAIR_CLAUDE=0
REPAIR_CODEX=0
PROJECT_PATH=""

SKIP_RUNTIMES=0
SKIP_OPENCODE=0
SKIP_CLAUDE=0
SKIP_CODEX=0
SKIP_OPENSPEC=0
SKIP_SUPERPOWERS=0
SKIP_KARPATHY=0
SKIP_QUALITY_TOOLS=0
SKIP_GIT_CREDENTIAL=0
SKIP_DOCKER_WINCRED=0
SKIP_AZ_SHIM=0

XDG_CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
XDG_CONFIG_HOME="${XDG_CONFIG_HOME%/}"
MISE_BIN="${MISE_BIN:-$HOME/.local/bin/mise}"
MISE_TOOLCHAIN_CONFIG="${MISE_TOOLCHAIN_CONFIG:-$XDG_CONFIG_HOME/mise/conf.d/agentic-dev-toolkit.toml}"

select_opencode_config() {
  [[ $# == 1 && -n "$1" ]] || return 2
  local config_dir=$1
  local json="$config_dir/opencode.json"
  local jsonc="$config_dir/opencode.jsonc"

  if [[ -e "$json" && -e "$jsonc" ]]; then
    return 1
  elif [[ -e "$json" ]]; then
    printf '%s\n' "$json"
  else
    printf '%s\n' "$jsonc"
  fi
}

OPENCODE_CONFIG="${OPENCODE_CONFIG:-}"

resolve_opencode_config() {
  (( SKIP_SUPERPOWERS == 0 )) || return 0
  if [[ -n "$OPENCODE_CONFIG" ]]; then
    return 0
  fi
  local config_dir="$XDG_CONFIG_HOME/opencode"
  if ! OPENCODE_CONFIG="$(select_opencode_config "$config_dir")"; then
    die "OpenCode config directory contains both opencode.json and opencode.jsonc: $config_dir; remove or rename one, or set OPENCODE_CONFIG"
  fi
}

# The converter that turns a V1 config into the OpenCode 2 shape, named in
# refusals. It is a repository-relative path: the installer ships alone and
# only names it.
readonly OPENCODE_V1_CONVERTER='models/routing/opencode/eval/runtime/opencode-v2-adapter/convert-v1-config.sh'

# Print the shape of an OpenCode config: empty, v1, v2 or unparseable.
#
# The rule mirrors the repository's v2config.py `shape` and is inlined because
# the installer ships alone. A file mixing V1 and V2 keys silently loses settings
# upstream (anomalyco/opencode#56816), so V1 is detected rather than written into.
#   empty: missing or zero bytes.
#   v1: any of the V1 top-level keys, or `mcp` as an object without `servers`.
#   unparseable: not an object, or not readable as JSON/JSONC.
opencode_config_shape() {
  local file="$1"

  if [[ ! -s "$file" ]]; then
    printf 'empty\n'
    return
  fi

  if command -v jq >/dev/null 2>&1 && jq empty "$file" >/dev/null 2>&1; then
    jq -rs '
      if length != 1 or (.[0] | type) != "object" then "unparseable"
      elif (.[0] as $doc
            | ["agent", "provider", "permission", "plugin", "disabled_providers", "autoupdate", "server"]
            | any(. as $key | $doc | has($key)))
        or ((.[0].mcp | type) == "object" and (.[0].mcp | has("servers") | not)) then "v1"
      else "v2" end
    ' "$file"
    return
  fi

  if ! command -v python3 >/dev/null 2>&1; then
    printf 'unparseable\n'
    return
  fi

  python3 -I - "$file" <<'PYTHON_SHAPE'
import json
import sys

V1_KEYS = ("agent", "provider", "permission", "plugin",
           "disabled_providers", "autoupdate", "server")


def strip_jsonc(raw):
    """Remove // and /* */ comments and trailing commas, string-aware."""
    out = []
    index = 0
    size = len(raw)
    in_string = False
    escaped = False
    while index < size:
        char = raw[index]
        if in_string:
            out.append(char)
            if escaped:
                escaped = False
            elif char == "\\":
                escaped = True
            elif char == '"':
                in_string = False
            index += 1
            continue
        if char == '"':
            in_string = True
            out.append(char)
            index += 1
            continue
        if char == "/" and index + 1 < size and raw[index + 1] == "/":
            while index < size and raw[index] != "\n":
                index += 1
            continue
        if char == "/" and index + 1 < size and raw[index + 1] == "*":
            index += 2
            while index + 1 < size and not (raw[index] == "*" and raw[index + 1] == "/"):
                index += 1
            index += 2
            continue
        out.append(char)
        index += 1
    text = "".join(out)
    result = []
    in_string = False
    escaped = False
    for pos, char in enumerate(text):
        if in_string:
            result.append(char)
            if escaped:
                escaped = False
            elif char == "\\":
                escaped = True
            elif char == '"':
                in_string = False
            continue
        if char == '"':
            in_string = True
            result.append(char)
            continue
        if char == ",":
            rest = text[pos + 1:].lstrip()
            if rest[:1] in ("}", "]"):
                continue
        result.append(char)
    return "".join(result)


try:
    with open(sys.argv[1], encoding="utf-8-sig") as handle:
        document = json.loads(strip_jsonc(handle.read()))
except (ValueError, OSError):
    print("unparseable")
    sys.exit(0)
if not isinstance(document, dict):
    print("unparseable")
    sys.exit(0)
mcp = document.get("mcp")
if any(key in document for key in V1_KEYS) or (
        isinstance(mcp, dict) and "servers" not in mcp):
    print("v1")
else:
    print("v2")
PYTHON_SHAPE
}

die_opencode_unparseable_config() {
  die "$OPENCODE_CONFIG could not be parsed as an OpenCode config; the installer did not change the file. Fix the file, or use --skip-superpowers"
}

die_opencode_v1_config() {
  die "$OPENCODE_CONFIG is an OpenCode 1.x config (V1 top-level keys); the installer did not change the file. Convert it first with $OPENCODE_V1_CONVERTER in the agentic-dev-toolkit repository, or use --skip-superpowers"
}

opencode_superpowers_configured() {
  local plugin="$SUPERPOWERS_PLUGIN_BASE#$SUPERPOWERS_REF"

  if command -v jq >/dev/null 2>&1 && jq empty "$OPENCODE_CONFIG" >/dev/null 2>&1; then
    jq -e --arg plugin "$plugin" \
      '.plugins | type == "array" and index($plugin) != null' "$OPENCODE_CONFIG" >/dev/null
    return
  fi

  # Generated JSONC keeps each plugin string on its own line. Matching that
  # exact shape avoids treating a commented-out entry as active without trying
  # to strip `//` from URLs inside JSON strings.
  awk -v entry="\"$plugin\"" '
    {
      line = $0
      sub(/^[[:space:]]*/, "", line)
      sub(/[[:space:]]*$/, "", line)
      if (line == entry || line == entry ",") found = 1
    }
    END { exit(found ? 0 : 1) }
  ' "$OPENCODE_CONFIG"
}

preflight_opencode_superpowers() {
  (( SKIP_SUPERPOWERS == 0 )) || return 0
  [[ -s "$OPENCODE_CONFIG" ]] || return 0
  local shape
  shape="$(opencode_config_shape "$OPENCODE_CONFIG")"
  [[ "$shape" != v1 ]] || die_opencode_v1_config
  if ! command -v jq >/dev/null 2>&1; then
    (( VERIFY_ONLY == 0 )) || die "jq is required to verify OpenCode Superpowers configuration"
    # jq may still be installed later in this run; configure re-checks the shape.
    return 0
  fi
  case "$shape" in
    empty | v2) ;;
    *) die_opencode_unparseable_config ;;
  esac
  jq empty "$OPENCODE_CONFIG" >/dev/null 2>&1 && return 0
  opencode_superpowers_configured && return 0
  die "Could not confirm Superpowers $SUPERPOWERS_REF as a standalone plugin entry in $OPENCODE_CONFIG; put the entry on its own line without a trailing comment, or use --skip-superpowers"
}

verify_opencode_superpowers() {
  (( SKIP_SUPERPOWERS == 0 && DRY_RUN == 0 )) || return 0
  [[ -s "$OPENCODE_CONFIG" ]] || return 0
  local shape
  shape="$(opencode_config_shape "$OPENCODE_CONFIG")"
  case "$shape" in
    empty | v2) ;;
    v1) die_opencode_v1_config ;;
    *) die_opencode_unparseable_config ;;
  esac
  opencode_superpowers_configured || \
    die "Superpowers $SUPERPOWERS_REF is not configured in $OPENCODE_CONFIG"
}
# The native installer's launcher is $HOME/.local/bin/claude, a symlink into
# this versions directory. Its configuration and credentials live in ~/.claude
# and ~/.claude.json, which nothing here touches.
CLAUDE_NATIVE_ROOT="${CLAUDE_NATIVE_ROOT:-$HOME/.local/share/claude}"
MISE_SHIMS_DIR="${MISE_DATA_DIR:-$HOME/.local/share/mise}/shims"
CODEX_HOME="${CODEX_HOME:-$HOME/.codex}"
CODEX_STANDALONE_ROOT="$CODEX_HOME/packages/standalone"
GCM_WINDOWS_PATH="${ADT_GCM_PATH:-/mnt/c/Program Files/Git/mingw64/bin/git-credential-manager.exe}"
GIT_CREDENTIAL_WRAPPER="${GIT_CREDENTIAL_WRAPPER:-$HOME/.local/bin/git-credential-manager-wsl}"
# Docker expands `credsStore: wincred.exe` to this exact command name. Keep the
# Rancher Desktop directory itself off PATH and expose only the helper Docker
# asks for through a Linux shim in ~/.local/bin.
DOCKER_WINCRED_WINDOWS_PATH="${ADT_DOCKER_WINCRED_PATH:-/mnt/c/Program Files/Rancher Desktop/resources/resources/win32/bin/docker-credential-wincred.exe}"
DOCKER_WINCRED_SHIM="${DOCKER_WINCRED_SHIM:-$HOME/.local/bin/docker-credential-wincred.exe}"
# python.exe, not az.cmd: az.cmd is a batch file and would need cmd.exe, while
# python.exe is a real PE that WSL's binfmt_misc runs directly. `-m azure.cli`
# is what az.cmd invokes internally anyway.
AZ_WINDOWS_PATH="${ADT_AZ_PATH:-/mnt/c/Program Files/Microsoft SDKs/Azure/CLI2/python.exe}"
AZ_SHIM="${AZ_SHIM:-$HOME/.local/bin/az}"

# Prepend a directory to PATH only when it exists and is not already present.
# Ubuntu's stock ~/.profile guards $HOME/bin and $HOME/.local/bin the same way;
# prepending them unconditionally duplicates $HOME/.local/bin and inserts
# $HOME/bin on the many machines that do not have one.
prepend_path() {
  [[ -d "$1" ]] || return 0
  case ":$PATH:" in
    *":$1:"*) return 0 ;;
  esac
  PATH="$1:$PATH"
}

prepend_path "$HOME/.opencode/bin"
prepend_path "$HOME/bin"
prepend_path "$HOME/.local/bin"
export PATH

usage() {
  cat <<EOF_USAGE
Usage: $SCRIPT_NAME [options]

Provision a Debian/Ubuntu development workstation with direnv, mise-managed
runtimes, OpenCode, Claude Code, Codex CLI, OpenSpec, Superpowers, and the
Karpathy guidelines skill.

General options:
  --dry-run                    Print actions without changing the system.
  --upgrade                    Upgrade mutable components and runtime patches.
  --verify-only                Verify the current workstation without installing.
  --project PATH               Initialize or refresh OpenSpec and create a safe
                               direnv configuration in a Git repository.
  --skip-platform-check        Skip the distribution family check (unsupported distributions only).
  --remove-apt-node            Remove APT-managed nodejs/npm before mise Node.
  --repair-claude              Remove recognized Claude Code install conflicts
                               and reinstall the official native Claude Code.
  --repair-codex               Remove recognized Codex install conflicts and
                               reinstall the official standalone Codex CLI.

Selective installation:
  --skip-runtimes              Skip mise and language runtime installation.
  --skip-opencode              Skip OpenCode installation/update.
  --skip-claude                Skip Claude Code installation/update.
  --skip-codex                 Skip Codex CLI installation/update.
  --skip-openspec              Skip OpenSpec installation/update.
  --skip-superpowers           Do not modify the OpenCode Superpowers config.
  --skip-karpathy              Do not install the Karpathy guidelines skill.
  --skip-quality-tools         Skip shellcheck, gitleaks, and PyYAML.
                               Implied by --skip-runtimes, which are what
                               installs them.
  --skip-git-credential        Do not install the WSL Git credential wrapper.
                               Ignored off WSL, where it is never installed.
  --skip-docker-wincred        Do not install the Rancher Desktop Docker
                               credential shim. Ignored off WSL.
  --skip-az-shim               Do not install the WSL Azure CLI shim.
                               Ignored off WSL, where it is never installed.

Version overrides:
  --node-version VERSION       Node.js version (default: $NODE_VERSION).
  --bun-version VERSION        Bun version (default: $BUN_VERSION).
  --python-version VERSION     Python version (default: $PYTHON_VERSION).
  --uv-version VERSION         uv version (default: $UV_VERSION).
  --java-17-version VERSION    Java 17 distribution/version (default: $JAVA_17_VERSION).
  --java-21-version VERSION    Java 21 distribution/version (default: $JAVA_21_VERSION).
  --dotnet-8-version VERSION   .NET 8 SDK version (default: $DOTNET_8_VERSION).
  --dotnet-10-version VERSION  .NET 10 SDK version (default: $DOTNET_10_VERSION).
  --openspec-version VERSION   OpenSpec version (default: $OPENSPEC_VERSION).
  --superpowers-ref REF        Superpowers Git ref (default: $SUPERPOWERS_REF).
  --karpathy-ref REF           Karpathy skill Git ref (default: the pinned commit).
  --karpathy-sha256 DIGEST     Expected SHA-256 of the Karpathy skill. Required to
                               verify a --karpathy-ref other than the pinned one;
                               without it such a ref installs unverified.
  --shellcheck-version VERSION shellcheck version (default: $SHELLCHECK_VERSION).
  --gitleaks-version VERSION   gitleaks version (default: $GITLEAKS_VERSION).
  --pyyaml-version VERSION     PyYAML version (default: $PYYAML_VERSION).

Other paths:
  --gcm-path PATH              Windows Git Credential Manager executable the WSL
                               credential wrapper delegates to
                               (default: $GCM_WINDOWS_PATH).
  --docker-wincred-path PATH   Rancher Desktop docker-credential-wincred.exe the
                               WSL Docker credential shim delegates to
                               (default: $DOCKER_WINCRED_WINDOWS_PATH).
  --az-path PATH               Windows Azure CLI interpreter the WSL az shim
                               delegates to (default: $AZ_WINDOWS_PATH).
  -h, --help                   Show this help.

Environment variables provide the same defaults:
  ADT_NODE_VERSION, ADT_BUN_VERSION, ADT_PYTHON_VERSION, ADT_UV_VERSION,
  ADT_JAVA_17_VERSION, ADT_JAVA_21_VERSION,
  ADT_DOTNET_8_VERSION, ADT_DOTNET_10_VERSION,
  ADT_MAVEN_VERSION, ADT_DOTNET_EF_VERSION,
  ADT_OPENSPEC_VERSION, ADT_OPENCODE_VERSION, ADT_SUPERPOWERS_REF, ADT_OPENSPEC_TOOLS,
  ADT_KARPATHY_REF, ADT_KARPATHY_SHA256,
  ADT_SHELLCHECK_VERSION, ADT_GITLEAKS_VERSION, ADT_PYYAML_VERSION,
  ADT_GCM_PATH, ADT_DOCKER_WINCRED_PATH, ADT_AZ_PATH

Examples:
  ./$SCRIPT_NAME --dry-run
  ./$SCRIPT_NAME
  ./$SCRIPT_NAME --upgrade
  ./$SCRIPT_NAME --project ~/code/my-project
  ./$SCRIPT_NAME --verify-only
  ./$SCRIPT_NAME --repair-claude
  ./$SCRIPT_NAME --repair-codex
EOF_USAGE
}

require_value() {
  local option="$1"
  local value="${2:-}"
  [[ -n "$value" && "$value" != --* ]] || die "$option requires a value"
}

# record_flag_override CATALOG_KEY FLAG VALUE
# Records that --FLAG set CATALOG_KEY's effective value to VALUE, overriding
# whatever the catalog or an ADT_* variable had already recorded for it. Only
# ever called from the sixteen allowlisted parse_args arms, so marking
# OVERRIDDEN_SET here is exactly the CLI layer of override tracking; marking an
# already-marked key (an environment override the CLI also names) is a no-op.
# Called directly in this shell, never inside a command substitution, for the
# same reason as resolve_pin.
record_flag_override() {
  REQUESTED_VALUE["$1"]="$3"
  REQUESTED_SOURCE["$1"]="$2"
  # shellcheck disable=SC2034 # read by serialize_catalog_set through a nameref
  OVERRIDDEN_SET["$1"]=1
}

parse_args() {
  while (( $# > 0 )); do
    case "$1" in
      --dry-run) DRY_RUN=1 ;;
      --upgrade) UPGRADE=1 ;;
      --verify-only) VERIFY_ONLY=1 ;;
      --skip-platform-check) SKIP_PLATFORM_CHECK=1 ;;
      --remove-apt-node) REMOVE_APT_NODE=1 ;;
      --repair-claude) REPAIR_CLAUDE=1 ;;
      --repair-codex) REPAIR_CODEX=1 ;;
      --skip-runtimes) SKIP_RUNTIMES=1 ;;
      --skip-opencode) SKIP_OPENCODE=1 ;;
      --skip-claude) SKIP_CLAUDE=1 ;;
      --skip-codex) SKIP_CODEX=1 ;;
      --skip-openspec) SKIP_OPENSPEC=1 ;;
      --skip-superpowers) SKIP_SUPERPOWERS=1 ;;
      --skip-karpathy) SKIP_KARPATHY=1 ;;
      --skip-quality-tools) SKIP_QUALITY_TOOLS=1 ;;
      --skip-git-credential) SKIP_GIT_CREDENTIAL=1 ;;
      --skip-docker-wincred) SKIP_DOCKER_WINCRED=1 ;;
      --skip-az-shim) SKIP_AZ_SHIM=1 ;;
      --project)
        require_value "$1" "${2:-}"
        PROJECT_PATH="$2"
        shift
        ;;
      --project=*) PROJECT_PATH="${1#*=}" ;;
      --node-version)
        require_value "$1" "${2:-}"; NODE_VERSION="$2"
        record_flag_override node --node-version "$NODE_VERSION"; shift ;;
      --node-version=*)
        NODE_VERSION="${1#*=}"
        [[ -n "$NODE_VERSION" ]] || die "--node-version requires a value"
        record_flag_override node --node-version "$NODE_VERSION" ;;
      --bun-version)
        require_value "$1" "${2:-}"; BUN_VERSION="$2"
        record_flag_override bun --bun-version "$BUN_VERSION"; shift ;;
      --bun-version=*)
        BUN_VERSION="${1#*=}"
        [[ -n "$BUN_VERSION" ]] || die "--bun-version requires a value"
        record_flag_override bun --bun-version "$BUN_VERSION" ;;
      --python-version)
        require_value "$1" "${2:-}"; PYTHON_VERSION="$2"
        record_flag_override python --python-version "$PYTHON_VERSION"; shift ;;
      --python-version=*)
        PYTHON_VERSION="${1#*=}"
        [[ -n "$PYTHON_VERSION" ]] || die "--python-version requires a value"
        record_flag_override python --python-version "$PYTHON_VERSION" ;;
      --uv-version)
        require_value "$1" "${2:-}"; UV_VERSION="$2"
        record_flag_override uv --uv-version "$UV_VERSION"; shift ;;
      --uv-version=*)
        UV_VERSION="${1#*=}"
        [[ -n "$UV_VERSION" ]] || die "--uv-version requires a value"
        record_flag_override uv --uv-version "$UV_VERSION" ;;
      --java-17-version)
        require_value "$1" "${2:-}"; JAVA_17_VERSION="$2"
        record_flag_override java-17 --java-17-version "$JAVA_17_VERSION"; shift ;;
      --java-17-version=*)
        JAVA_17_VERSION="${1#*=}"
        [[ -n "$JAVA_17_VERSION" ]] || die "--java-17-version requires a value"
        record_flag_override java-17 --java-17-version "$JAVA_17_VERSION" ;;
      --java-21-version)
        require_value "$1" "${2:-}"; JAVA_21_VERSION="$2"
        record_flag_override java-21 --java-21-version "$JAVA_21_VERSION"; shift ;;
      --java-21-version=*)
        JAVA_21_VERSION="${1#*=}"
        [[ -n "$JAVA_21_VERSION" ]] || die "--java-21-version requires a value"
        record_flag_override java-21 --java-21-version "$JAVA_21_VERSION" ;;
      --dotnet-8-version)
        require_value "$1" "${2:-}"; DOTNET_8_VERSION="$2"
        record_flag_override dotnet-8 --dotnet-8-version "$DOTNET_8_VERSION"; shift ;;
      --dotnet-8-version=*)
        DOTNET_8_VERSION="${1#*=}"
        [[ -n "$DOTNET_8_VERSION" ]] || die "--dotnet-8-version requires a value"
        record_flag_override dotnet-8 --dotnet-8-version "$DOTNET_8_VERSION" ;;
      --dotnet-10-version)
        require_value "$1" "${2:-}"; DOTNET_10_VERSION="$2"
        record_flag_override dotnet-10 --dotnet-10-version "$DOTNET_10_VERSION"; shift ;;
      --dotnet-10-version=*)
        DOTNET_10_VERSION="${1#*=}"
        [[ -n "$DOTNET_10_VERSION" ]] || die "--dotnet-10-version requires a value"
        record_flag_override dotnet-10 --dotnet-10-version "$DOTNET_10_VERSION" ;;
      --openspec-version)
        require_value "$1" "${2:-}"; OPENSPEC_VERSION="$2"
        record_flag_override openspec --openspec-version "$OPENSPEC_VERSION"; shift ;;
      --openspec-version=*)
        OPENSPEC_VERSION="${1#*=}"
        [[ -n "$OPENSPEC_VERSION" ]] || die "--openspec-version requires a value"
        record_flag_override openspec --openspec-version "$OPENSPEC_VERSION" ;;
      --superpowers-ref)
        require_value "$1" "${2:-}"; SUPERPOWERS_REF="$2"
        record_flag_override superpowers --superpowers-ref "$SUPERPOWERS_REF"; shift ;;
      --superpowers-ref=*)
        SUPERPOWERS_REF="${1#*=}"
        [[ -n "$SUPERPOWERS_REF" ]] || die "--superpowers-ref requires a value"
        record_flag_override superpowers --superpowers-ref "$SUPERPOWERS_REF" ;;
      --karpathy-ref)
        require_value "$1" "${2:-}"; KARPATHY_REF="$2"
        record_flag_override karpathy-ref --karpathy-ref "$KARPATHY_REF"; shift ;;
      --karpathy-ref=*)
        KARPATHY_REF="${1#*=}"
        [[ -n "$KARPATHY_REF" ]] || die "--karpathy-ref requires a value"
        record_flag_override karpathy-ref --karpathy-ref "$KARPATHY_REF" ;;
      --karpathy-sha256)
        require_value "$1" "${2:-}"; KARPATHY_SHA256="$2"; shift ;;
      --karpathy-sha256=*) KARPATHY_SHA256="${1#*=}" ;;
      --shellcheck-version)
        require_value "$1" "${2:-}"; SHELLCHECK_VERSION="$2"
        record_flag_override shellcheck --shellcheck-version "$SHELLCHECK_VERSION"; shift ;;
      --shellcheck-version=*)
        SHELLCHECK_VERSION="${1#*=}"
        [[ -n "$SHELLCHECK_VERSION" ]] || die "--shellcheck-version requires a value"
        record_flag_override shellcheck --shellcheck-version "$SHELLCHECK_VERSION" ;;
      --gitleaks-version)
        require_value "$1" "${2:-}"; GITLEAKS_VERSION="$2"
        record_flag_override gitleaks --gitleaks-version "$GITLEAKS_VERSION"; shift ;;
      --gitleaks-version=*)
        GITLEAKS_VERSION="${1#*=}"
        [[ -n "$GITLEAKS_VERSION" ]] || die "--gitleaks-version requires a value"
        record_flag_override gitleaks --gitleaks-version "$GITLEAKS_VERSION" ;;
      --pyyaml-version)
        require_value "$1" "${2:-}"; PYYAML_VERSION="$2"
        record_flag_override pyyaml --pyyaml-version "$PYYAML_VERSION"; shift ;;
      --pyyaml-version=*)
        PYYAML_VERSION="${1#*=}"
        [[ -n "$PYYAML_VERSION" ]] || die "--pyyaml-version requires a value"
        record_flag_override pyyaml --pyyaml-version "$PYYAML_VERSION" ;;
      --gcm-path)
        require_value "$1" "${2:-}"; GCM_WINDOWS_PATH="$2"; shift ;;
      --gcm-path=*) GCM_WINDOWS_PATH="${1#*=}" ;;
      --docker-wincred-path)
        require_value "$1" "${2:-}"; DOCKER_WINCRED_WINDOWS_PATH="$2"; shift ;;
      --docker-wincred-path=*) DOCKER_WINCRED_WINDOWS_PATH="${1#*=}" ;;
      --az-path)
        require_value "$1" "${2:-}"; AZ_WINDOWS_PATH="$2"; shift ;;
      --az-path=*) AZ_WINDOWS_PATH="${1#*=}" ;;
      -h|--help)
        usage
        exit 0
        ;;
      --version)
        printf '%s\n' "$SCRIPT_VERSION"
        exit 0
        ;;
      *)
        die "Unknown option: $1"
        ;;
    esac
    shift
  done

  (( REPAIR_CLAUDE == 0 || SKIP_CLAUDE == 0 )) || die "--repair-claude cannot be combined with --skip-claude"
  (( REPAIR_CODEX == 0 || SKIP_CODEX == 0 )) || die "--repair-codex cannot be combined with --skip-codex"
}

requested_value_for() {
  printf '%s' "${REQUESTED_VALUE[$1]:-}"
}

requested_source_for() {
  printf '%s' "${REQUESTED_SOURCE[$1]:-}"
}

# validate_requested_values is the gate: every effective value the installer
# is about to act on must be scalar-grammar-clean before any installation
# work begins. Called from main between parse_args, the last thing that can
# change an effective value, and validate_environment, the first thing that
# inspects the machine. karpathy-sha256 is excluded: it is not a requested
# value, defaults to empty by design, and install_karpathy_skill already
# holds it to ^[0-9a-f]{64}$.
validate_requested_values() {
  local key value source
  for key in "${CATALOG_ORDER[@]}"; do
    [[ "$key" != "karpathy-sha256" ]] || continue
    value="$(requested_value_for "$key")"
    source="$(requested_source_for "$key")"
    if [[ -z "$value" ]]; then
      die "invalid value for '$key' from $source: empty"
    fi
    if [[ ! "$value" =~ ^[A-Za-z0-9][A-Za-z0-9._:+@/-]*$ ]]; then
      die "invalid value for '$key' from $source: '$value'"
    fi
    # OpenCode is pinned to an exact 2.x release: 1.x would run its installer
    # over a migrated database, and "latest" is not a pin.
    if [[ "$key" == "opencode" && ! "$value" =~ ^2\.[0-9]+\.[0-9]+$ ]]; then
      die "invalid value for '$key' from $source: '$value' (must be an exact 2.x.y version)"
    fi
  done
}

validate_environment() {
  if [[ "${ADT_SETUP_ALLOW_ROOT_FOR_TESTS:-0}" != "1" ]]; then
    [[ "${EUID:-$(id -u)}" -ne 0 ]] || die "Run this script as your normal user, not as root."
  fi

  if (( SKIP_PLATFORM_CHECK == 0 )); then
    [[ -r /etc/os-release ]] || die "/etc/os-release is not available"
    # shellcheck disable=SC1091
    . /etc/os-release

    local is_debian_family=0
    if [[ "${ID:-}" == "debian" || "${ID:-}" == "ubuntu" ]]; then
      is_debian_family=1
    elif [[ "${ID_LIKE:-}" == *debian* || "${ID_LIKE:-}" == *ubuntu* ]]; then
      is_debian_family=1
    fi

    if (( is_debian_family == 0 )); then
      die "Unsupported distribution: ${ID:-unknown} ${VERSION_ID:-unknown}. Only Debian/Ubuntu family distributions are currently supported. Use --skip-platform-check at your own risk."
    fi
  fi

  if (( VERIFY_ONLY == 0 && DRY_RUN == 0 )); then
    command -v apt-get >/dev/null 2>&1 || die "apt-get is required"
    command -v sudo >/dev/null 2>&1 || die "sudo is required"
  fi
}

select_lttng_package() {
  if apt-cache show liblttng-ust1t64 >/dev/null 2>&1; then
    printf '%s\n' "liblttng-ust1t64"
  elif apt-cache show liblttng-ust1 >/dev/null 2>&1; then
    printf '%s\n' "liblttng-ust1"
  else
    die "Neither liblttng-ust1t64 nor liblttng-ust1 is available from configured APT sources."
  fi
}

install_system_packages() {
  local packages=(
    bash-completion build-essential ca-certificates curl direnv gawk git gnupg htop jq
    openssh-client pkg-config ripgrep tar unzip xz-utils zip
    libbz2-dev libffi-dev libicu-dev libkrb5-3 liblzma-dev libncursesw5-dev
    libreadline-dev
    # The Linux command sandbox of the agent harnesses. Claude Code's needs
    # bubblewrap and socat (the socket relay to its proxies outside the sandbox),
    # and ripgrep above; Codex uses the first bwrap on PATH before its bundled one.
    bubblewrap socat
    # Runtime library for the Azure DevOps MCP's optional native authentication integration.
    libsecret-1-0
    libsqlite3-dev libssl-dev tk-dev uuid-dev zlib1g-dev
  )
  local lttng_package

  log "Installing Debian/Ubuntu prerequisites"
  run_sudo apt-get update
  if (( DRY_RUN == 1 )); then
    info "Dry-run leaves the distro-specific LTTng package unresolved: liblttng-ust1t64 or liblttng-ust1."
    lttng_package="<liblttng-ust1t64-or-liblttng-ust1>"
  else
    lttng_package="$(select_lttng_package)"
  fi
  packages+=("$lttng_package")
  run_sudo env DEBIAN_FRONTEND=noninteractive apt-get install -y "${packages[@]}"

  if dpkg-query -W -f='${Status}\n' nodejs 2>/dev/null | grep -q 'install ok installed'; then
    if (( REMOVE_APT_NODE == 1 )); then
      log "Removing APT-managed Node.js/npm"
      run_sudo env DEBIAN_FRONTEND=noninteractive apt-get remove -y nodejs npm
      info "Automatic apt autoremove is intentionally not run."
    else
      warn "APT-managed nodejs is installed. mise Node will take precedence in managed shells."
      warn "Re-run with --remove-apt-node if you want to remove only the APT nodejs/npm packages."
    fi
  fi
}

download_installer() {
  local url="$1"
  DOWNLOADED_INSTALLER="$(mktemp)"
  TEMP_PATHS+=("$DOWNLOADED_INSTALLER")
  curl -fsSL "$url" -o "$DOWNLOADED_INSTALLER"
}

ensure_shell_configuration() {
  local bashrc="$HOME/.bashrc"
  local start_marker='# >>> agentic-dev-toolkit >>>'
  local end_marker='# <<< agentic-dev-toolkit <<<'
  local temp_file backup_file

  log "Configuring Bash PATH, mise, and direnv activation"

  if (( DRY_RUN == 1 )); then
    info "Would update $bashrc with a managed PATH/mise/direnv block."
    return
  fi

  mkdir -p "$HOME/.local/bin"
  touch "$bashrc"
  temp_file="$(mktemp)"
  TEMP_PATHS+=("$temp_file")

  awk -v start="$start_marker" -v end="$end_marker" '
    $0 == start { skipping = 1; next }
    $0 == end   { skipping = 0; next }
    !skipping   { print }
  ' "$bashrc" > "$temp_file"

  cat >> "$temp_file" <<'EOF_BASHRC'

# >>> agentic-dev-toolkit >>>
adt_path_prepend() {
  [ -d "$1" ] || return 0
  case ":$PATH:" in
    *":$1:"*) return 0 ;;
  esac
  PATH="$1:$PATH"
}
adt_path_prepend "$HOME/.opencode/bin"
adt_path_prepend "$HOME/bin"
adt_path_prepend "$HOME/.local/bin"
unset -f adt_path_prepend
export PATH
export OPENCODE_ENABLE_EXA=true
if [[ -x "$HOME/.local/bin/mise" ]]; then
  eval "$("$HOME/.local/bin/mise" activate bash)"
fi
eval "$(direnv hook bash)"
# <<< agentic-dev-toolkit <<<
EOF_BASHRC

  if ! cmp -s "$bashrc" "$temp_file"; then
    backup_file="$bashrc.pre-agentic-dev-toolkit"
    [[ -e "$backup_file" ]] || cp "$bashrc" "$backup_file"
    mv "$temp_file" "$bashrc"
  else
    rm -f "$temp_file"
  fi

  prepend_path "$HOME/.opencode/bin"
  prepend_path "$HOME/bin"
  prepend_path "$HOME/.local/bin"
  export PATH
}

install_mise() {
  if (( SKIP_RUNTIMES == 1 )); then
    log "Skipping mise and runtime installation"
    return
  fi

  if [[ ! -x "$MISE_BIN" ]]; then
    log "Installing mise with the official installer"
    if (( DRY_RUN == 1 )); then
      info "Would install mise from $MISE_INSTALL_URL into $HOME/.local/bin."
    else
      local installer
      download_installer "$MISE_INSTALL_URL"
      installer="$DOWNLOADED_INSTALLER"
      sh "$installer"
      [[ -x "$MISE_BIN" ]] || die "mise was not installed at $MISE_BIN"
    fi
  elif (( UPGRADE == 1 )); then
    log "Updating mise with mise self-update"
    if (( DRY_RUN == 1 )); then
      quote_command "$MISE_BIN" self-update -y --no-plugins
    elif ! "$MISE_BIN" self-update -y --no-plugins; then
      warn "mise self-update failed. This command is unavailable for package-manager installations."
      warn "The existing mise installation was left unchanged."
    fi
  else
    log "mise is already installed: $MISE_BIN"
  fi
}

render_mise_configuration() {
  # Maven is pinned exactly, not tracked as `latest` like uv/shellcheck/gitleaks.
  # Those are developer tools where newest is what you want; Maven is a *build*
  # tool, and its version participates in build reproducibility — plugin
  # resolution and the local-repository layout are version-sensitive. An
  # unannounced Maven bump is a build change, so it stays an explicit decision
  # (override with ADT_MAVEN_VERSION).
  #
  # Installing it through mise also removes a real failure mode on WSL: with no
  # Linux Maven present, `mvn` resolves to a Windows installation on /mnt/c via
  # the interop PATH. That still runs, and even picks up the Linux JDK, but the
  # whole distribution and its plugin classpath are then read across the 9p
  # filesystem on every build.
  #
  # dotnet-ef is the EF Core CLI, installed through mise's `dotnet:` backend
  # rather than `dotnet tool install -g`. A global .NET tool lands in
  # ~/.dotnet/tools and is versioned per-machine by whoever ran the install;
  # declaring it here keeps it in the same manifest as every other tool, so a
  # rebuilt workstation gets it without a remembered manual step. The quoted
  # key is required: `dotnet:dotnet-ef` contains a colon, which bare TOML keys
  # do not allow.
  #
  # Bun is pinned to a major, like Node and unlike the `latest` developer
  # tools. It is not only a runtime: it is also a package manager, bundler and
  # test runner, so its version participates in how a project builds and what
  # its lockfile means. A major bump arriving unannounced is a build change,
  # which makes it an explicit decision (override with ADT_BUN_VERSION).
  #
  # Java lists 17 before 21 on purpose. For a multi-version tool mise treats the
  # FIRST entry as the default — the one bare `java` resolves to — and installs
  # the rest alongside it, reachable through `mise exec java@...` or a project
  # config. The projects on this workstation build on 17, so 17 is the default
  # and 21 is the one you opt into. Reordering this list silently changes which
  # JDK every unpinned build picks up.
  # DOTNET_EF_VERSION is assigned only through resolve_pin's nameref, so the
  # literal assignment is invisible to static analysis, and seeing
  # DOTNET_10_VERSION and DOTNET_8_VERSION assigned nearby, it is flagged as a
  # probable misspelling of one of those.
  # shellcheck disable=SC2153
  cat <<EOF_MISE
[tools]
java = ["${JAVA_17_VERSION}", "${JAVA_21_VERSION}"]
dotnet = ["${DOTNET_10_VERSION}", "${DOTNET_8_VERSION}"]
python = "${PYTHON_VERSION}"
node = "${NODE_VERSION}"
bun = "${BUN_VERSION}"
maven = "${MAVEN_VERSION}"
uv = "${UV_VERSION}"
"dotnet:dotnet-ef" = "${DOTNET_EF_VERSION}"
EOF_MISE

  # The two linters below go through mise rather than APT on purpose. Both are
  # in Debian/Ubuntu, but the packaged versions trail upstream by years — 0.9.0
  # against 0.11.0 upstream at the time of writing. A linter that silently
  # lacks the check you are relying on is worse than no linter, and a secret
  # scanner that predates a rule is worse still.
  #
  # Do not begin a comment line here with the linter's own name followed by a
  # space: it is read as a directive, fails to parse, and takes the rest of
  # this function's analysis with it.
  if (( SKIP_QUALITY_TOOLS == 0 )); then
    cat <<EOF_MISE_QUALITY
shellcheck = "${SHELLCHECK_VERSION}"
gitleaks = "${GITLEAKS_VERSION}"
EOF_MISE_QUALITY
  fi
}

write_managed_file() {
  local target="$1"
  local content="$2"
  local target_dir temp_file

  target_dir="$(dirname "$target")"
  mkdir -p "$target_dir"
  temp_file="$(mktemp)"
  TEMP_PATHS+=("$temp_file")
  printf '%s\n' "$content" > "$temp_file"

  if [[ -f "$target" ]] && cmp -s "$target" "$temp_file"; then
    rm -f "$temp_file"
    return
  fi

  mv "$temp_file" "$target"
}

configure_runtimes() {
  if (( SKIP_RUNTIMES == 1 )); then
    return
  fi

  local config
  config="$(render_mise_configuration)"
  log "Configuring mise runtimes in $MISE_TOOLCHAIN_CONFIG"

  if (( DRY_RUN == 1 )); then
    printf '%s\n' "$config"
    quote_command "$MISE_BIN" install
    (( UPGRADE == 0 )) || quote_command "$MISE_BIN" upgrade
    return
  fi

  write_managed_file "$MISE_TOOLCHAIN_CONFIG" "$config"
  MISE_YES=1 "$MISE_BIN" install
  if (( UPGRADE == 1 )); then
    MISE_YES=1 "$MISE_BIN" upgrade
  fi

  eval "$("$MISE_BIN" activate bash)"
}

install_python_quality_libraries() {
  if (( SKIP_RUNTIMES == 1 || SKIP_QUALITY_TOOLS == 1 )); then
    return
  fi

  # PyYAML is installed into the mise-managed interpreter, not a virtualenv,
  # because what needs it is `python3 -c "import yaml"` run by somebody else's
  # test suite. A test runner that degrades to a skip when a parser is missing
  # exits 0 with its strongest check silent: the suite reports success and the
  # thing it was meant to prove was never evaluated. Making the import succeed
  # by default is what closes that, and it cannot be closed from inside the
  # repository that suffers from it.
  local specifier="pyyaml"
  if [[ "$PYYAML_VERSION" != "latest" ]]; then
    specifier="pyyaml==$PYYAML_VERSION"
  fi

  log "Installing Python libraries for repository tooling"

  if (( DRY_RUN == 1 )); then
    quote_command "$MISE_BIN" exec -- python -m pip install --upgrade "$specifier"
    return
  fi

  local -a pip_command=("$MISE_BIN" exec -- python -m pip install "$specifier")
  if (( UPGRADE == 1 )) || [[ "$PYYAML_VERSION" == "latest" ]]; then
    pip_command=("$MISE_BIN" exec -- python -m pip install --upgrade "$specifier")
  fi

  if ! "${pip_command[@]}"; then
    # Not fatal. A workstation whose interpreter refuses this one library is
    # still a usable workstation, and failing the whole provisioning run here
    # would be out of proportion to what was lost.
    warn "Could not install $specifier into the mise-managed Python."
    warn "Test suites that skip when PyYAML is absent will keep skipping."
  fi
}

# OpenCode 2.x migrates its database in place on its first start, and upstream
# supports no downgrade. So the decision to install it is made on the DATA, not
# on the binary:
#
#   data present, installed binary not 2.x (including unreadable)
#       binary present  -> never install; leave it alone and warn (also under
#                          --upgrade)
#       no binary       -> stop before any mutation
#   data present, binary 2.x newer than the pin -> leave it alone and warn: an
#                          install would move a migrated database under an older
#                          binary
#   data present, binary 2.x not newer          -> normal; --upgrade moves to the pin
#   no data                                     -> normal
#
# "Data" is any opencode*.db in the data directory (the default channel is
# opencode.db, other channels opencode-<channel>.db; the -wal/-shm companions do
# not match), plus the file OPENCODE_DB names when it is set.
#
# Version detection runs `opencode --version`, which does not open the database.
OPENCODE_RUNBOOK="docs/opencode-service.md, section 'Moving an existing 1.x installation to 2.x'"

# Prints the existing OpenCode database files, one per line.
opencode_data_files() {
  local data_dir="${XDG_DATA_HOME:-$HOME/.local/share}/opencode" file
  for file in "$data_dir"/opencode*.db; do
    [[ -f "$file" ]] && printf '%s\n' "$file"
  done
  if [[ -n "${OPENCODE_DB:-}" ]]; then
    for file in "$OPENCODE_DB" "$data_dir/$OPENCODE_DB"; do
      [[ -f "$file" ]] && { printf '%s\n' "$file"; break; }
    done
  fi
  return 0
}

opencode_data_present() {
  [[ -n "$(opencode_data_files)" ]]
}

# Prints the path of the installed opencode binary, or nothing.
opencode_binary_path() {
  if [[ -x "$HOME/.opencode/bin/opencode" ]]; then
    printf '%s' "$HOME/.opencode/bin/opencode"
  else
    command -v opencode 2>/dev/null || true
  fi
}

# Prints the X.Y.Z version of the given binary, or nothing when it cannot be read.
opencode_binary_version() {
  local bin="$1" output
  if command -v timeout >/dev/null 2>&1; then
    output="$(timeout 10s "$bin" --version 2>/dev/null || true)"
  else
    output="$("$bin" --version 2>/dev/null || true)"
  fi
  grep -Eo '[0-9]+\.[0-9]+\.[0-9]+' <<<"$output" | head -n1 || true
}

# Succeeds when version $1 sorts strictly after version $2.
version_is_newer() {
  [[ "$1" != "$2" && "$(printf '%s\n%s\n' "$1" "$2" | sort -V | tail -n1)" == "$1" ]]
}

# A binary earlier on PATH than the one just installed wins in every shell that
# resolves it, so the pin would be silently ignored.
warn_if_opencode_is_shadowed() {
  local resolved
  resolved="$(command -v opencode 2>/dev/null || true)"
  [[ -x "$HOME/.opencode/bin/opencode" && -n "$resolved" \
    && "$resolved" != "$HOME/.opencode/bin/opencode" ]] || return 0
  warn "The opencode on PATH is $resolved, which shadows $HOME/.opencode/bin/opencode. Remove it or put ~/.opencode/bin first, or the pinned version is not the one that runs."
}

# Runs before anything is mutated: data with no binary to judge it by is the one
# state that must stop the whole run rather than one component.
preflight_opencode() {
  (( SKIP_OPENCODE == 0 )) || return 0
  opencode_data_present && [[ -z "$(opencode_binary_path)" ]] || return 0
  die "OpenCode data exists ($(opencode_data_files | head -n1)) but no opencode binary was found (none found in ~/.opencode/bin or on PATH). Installing 2.x would migrate that database in place, and upstream supports no downgrade. Re-run with --skip-opencode, then follow $OPENCODE_RUNBOOK."
}

install_opencode() {
  if (( SKIP_OPENCODE == 1 )); then
    log "Skipping OpenCode installation"
    return
  fi

  local binary version="" major=""
  binary="$(opencode_binary_path)"
  if [[ -n "$binary" ]]; then
    version="$(opencode_binary_version "$binary")"
    major="${version%%.*}"
  fi

  if opencode_data_present; then
    if [[ "$major" != "2" ]]; then
      preflight_opencode
      warn "OpenCode data exists and the installed binary ($binary) is not 2.x (version: ${version:-unreadable}). Leaving it untouched: installing 2.x would migrate that database in place, and upstream supports no downgrade. Follow $OPENCODE_RUNBOOK."
      return
    fi
    if version_is_newer "$version" "$OPENCODE_VERSION"; then
      warn "The installed OpenCode ($version, $binary) is newer than the pin ($OPENCODE_VERSION) and OpenCode data exists. Leaving it untouched: installing the pin would put a migrated database under an older binary. Raise the pin (catalog opencode= or ADT_OPENCODE_VERSION) instead."
      return
    fi
  fi

  if [[ -n "$binary" ]] && (( UPGRADE == 0 )); then
    log "OpenCode is already installed: $binary"
    warn_if_opencode_is_shadowed
    return
  fi

  log "Installing or updating OpenCode $OPENCODE_VERSION with the official 2.x installer"
  if (( DRY_RUN == 1 )); then
    info "Would install OpenCode $OPENCODE_VERSION from $OPENCODE_INSTALL_URL."
    return
  fi

  local installer current
  download_installer "$OPENCODE_INSTALL_URL"
  installer="$DOWNLOADED_INSTALLER"
  bash "$installer" --version "$OPENCODE_VERSION" --no-modify-path
  prepend_path "$HOME/.opencode/bin"
  export PATH
  hash -r
  command -v opencode >/dev/null 2>&1 || die "OpenCode installation completed but 'opencode' is not on PATH"
  current="$(opencode_binary_version "$HOME/.opencode/bin/opencode")"
  [[ "$current" == "$OPENCODE_VERSION" ]] || die "Expected OpenCode $OPENCODE_VERSION after installation; detected '${current:-unknown}'"
  warn_if_opencode_is_shadowed
  info "OpenCode can upgrade itself and so move past the pin. To keep the pin, set \"autoupdate\": false in the OpenCode config, or export OPENCODE_DISABLE_AUTOUPDATE=1 (a service unit should carry it; see docs/opencode-service.md). The installer does not write either."
}

# A mise shim is a symlink to mise itself, so it says nothing about how the
# tool behind it was installed. Resolve it to the real binary first.
claude_visible_path() {
  local path
  path="$(command -v claude 2>/dev/null || true)"
  if [[ "$path" == "$MISE_SHIMS_DIR/claude" && -x "$MISE_BIN" ]]; then
    path="$("$MISE_BIN" which claude 2>/dev/null || true)"
  fi
  printf '%s' "$path"
}

claude_npm_binary_for_path() {
  npm_binary_for_path "$1" claude @anthropic-ai/claude-code
}

claude_install_kind() {
  local path="$1"
  local resolved=""

  [[ -n "$path" ]] || { printf 'none\n'; return; }
  resolved="$(readlink -f -- "$path" 2>/dev/null || printf '%s' "$path")"

  if [[ "$resolved" == "$CLAUDE_NATIVE_ROOT/versions/"* ]]; then
    printf 'native\n'
    return
  fi

  if claude_npm_binary_for_path "$path" >/dev/null 2>&1; then
    printf 'npm\n'
    return
  fi

  printf 'unknown\n'
}

# Leaves ~/.claude and ~/.claude.json alone: they hold settings, sessions and
# credentials, and the native install reads the same files the npm one wrote.
repair_claude_installations() {
  local attempts=0 path kind npm_bin

  log "Repairing Claude Code installation state"

  while (( attempts < 4 )); do
    hash -r
    path="$(claude_visible_path)"
    kind="$(claude_install_kind "$path")"

    case "$kind" in
      none)
        return
        ;;
      native)
        info "Removing native Claude Code binaries while preserving ~/.claude configuration and credentials."
        run rm -f "$HOME/.local/bin/claude"
        run rm -rf "$CLAUDE_NATIVE_ROOT/versions"
        ;;
      npm)
        npm_bin="$(claude_npm_binary_for_path "$path")" || \
          die "Claude Code at '$path' looks npm-managed, but the owning npm executable could not be resolved."
        info "Removing npm-managed @anthropic-ai/claude-code at $path using $npm_bin."
        if (( DRY_RUN == 1 )); then
          quote_command "$npm_bin" uninstall -g @anthropic-ai/claude-code
        else
          "$npm_bin" uninstall -g @anthropic-ai/claude-code
          # Otherwise a stale shim keeps answering `command -v claude`.
          [[ -x "$MISE_BIN" ]] && "$MISE_BIN" reshim >/dev/null 2>&1 || true
        fi
        ;;
      unknown)
        die "Claude Code is available at '$path', but its install method is not recognized. Remove it manually or adjust PATH before using --repair-claude."
        ;;
    esac

    (( attempts += 1 ))
    if (( DRY_RUN == 1 )); then
      return
    fi
  done

  die "Claude Code repair could not reach a clean installation state"
}

# The native installer, not npm: an npm install belongs to one mise Node
# version and vanishes from PATH when Node moves, and it does not self-update.
# `mise activate` puts Node's bin ahead of ~/.local/bin, so a leftover npm copy
# would shadow the native one; that is why an npm install is refused rather
# than installed alongside.
install_claude() {
  if (( SKIP_CLAUDE == 1 )); then
    log "Skipping Claude Code installation"
    return
  fi

  local path kind installer
  path="$(claude_visible_path)"
  kind="$(claude_install_kind "$path")"

  if (( REPAIR_CLAUDE == 1 )); then
    repair_claude_installations
    path=""
    kind="none"
  elif [[ "$kind" == "npm" || "$kind" == "unknown" ]]; then
    die "A non-native Claude Code installation is active at '$path'. Re-run with --repair-claude to migrate a recognized npm installation safely."
  fi

  if [[ "$kind" == "native" && $UPGRADE -eq 0 ]]; then
    log "Claude Code native is already installed: $path"
    return
  fi

  log "Installing or updating Claude Code with the official native installer"
  if (( DRY_RUN == 1 )); then
    info "Would install Claude Code into $HOME/.local/bin from $CLAUDE_INSTALL_URL."
    return
  fi

  download_installer "$CLAUDE_INSTALL_URL"
  installer="$DOWNLOADED_INSTALLER"
  mkdir -p "$HOME/.local/bin"
  # latest, not the installer's default stable channel: it matches the
  # @latest the npm install used to take.
  bash "$installer" latest
  hash -r

  path="$(claude_visible_path)"
  kind="$(claude_install_kind "$path")"
  [[ "$kind" == "native" ]] || die "Claude Code installation did not resolve to the expected native layout (found '$path')"
}

codex_visible_path() {
  command -v codex 2>/dev/null || true
}

# Prints the npm executable that owns the global package behind a binary on
# PATH, so the uninstall runs against the right prefix. Under mise that is the
# npm of the Node version that installed it, not whichever npm is current.
npm_binary_for_path() {
  local path="$1"
  local bin_name="$2"
  local package="$3"
  local prefix=""
  local candidate=""
  local resolved=""
  local npm_prefix=""

  [[ -n "$path" ]] || return 1
  resolved="$(readlink -f -- "$path" 2>/dev/null || printf '%s' "$path")"

  if [[ "$path" == */bin/"$bin_name" ]]; then
    prefix="${path%/bin/"$bin_name"}"
    candidate="$prefix/bin/npm"

    if [[ -x "$candidate" ]]; then
      if "$candidate" ls -g --depth=0 "$package" >/dev/null 2>&1 || \
         [[ "$resolved" == "$prefix/lib/node_modules/$package/"* ]]; then
        printf '%s\n' "$candidate"
        return 0
      fi
    fi
  fi

  if command -v npm >/dev/null 2>&1; then
    npm_prefix="$(npm prefix -g 2>/dev/null || true)"
    if [[ -n "$npm_prefix" && "$path" == "$npm_prefix/bin/"* ]] && \
       npm ls -g --depth=0 "$package" >/dev/null 2>&1; then
      command -v npm
      return 0
    fi
  fi

  return 1
}

codex_npm_binary_for_path() {
  npm_binary_for_path "$1" codex @openai/codex
}

codex_install_kind() {
  local path="$1"
  local resolved=""

  [[ -n "$path" ]] || { printf 'none\n'; return; }
  resolved="$(readlink -f -- "$path" 2>/dev/null || printf '%s' "$path")"

  if [[ "$resolved" == "$CODEX_STANDALONE_ROOT/"* ]]; then
    printf 'standalone\n'
    return
  fi

  if codex_npm_binary_for_path "$path" >/dev/null 2>&1; then
    printf 'npm\n'
    return
  fi

  if command -v bun >/dev/null 2>&1 && [[ "$path" == *"/.bun/"* ]]; then
    printf 'bun\n'
    return
  fi

  printf 'unknown\n'
}

repair_codex_installations() {
  local attempts=0 path kind

  log "Repairing Codex CLI installation state"

  while (( attempts < 4 )); do
    hash -r
    path="$(codex_visible_path)"
    kind="$(codex_install_kind "$path")"

    case "$kind" in
      none)
        return
        ;;
      standalone)
        info "Removing installer-owned standalone Codex files while preserving $CODEX_HOME configuration and credentials."
        run rm -f "$HOME/.local/bin/codex" "$HOME/.local/bin/codex-code-mode-host"
        run rm -rf "$CODEX_STANDALONE_ROOT"
        ;;
      npm)
        local npm_bin
        npm_bin="$(codex_npm_binary_for_path "$path")" || \
          die "Codex at '$path' looks npm-managed, but the owning npm executable could not be resolved."
        info "Removing npm-managed @openai/codex at $path using $npm_bin."
        if (( DRY_RUN == 1 )); then
          quote_command "$npm_bin" uninstall -g @openai/codex
        else
          "$npm_bin" uninstall -g @openai/codex
        fi
        ;;
      bun)
        info "Removing bun-managed @openai/codex at $path."
        if (( DRY_RUN == 1 )); then
          quote_command bun remove -g @openai/codex
        else
          bun remove -g @openai/codex
        fi
        ;;
      unknown)
        die "Codex is available at '$path', but its install method is not recognized. Remove it manually or adjust PATH before using --repair-codex."
        ;;
    esac

    (( attempts += 1 ))
    if (( DRY_RUN == 1 )); then
      return
    fi
  done

  die "Codex repair could not reach a clean installation state"
}

install_codex() {
  if (( SKIP_CODEX == 1 )); then
    log "Skipping Codex CLI installation"
    return
  fi

  local path kind installer
  path="$(codex_visible_path)"
  kind="$(codex_install_kind "$path")"

  if (( REPAIR_CODEX == 1 )); then
    repair_codex_installations
    path=""
    kind="none"
  elif [[ "$kind" == "npm" || "$kind" == "bun" || "$kind" == "unknown" ]]; then
    die "A non-standalone Codex installation is active at '$path'. Re-run with --repair-codex to migrate recognized npm/bun installations safely."
  fi

  if [[ "$kind" == "standalone" && $UPGRADE -eq 0 ]]; then
    log "Codex standalone is already installed: $path"
    return
  fi

  log "Installing or updating Codex CLI with the official standalone installer"
  if (( DRY_RUN == 1 )); then
    info "Would install Codex into $HOME/.local/bin from $CODEX_INSTALL_URL."
    return
  fi

  download_installer "$CODEX_INSTALL_URL"
  installer="$DOWNLOADED_INSTALLER"
  mkdir -p "$HOME/.local/bin"
  CODEX_NON_INTERACTIVE=1 CODEX_INSTALL_DIR="$HOME/.local/bin" sh "$installer"
  hash -r

  path="$(codex_visible_path)"
  kind="$(codex_install_kind "$path")"
  [[ "$kind" == "standalone" ]] || die "Codex installation did not resolve to the expected standalone layout"
}

install_openspec() {
  if (( SKIP_OPENSPEC == 1 )); then
    log "Skipping OpenSpec installation"
    return
  fi

  local current=""
  if command -v openspec >/dev/null 2>&1; then
    current="$(openspec --version 2>/dev/null | grep -Eo '[0-9]+\.[0-9]+\.[0-9]+' | head -n1 || true)"
  fi

  if [[ "$current" == "$OPENSPEC_VERSION" ]]; then
    log "OpenSpec $OPENSPEC_VERSION is already installed"
    return
  fi

  log "Installing pinned OpenSpec $OPENSPEC_VERSION"
  if (( DRY_RUN == 1 )); then
    quote_command npm install -g "@fission-ai/openspec@$OPENSPEC_VERSION"
    return
  fi

  command -v npm >/dev/null 2>&1 || die "npm is required to install OpenSpec; install runtimes or remove --skip-runtimes"
  npm install -g "@fission-ai/openspec@$OPENSPEC_VERSION"
  hash -r

  current="$(openspec --version 2>/dev/null | grep -Eo '[0-9]+\.[0-9]+\.[0-9]+' | head -n1 || true)"
  [[ "$current" == "$OPENSPEC_VERSION" ]] || die "Expected OpenSpec $OPENSPEC_VERSION after installation; detected '${current:-unknown}'"
}

configure_opencode_superpowers() {
  if (( SKIP_SUPERPOWERS == 1 )); then
    log "Skipping OpenCode Superpowers configuration"
    return
  fi

  local plugin="$SUPERPOWERS_PLUGIN_BASE#$SUPERPOWERS_REF"
  local config_dir temp_file backup_file
  config_dir="$(dirname "$OPENCODE_CONFIG")"

  log "Configuring Superpowers $SUPERPOWERS_REF for OpenCode"

  if (( DRY_RUN == 1 )); then
    info "Would ensure '$plugin' is the only Superpowers entry in $OPENCODE_CONFIG."
    return
  fi

  mkdir -p "$config_dir"

  local shape
  shape="$(opencode_config_shape "$OPENCODE_CONFIG")"
  case "$shape" in
    empty | v2) ;;
    v1) die_opencode_v1_config ;;
    *) die_opencode_unparseable_config ;;
  esac

  if [[ "$shape" == empty ]]; then
    jq -n --arg plugin "$plugin" '{
      "$schema": "https://opencode.ai/config.json",
      "update": "disable",
      "plugins": [$plugin]
    }' > "$OPENCODE_CONFIG"
    return
  fi

  if ! jq empty "$OPENCODE_CONFIG" >/dev/null 2>&1; then
    if opencode_superpowers_configured; then
      info "Superpowers $SUPERPOWERS_REF is already configured in non-strict JSON: $OPENCODE_CONFIG"
      return
    fi
    die "Could not confirm Superpowers $SUPERPOWERS_REF as a standalone plugin entry in $OPENCODE_CONFIG; put this entry on its own line without a trailing comment, or use --skip-superpowers: $plugin"
  fi

  backup_file="$OPENCODE_CONFIG.pre-agentic-dev-toolkit"
  [[ -e "$backup_file" ]] || cp "$OPENCODE_CONFIG" "$backup_file"

  temp_file="$(mktemp)"
  TEMP_PATHS+=("$temp_file")

  if jq --arg plugin "$plugin" --arg base "$SUPERPOWERS_PLUGIN_BASE" '
      .["$schema"] = (.["$schema"] // "https://opencode.ai/config.json") |
      if .plugins == null then
        .plugins = [$plugin]
      elif (.plugins | type) == "array" then
        .plugins = ([.plugins[] | select((type != "string") or (startswith($base) | not))] + [$plugin])
      else
        error("the existing .plugins value is not an array")
      end
    ' "$OPENCODE_CONFIG" > "$temp_file"; then
    if ! cmp -s "$OPENCODE_CONFIG" "$temp_file"; then
      mv "$temp_file" "$OPENCODE_CONFIG"
    else
      rm -f "$temp_file"
    fi
  else
    rm -f "$temp_file"
    warn "Could not update the plugin array in $OPENCODE_CONFIG; the file was left unchanged."
  fi
}

install_karpathy_skill() {
  if (( SKIP_KARPATHY == 1 )); then
    log "Skipping the Karpathy guidelines skill"
    return
  fi

  # Two destinations cover three harnesses. Claude Code reads ~/.claude/skills
  # and Codex reads $CODEX_HOME/skills; OpenCode reads BOTH of those in addition
  # to its own directory, so a third copy under ~/.config/opencode/skills would
  # be dead weight. The absence is deliberate — do not "fix" it.
  #
  # Only the skill file is installed. Upstream also ships AGENTS.md, CLAUDE.md
  # and editor rule-file adapters carrying the same text; those would collide
  # with instruction files a project already owns, and a skill is loaded on
  # demand rather than occupying every prompt.
  #
  # Deliberately independent of --skip-claude and --skip-codex: those decline to
  # install a harness, not to configure one, and the Claude Code directory
  # serves OpenCode whether or not Claude Code is present.
  local claude_skill="$HOME/.claude/skills/karpathy-guidelines/SKILL.md"
  local codex_skill="$CODEX_HOME/skills/karpathy-guidelines/SKILL.md"
  local url="$KARPATHY_RAW_BASE/$KARPATHY_REF/$KARPATHY_SKILL_PATH"

  log "Installing the Karpathy guidelines skill ($KARPATHY_REF)"

  if (( DRY_RUN == 1 )); then
    info "Would download $url and write it to:"
    info "  $claude_skill (Claude Code and OpenCode)"
    info "  $codex_skill (Codex)"
    return
  fi

  local expected_sha
  if [[ "$KARPATHY_REF" == "$KARPATHY_DEFAULT_REF" ]]; then
    # The pin is authoritative for the pinned ref. Honouring a caller-supplied
    # digest here would let --karpathy-sha256 authorise different content at the
    # pinned commit, which is the one thing the pin exists to prevent.
    [[ -z "$KARPATHY_SHA256" || "${KARPATHY_SHA256,,}" == "$KARPATHY_DEFAULT_SHA256" ]] || \
      die "--karpathy-sha256 conflicts with the digest pinned for the default ref; pass --karpathy-ref too if you mean to install different content"
    expected_sha="$KARPATHY_DEFAULT_SHA256"
  else
    # A custom ref has content the built-in digest cannot describe. This file
    # becomes standing instructions to every coding agent on the machine, so it
    # is not installed on trust alone.
    [[ -n "$KARPATHY_SHA256" ]] || \
      die "--karpathy-ref '$KARPATHY_REF' also requires --karpathy-sha256; refusing to install unverified agent instructions"
    expected_sha="${KARPATHY_SHA256,,}"
  fi

  [[ "$expected_sha" =~ ^[0-9a-f]{64}$ ]] || die "Not a SHA-256 digest: $expected_sha"

  local temp_file actual_sha target staged
  temp_file="$(mktemp)"
  TEMP_PATHS+=("$temp_file")

  # --url marks the URL explicitly. curl treats a bare `--` as "every remaining
  # argument is a URL", which would silently swallow -o and print to stdout.
  curl -fsSL --proto '=https' --proto-redir '=https' -o "$temp_file" --url "$url" || \
    die "Could not download the Karpathy skill from $url"

  actual_sha="$(sha256sum -- "$temp_file" | cut -d' ' -f1)"
  [[ "$actual_sha" == "$expected_sha" ]] || \
    die "Karpathy skill checksum mismatch: expected $expected_sha, got $actual_sha"
  # Zero-invocation provenance for the install receipt: the digest just
  # verified above, recorded once rather than recomputed later.
  INSTALLED_KARPATHY_SHA256="$actual_sha"

  # Every harness resolves a skill by the name in its frontmatter, which must
  # equal the containing directory. A file that fails this is silently ignored
  # at load time, so it is worth catching here instead.
  [[ "$(sed -n 's/^name: //p' "$temp_file" | head -n1)" == "karpathy-guidelines" ]] || \
    die "The downloaded skill does not declare 'name: karpathy-guidelines'"

  # The verified file is copied byte for byte rather than round-tripped through
  # a shell string, which would strip its trailing newline and install content
  # the digest above never covered.
  #
  # Staging beside the target and moving into place keeps the replacement
  # atomic, so an interrupted run cannot leave a truncated skill behind, and
  # replaces a symlink rather than writing through it to whatever it points at.
  # mktemp creates its file 0600, so the mode is always set explicitly.
  for target in "$claude_skill" "$codex_skill"; do
    mkdir -p -- "$(dirname -- "$target")"
    if [[ -f "$target" && ! -L "$target" ]] && cmp -s -- "$target" "$temp_file"; then
      chmod 644 -- "$target"
      continue
    fi
    staged="$target.adt-staged.$$"
    TEMP_PATHS+=("$staged")
    cp -- "$temp_file" "$staged"
    chmod 644 -- "$staged"
    # -T refuses to descend into a directory standing where the file belongs.
    mv -Tf -- "$staged" "$target"
  done
}

is_wsl() {
  # ADT_FORCE_WSL exists so the test suite can exercise both branches on either
  # kind of host; it is not something an installation needs to set.
  case "${ADT_FORCE_WSL:-}" in
    1) return 0 ;;
    0) return 1 ;;
  esac

  [[ -e /proc/sys/fs/binfmt_misc/WSLInterop ]] && return 0
  [[ -n "${WSL_DISTRO_NAME:-}" ]] && return 0
  [[ -r /proc/version ]] && grep -qi microsoft /proc/version && return 0
  return 1
}

render_git_credential_helper() {
  # Git Credential Manager is a Windows program invoked by Linux git, and two
  # boundaries sit between them. Both have to be crossed for GCM to be
  # configurable at all from this side, which is the entire reason this wrapper
  # is generated rather than GCM being named directly as credential.helper.
  #
  #   1. GCM cannot read this side's git config. It shells out to *Windows* git,
  #      whose global config is C:\Users\<name>\.gitconfig, not ~/.gitconfig. A
  #      `credential.interactive` set here is invisible to it, and so is a
  #      `git -c` override, which travels in GIT_CONFIG_PARAMETERS.
  #   2. GCM cannot read this side's environment. WSL passes no Linux variable
  #      into a Windows process unless that variable is named in WSLENV.
  #
  # So the only route that reaches GCM is: export the variable *and* name it in
  # WSLENV. Doing either alone is silently ineffective, which is what makes this
  # worth generating from one place instead of leaving it to be rediscovered.
  cat <<'EOF_HELPER_HEAD'
#!/usr/bin/env bash
# git-credential-manager-wsl - run the Windows Git Credential Manager from WSL
# without letting it hang a session that has no human in it.
#
# Generated by the agentic-dev-toolkit installer. Local edits are replaced on the
# next run; change the installer instead.
#
# Left to itself, GCM answers a credential request it cannot satisfy from cache
# by opening an embedded web view and waiting. In an agent harness, a cron job or
# CI there is nobody to answer that window, so the caller hangs indefinitely
# rather than failing. This wrapper tells GCM never to prompt when no terminal is
# reachable, which turns that hang into a one-second error:
#
#     fatal: Cannot prompt because user interactivity has been disabled.
#
# When a terminal IS reachable nothing is changed and GCM prompts as always.
#
# Two details are load-bearing.
#
# GCM is a Windows process, so a Linux variable reaches it only if WSLENV names
# it. Exporting GCM_INTERACTIVE without appending it to WSLENV does nothing at
# all, and gives every appearance of having worked.
#
# The terminal test asks whether /dev/tty can be *opened*, not whether a file
# descriptor is a tty. Git hands every credential helper pipes on stdin and
# stdout by protocol, so an fd test would misread every interactive run as
# headless; and a human who pipes git's output still has a controlling terminal,
# so this way they keep their prompt.

set -Eeuo pipefail
IFS=$'\n\t'

EOF_HELPER_HEAD

  # The delegate path is baked in at install time rather than resolved at run
  # time: this file is machine-specific already, and a wrapper that guesses where
  # GCM lives would fail later and less clearly than one that states it.
  # The ${GCM_EXE:-...} is emitted literally, to be expanded by the generated
  # script at run time rather than here.
  # shellcheck disable=SC2016
  printf 'GCM_EXE="${GCM_EXE:-%s}"\n' "$GCM_WINDOWS_PATH"

  cat <<'EOF_HELPER_BODY'

if [[ ! -x "$GCM_EXE" ]]; then
  printf '%s: credential manager not executable: %s\n' "${0##*/}" "$GCM_EXE" >&2
  printf '%s: pass --gcm-path to the installer, or install Git for Windows\n' "${0##*/}" >&2
  exit 1
fi

# Only decide when the caller has not. An explicit GCM_INTERACTIVE always wins,
# which is the escape hatch for authenticating from a non-tty context on purpose.
#
# The 2>/dev/null comes *before* the input redirect deliberately: bash applies
# redirections left to right, so with it second the shell's own "No such device
# or address" for the failed open escapes to stderr and lands in git's output.
if [[ -z "${GCM_INTERACTIVE:-}" ]] && ! : 2>/dev/null < /dev/tty; then
  export GCM_INTERACTIVE=never
fi

# Append rather than assign: WSLENV is shared, and clobbering it would silently
# strip whatever else depends on it.
if [[ -n "${GCM_INTERACTIVE:-}" ]]; then
  case ":${WSLENV:-}:" in
    *:GCM_INTERACTIVE:*) ;;
    *) export WSLENV="${WSLENV:+${WSLENV}:}GCM_INTERACTIVE" ;;
  esac
fi

exec "$GCM_EXE" "$@"
EOF_HELPER_BODY
}

configure_git_credential_helper() {
  if (( SKIP_GIT_CREDENTIAL == 1 )); then
    return
  fi

  # Off WSL there is no Windows credential manager to delegate to and no interop
  # boundary to cross, so the wrapper would be inert. Skip without comment: this
  # is the expected state on a plain Debian host, not a degraded one.
  if ! is_wsl; then
    return
  fi

  local content
  content="$(render_git_credential_helper)"

  log "Configuring the WSL Git credential wrapper at $GIT_CREDENTIAL_WRAPPER"

  if [[ ! -e "$GCM_WINDOWS_PATH" ]]; then
    warn "Git Credential Manager was not found at $GCM_WINDOWS_PATH."
    warn "The wrapper is still installed; correct the path with --gcm-path."
  fi

  if (( DRY_RUN == 1 )); then
    printf '%s\n' "$content"
    quote_command chmod 755 "$GIT_CREDENTIAL_WRAPPER"
  else
    write_managed_file "$GIT_CREDENTIAL_WRAPPER" "$content"
    chmod 755 "$GIT_CREDENTIAL_WRAPPER"
  fi

  # Adopting credential.helper is a change to the user's own git configuration,
  # so it happens only when nothing else owns the setting. A helper the user
  # chose deliberately is left alone and reported, because silently redirecting
  # where a machine's credentials come from is not the installer's call.
  local -a helpers=()
  mapfile -t helpers < <(git config --global --get-all credential.helper 2>/dev/null || true)

  if (( ${#helpers[@]} == 0 )); then
    run git config --global credential.helper "$GIT_CREDENTIAL_WRAPPER"
    return
  fi

  if (( ${#helpers[@]} == 1 )); then
    case "${helpers[0]}" in
      "$GIT_CREDENTIAL_WRAPPER")
        info "credential.helper already points at the wrapper."
        return
        ;;
      *git-credential-manager.exe)
        # The pre-wrapper arrangement: GCM named directly. This is the case the
        # wrapper exists to replace, so adopting it is an upgrade, not a seizure.
        info "Replacing a direct Git Credential Manager helper with the wrapper."
        run git config --global credential.helper "$GIT_CREDENTIAL_WRAPPER"
        return
        ;;
    esac
  fi

  warn "credential.helper is already set to something else; leaving it unchanged:"
  local helper
  for helper in "${helpers[@]}"; do
    warn "  $helper"
  done
  warn "To adopt the wrapper, run:"
  warn "  git config --global credential.helper $GIT_CREDENTIAL_WRAPPER"
}

render_docker_wincred_shim() {
  cat <<'EOF_DOCKER_WINCRED_HEAD'
#!/usr/bin/env bash
# docker-credential-wincred.exe - expose Rancher Desktop's Windows credential
# helper to Docker in WSL without adding Rancher's win32/bin directory to PATH.
#
# Generated by the agentic-dev-toolkit installer. Local edits are replaced on the
# next run; change the installer instead.

set -Eeuo pipefail
IFS=$'\n\t'

EOF_DOCKER_WINCRED_HEAD

  printf 'DOCKER_WINCRED_DEFAULT=%q\n' "$DOCKER_WINCRED_WINDOWS_PATH"
  # Emitted literally so verification can substitute a protocol-preserving
  # stub without reaching Windows Credential Manager.
  # shellcheck disable=SC2016
  printf 'DOCKER_WINCRED_EXE="${DOCKER_WINCRED_EXE:-$DOCKER_WINCRED_DEFAULT}"\n'

  cat <<'EOF_DOCKER_WINCRED_BODY'

if [[ ! -x "$DOCKER_WINCRED_EXE" ]]; then
  printf '%s: Rancher Desktop credential helper not executable: %s\n' "${0##*/}" "$DOCKER_WINCRED_EXE" >&2
  printf '%s: pass --docker-wincred-path to the installer, or install Rancher Desktop\n' "${0##*/}" >&2
  exit 127
fi

exec "$DOCKER_WINCRED_EXE" "$@"
EOF_DOCKER_WINCRED_BODY
}

configure_docker_wincred_shim() {
  (( SKIP_DOCKER_WINCRED == 0 )) || return 0
  is_wsl || return 0

  [[ "$DOCKER_WINCRED_WINDOWS_PATH" == /* ]] ||
    die "--docker-wincred-path must be an absolute WSL path: $DOCKER_WINCRED_WINDOWS_PATH"

  local content
  content="$(render_docker_wincred_shim)"

  log "Configuring the Rancher Desktop Docker credential shim at $DOCKER_WINCRED_SHIM"

  if [[ -e "$DOCKER_WINCRED_SHIM" || -L "$DOCKER_WINCRED_SHIM" ]] &&
    ! grep -qF '# docker-credential-wincred.exe - expose Rancher Desktop' "$DOCKER_WINCRED_SHIM" 2>/dev/null; then
    die "refusing to replace unmanaged Docker credential helper at $DOCKER_WINCRED_SHIM; move it or use --skip-docker-wincred"
  fi

  if [[ ! -x "$DOCKER_WINCRED_WINDOWS_PATH" ]]; then
    warn "Rancher Desktop's Docker credential helper was not found at $DOCKER_WINCRED_WINDOWS_PATH."
    warn "The shim is still installed; correct the path with --docker-wincred-path."
  fi

  if (( DRY_RUN == 1 )); then
    printf '%s\n' "$content"
    quote_command chmod 755 "$DOCKER_WINCRED_SHIM"
  else
    write_managed_file "$DOCKER_WINCRED_SHIM" "$content"
    chmod 755 "$DOCKER_WINCRED_SHIM"
  fi
}

render_az_shim() {
  # The same interop shape as render_git_credential_helper: a Windows program
  # reached from WSL, generated from one place so the boundary rules are not
  # rediscovered by hand. What differs is why the Windows side is used at all,
  # and why the generated file restricts what it will run.
  #
  # Why not simply install the Azure CLI into WSL. The CLI's token cache on
  # Windows is DPAPI-encrypted under C:\Users\<user>\.azure, so a Linux process
  # cannot read it. A WSL-native `az` would therefore need a second `az login`
  # and a second credential store to keep alive. Running the Windows CLI keeps
  # exactly one login, shared by both sides.
  #
  # Why the allowlist is this narrow. The Azure MCP servers carry no credential
  # of their own: they authenticate through Azure.Identity's
  # ChainedTokenCredential, and on a WSL workstation every other link of that
  # chain is unavailable -- no EnvironmentCredential variables, no Visual
  # Studio, no msalruntime for the VS Code broker, no PowerShell and no azd. The
  # libsecret runtime is installed for the Azure DevOps MCP's optional native
  # authentication integration, but no Secret Service or keyring is provided.
  # For this Azure.Identity chain, the Azure CLI link remains the reliable
  # non-interactive path and is reached by a single call:
  #
  #     az account get-access-token --output json --resource <resource>
  #
  # So the allowlist below is the whole set of verbs that call and routine
  # account inspection need. Everything else an agent might reach for -- every
  # create, delete and update against a live subscription -- has to be asked
  # for deliberately, which is what AZ_UNSAFE is.
  #
  # Note for anyone reading output: `account get-access-token` prints a bearer
  # token on stdout. It belongs in no transcript, log or issue.
  cat <<'EOF_AZ_HEAD'
#!/usr/bin/env bash
# az - run the Windows Azure CLI from WSL, restricted to read-only verbs.
#
# Generated by the agentic-dev-toolkit installer. Local edits are replaced on the
# next run; change the installer instead.
#
# The Azure CLI's token cache on Windows is DPAPI-encrypted, so a Linux process
# cannot read it and a WSL-native install would need its own second login. This
# delegates to the Windows CLI instead, so one login serves both sides.
#
# The allowlist is what makes the single login safe to leave reachable by an
# agent: the credential chain used by the Azure MCP servers needs exactly
# `account get-access-token`, and nothing here can change a subscription unless
# a human types AZ_UNSAFE=1.
#
# `account get-access-token` prints a bearer token on stdout. Keep it out of
# transcripts, logs and issues.
#
# Two interop details, the same ones as git-credential-manager-wsl beside it:
#  - the delegate is a Windows process, so a Linux environment variable reaches
#    it only if WSLENV names it. Setting AZURE_CONFIG_DIR or a proxy variable in
#    bash alone will not take effect.
#  - it resolves relative paths against a Windows current directory, so any
#    argument naming a file wants an absolute Windows path.
#
# az.cmd is deliberately not the delegate: it is a batch file and would need
# cmd.exe. python.exe is a real PE, so WSL's binfmt_misc runs it directly, and
# `-m azure.cli` is what az.cmd invokes internally anyway.

set -Eeuo pipefail
IFS=$'\n\t'

EOF_AZ_HEAD

  # Baked in at install time rather than resolved at run time, for the same
  # reason as the credential wrapper's delegate: this file is machine-specific
  # already, and a shim that guessed would fail later and less clearly than one
  # that states where it looked. The ${AZ_PY:-...} is emitted literally, to be
  # expanded by the generated script.
  # shellcheck disable=SC2016
  printf 'AZ_PY="${AZ_PY:-%s}"\n' "$AZ_WINDOWS_PATH"

  cat <<'EOF_AZ_BODY'

if [[ ! -x "$AZ_PY" ]]; then
  printf '%s: Windows Azure CLI not found at: %s\n' "${0##*/}" "$AZ_PY" >&2
  printf '%s: check the install on the Windows side, or pass --az-path to the installer\n' "${0##*/}" >&2
  exit 127
fi

# $* joins on the first character of IFS, which this script sets to a newline.
# The refusal below quotes the command the caller typed and offers it back with
# AZ_UNSAFE=1 in front, so it joins on a space instead: a suggestion printed one
# word per line cannot be copied and run, which is the only thing that message
# is for.
quoted_args() {
  local IFS=' '
  printf '%s' "$*"
}

if [[ "${AZ_UNSAFE:-0}" != "1" ]]; then
  ok=0
  case "${1:-}" in
    ""|version|login|logout|--version|--help|-h)
      ok=1 ;;
    account)
      case "${2:-}" in
        get-access-token|show|list) ok=1 ;;
      esac ;;
  esac

  if (( ok != 1 )); then
    typed="$(quoted_args "$@")"
    printf '%s: '\''%s'\'' is not in this shim'\''s read-only allowlist.\n' "${0##*/}" "$typed" >&2
    printf '%s: allowed - version, login, logout, account {get-access-token,show,list}\n' "${0##*/}" >&2
    printf '%s: to run it anyway, deliberately:  AZ_UNSAFE=1 az %s\n' "${0##*/}" "$typed" >&2
    exit 1
  fi
fi

exec "$AZ_PY" -m azure.cli "$@"
EOF_AZ_BODY
}

configure_az_shim() {
  if (( SKIP_AZ_SHIM == 1 )); then
    return
  fi

  # Off WSL there is no Windows Azure CLI to delegate to, and a machine that
  # needs `az` there installs it natively with no DPAPI cache in the way. Skip
  # without comment: this is the expected state on a plain Debian host.
  if ! is_wsl; then
    return
  fi

  local content
  content="$(render_az_shim)"

  log "Configuring the WSL Azure CLI shim at $AZ_SHIM"

  if [[ ! -e "$AZ_WINDOWS_PATH" ]]; then
    warn "The Windows Azure CLI was not found at $AZ_WINDOWS_PATH."
    warn "The shim is still installed; correct the path with --az-path."
  fi

  # ~/.local/bin is prepended to PATH, so this file becomes `az` for everything
  # on the machine. Taking over a WSL-native Azure CLI somebody installed on
  # purpose is reported rather than done quietly -- the same rule the credential
  # helper follows about settings it does not own. It is still installed,
  # because being asked for it is what this function means.
  local shadowed
  if shadowed="$(command -v az 2>/dev/null)" && [[ "$shadowed" != "$AZ_SHIM" ]]; then
    warn "An Azure CLI is already on PATH at $shadowed."
    warn "The shim at $AZ_SHIM will shadow it; use --skip-az-shim to keep it."
  fi

  if (( DRY_RUN == 1 )); then
    printf '%s\n' "$content"
    quote_command chmod 755 "$AZ_SHIM"
  else
    write_managed_file "$AZ_SHIM" "$content"
    chmod 755 "$AZ_SHIM"
  fi
}

configure_project() {
  [[ -n "$PROJECT_PATH" ]] || return 0

  local project
  project="$(realpath -m "$PROJECT_PATH")"

  [[ -d "$project" ]] || die "Project directory does not exist: $project"
  [[ -d "$project/.git" || -f "$project/.git" ]] || die "Project is not a Git repository: $project"

  if (( DRY_RUN == 0 )); then
    command -v openspec >/dev/null 2>&1 || die "OpenSpec is required for --project. Install it first or remove --skip-openspec."
  fi

  if [[ -e "$project/.envrc" ]]; then
    info "Preserving existing direnv configuration: $project/.envrc"
  else
    log "Creating direnv configuration in $project/.envrc"
    if (( DRY_RUN == 1 )); then
      printf '%s\n' 'dotenv_if_exists .env.local'
    else
      printf '%s\n' 'dotenv_if_exists .env.local' > "$project/.envrc"
    fi
    info "Review $project/.envrc, then run: cd $project && direnv allow"
  fi

  log "Initializing or refreshing OpenSpec in $project"
  if (( DRY_RUN == 1 )); then
    printf '+ cd %q\n' "$project"
    quote_command openspec init --force --tools "$OPENSPEC_TOOLS" --profile core
    quote_command openspec update
    return
  fi

  (
    cd "$project"
    openspec init --force --tools "$OPENSPEC_TOOLS" --profile core
    openspec update
  )
}

# serialize_catalog_set SET_NAME
# Prints the members of the named associative array as a comma-joined list,
# walked in CANONICAL CATALOG ORDER rather than the set's own hash order --
# that is what makes skipped= and overridden= reproducible across runs.
# ss_* local names: no caller may pass a set literally named ss_set.
serialize_catalog_set() {
  local -n ss_set="$1"
  local key out=""
  for key in "${CATALOG_ORDER[@]}"; do
    if [[ -n "${ss_set[$key]+set}" ]]; then
      out="${out:+$out,}$key"
    fi
  done
  printf '%s' "$out"
}

# populate_skipped_set OUT_ARRAY
# Fills the named associative array with the catalog keys the current run's
# --skip-* flags expand to. Shared by skipped_keys, which serializes it for
# the receipt's skipped= value, and write_installed_versions, which must probe
# none of them. --skip-runtimes implies the three quality tools because three
# separate gates produce that effect elsewhere (configure_runtimes returns
# before rendering them, render_mise_configuration gates only on
# SKIP_QUALITY_TOOLS, and install_python_quality_libraries gates on either
# flag); --skip-claude, --skip-codex and --skip-git-credential contribute
# nothing, because those components have no catalog key at all.
populate_skipped_set() {
  local -n ps_set="$1"
  local key
  if (( SKIP_RUNTIMES == 1 )); then
    for key in java-17 java-21 dotnet-10 dotnet-8 python node bun maven dotnet-ef uv; do
      ps_set["$key"]=1
    done
  fi
  if (( SKIP_RUNTIMES == 1 || SKIP_QUALITY_TOOLS == 1 )); then
    for key in shellcheck gitleaks pyyaml; do
      ps_set["$key"]=1
    done
  fi
  (( SKIP_OPENSPEC == 0 ))    || ps_set["openspec"]=1
  (( SKIP_OPENCODE == 0 ))    || ps_set["opencode"]=1
  (( SKIP_SUPERPOWERS == 0 )) || ps_set["superpowers"]=1
  # shellcheck disable=SC2034 # read by the caller through populate_skipped_set's nameref
  (( SKIP_KARPATHY == 0 ))    || ps_set["karpathy-ref"]=1
}

# skipped_keys prints the receipt's skipped= value: every catalog key this
# run's flags expand to, in catalog order.
skipped_keys() {
  # shellcheck disable=SC2034 # populated by name through populate_skipped_set's nameref
  local -A skipped=()
  populate_skipped_set skipped
  serialize_catalog_set skipped
}

# emit_or_warn_installed KEY CANDIDATE
# The single point where a probe's extracted candidate becomes
# installed.<KEY>=<CANDIDATE> or is dropped with a warning. Enforces the
# receipt's scalar grammar: nothing reaches the file that is empty or that
# fails ^[A-Za-z0-9][A-Za-z0-9._:+@/-]*$ -- no blank, quoted or raw value ever
# gets written.
emit_or_warn_installed() {
  local key="$1" candidate="$2"
  if [[ -n "$candidate" && "$candidate" =~ ^[A-Za-z0-9][A-Za-z0-9._:+@/-]*$ ]]; then
    printf 'installed.%s=%s\n' "$key" "$candidate"
  else
    warn "Could not record installed version for $key."
  fi
}

# run_bounded_probe TIMEOUT_BIN CMD...
# Runs CMD bounded by "TIMEOUT_BIN 10s". Callers invoke this only as
# `if output="$(run_bounded_probe ...)"; then`, so an expected probe failure
# cannot trip errexit or the ERR trap.
run_bounded_probe() {
  local timeout_bin="$1"
  shift
  "$timeout_bin" 10s "$@"
}

# highest_dotnet_sdk MAJOR LIST_SDKS_OUTPUT
# Prints the highest SDK version whose major is MAJOR (version-aware, not
# lexical), preferring stable versions over prereleases: a prerelease (one
# with a '-') is the answer only when the major has nothing else.
highest_dotnet_sdk() {
  local major="$1" sdks="$2" best
  best="$(awk -v m="$major" '{ split($1, v, "."); if (v[1] == m && $1 !~ /-/) print $1 }' <<<"$sdks" | sort -V | tail -n 1)"
  if [[ -z "$best" ]]; then
    best="$(awk -v m="$major" '{ split($1, v, "."); if (v[1] == m) print $1 }' <<<"$sdks" | sort -V | tail -n 1)"
  fi
  printf '%s' "$best"
}

# write_installed_versions emits installed.* for every catalog key a probe can
# observe, in catalog order, skip-aware and time-bounded. Called only from
# write_receipt_body.
#
# Three rules from the installer's probe contract:
#   - a skipped component is never probed: no probe, no key, no warning;
#   - every probe is guarded, so an expected failure cannot trip errexit or
#     the ERR trap;
#   - every probe is bounded by `timeout 10s`, resolved once. If `timeout`
#     cannot be resolved, all probe-derived capture is skipped with one
#     aggregate warning, but installed.karpathy-sha256 is still written when
#     Karpathy was installed: it is zero-invocation provenance already
#     computed and verified before the file was written, so it runs no
#     command and has nothing to bound.
write_installed_versions() {
  local -A skip=()
  populate_skipped_set skip

  local timeout_bin=""
  if ! timeout_bin="$(command -v timeout 2>/dev/null)"; then
    warn "timeout is unavailable; no installed versions will be recorded."
  fi

  local output candidate opencode_probe_bin

  if [[ -n "$timeout_bin" ]]; then
    if [[ -z "${skip[java-17]+set}" ]]; then
      if output="$(run_bounded_probe "$timeout_bin" "$MISE_BIN" exec "java@$JAVA_17_VERSION" -- java -version 2>&1)"; then
        candidate="$(awk -F'"' 'NF>=3{print $2; exit}' <<<"$output")"
        emit_or_warn_installed java-17 "$candidate"
      else
        warn "Could not record installed version for java-17."
      fi
    fi

    if [[ -z "${skip[java-21]+set}" ]]; then
      if output="$(run_bounded_probe "$timeout_bin" "$MISE_BIN" exec "java@$JAVA_21_VERSION" -- java -version 2>&1)"; then
        candidate="$(awk -F'"' 'NF>=3{print $2; exit}' <<<"$output")"
        emit_or_warn_installed java-21 "$candidate"
      else
        warn "Could not record installed version for java-21."
      fi
    fi

    # dotnet-10 and dotnet-8 share one probe: one `--list-sdks` invocation
    # supplies both. It runs if at least one of the two is unskipped, and
    # emits a value only for the ones that are. mise keeps superseded SDKs and
    # --list-sdks lists ascending, so take the highest match per major.
    if [[ -z "${skip[dotnet-10]+set}" || -z "${skip[dotnet-8]+set}" ]]; then
      if output="$(run_bounded_probe "$timeout_bin" "$MISE_BIN" exec -- dotnet --list-sdks 2>/dev/null)"; then
        if [[ -z "${skip[dotnet-10]+set}" ]]; then
          candidate="$(highest_dotnet_sdk 10 "$output")"
          emit_or_warn_installed dotnet-10 "$candidate"
        fi
        if [[ -z "${skip[dotnet-8]+set}" ]]; then
          candidate="$(highest_dotnet_sdk 8 "$output")"
          emit_or_warn_installed dotnet-8 "$candidate"
        fi
      else
        [[ -n "${skip[dotnet-10]+set}" ]] || warn "Could not record installed version for dotnet-10."
        [[ -n "${skip[dotnet-8]+set}" ]]  || warn "Could not record installed version for dotnet-8."
      fi
    fi

    if [[ -z "${skip[python]+set}" ]]; then
      if output="$(run_bounded_probe "$timeout_bin" "$MISE_BIN" exec -- python --version 2>/dev/null)"; then
        candidate="$(awk 'NR==1{print $2}' <<<"$output")"
        emit_or_warn_installed python "$candidate"
      else
        warn "Could not record installed version for python."
      fi
    fi

    if [[ -z "${skip[node]+set}" ]]; then
      if output="$(run_bounded_probe "$timeout_bin" "$MISE_BIN" exec -- node --version 2>/dev/null)"; then
        candidate="$(awk 'NR==1{ sub(/^v/, "", $1); print $1 }' <<<"$output")"
        emit_or_warn_installed node "$candidate"
      else
        warn "Could not record installed version for node."
      fi
    fi

    if [[ -z "${skip[bun]+set}" ]]; then
      if output="$(run_bounded_probe "$timeout_bin" "$MISE_BIN" exec -- bun --version 2>/dev/null)"; then
        candidate="$(awk 'NR==1{print $1}' <<<"$output")"
        emit_or_warn_installed bun "$candidate"
      else
        warn "Could not record installed version for bun."
      fi
    fi

    if [[ -z "${skip[maven]+set}" ]]; then
      if output="$(run_bounded_probe "$timeout_bin" "$MISE_BIN" exec -- mvn -version 2>/dev/null)"; then
        candidate="$(awk 'NR==1{print $3}' <<<"$output")"
        emit_or_warn_installed maven "$candidate"
      else
        warn "Could not record installed version for maven."
      fi
    fi

    if [[ -z "${skip[dotnet-ef]+set}" ]]; then
      # dotnet-ef 11.x prints its version on stderr, earlier ones on stdout:
      # capture both streams for this probe only.
      if output="$(run_bounded_probe "$timeout_bin" "$MISE_BIN" exec -- dotnet-ef --version 2>&1)"; then
        candidate="$(awk '$1 ~ /^[0-9]+\.[0-9]+/ {last=$1} END{print last}' <<<"$output")"
        emit_or_warn_installed dotnet-ef "$candidate"
      else
        warn "Could not record installed version for dotnet-ef."
      fi
    fi

    if [[ -z "${skip[uv]+set}" ]]; then
      if output="$(run_bounded_probe "$timeout_bin" "$MISE_BIN" exec -- uv --version 2>/dev/null)"; then
        candidate="$(awk 'NR==1{print $2}' <<<"$output")"
        emit_or_warn_installed uv "$candidate"
      else
        warn "Could not record installed version for uv."
      fi
    fi

    if [[ -z "${skip[shellcheck]+set}" ]]; then
      if output="$(run_bounded_probe "$timeout_bin" "$MISE_BIN" exec -- shellcheck --version 2>/dev/null)"; then
        candidate="$(awk '$1=="version:"{print $2; exit}' <<<"$output")"
        emit_or_warn_installed shellcheck "$candidate"
      else
        warn "Could not record installed version for shellcheck."
      fi
    fi

    if [[ -z "${skip[gitleaks]+set}" ]]; then
      if output="$(run_bounded_probe "$timeout_bin" "$MISE_BIN" exec -- gitleaks version 2>/dev/null)"; then
        candidate="$(awk 'NR==1{ sub(/^v/, "", $1); print $1 }' <<<"$output")"
        emit_or_warn_installed gitleaks "$candidate"
      else
        warn "Could not record installed version for gitleaks."
      fi
    fi

    if [[ -z "${skip[pyyaml]+set}" ]]; then
      if output="$(run_bounded_probe "$timeout_bin" "$MISE_BIN" exec -- python -c 'import yaml; print(yaml.__version__)' 2>/dev/null)"; then
        candidate="$(awk 'NR==1{print $1}' <<<"$output")"
        emit_or_warn_installed pyyaml "$candidate"
      else
        warn "Could not record installed version for pyyaml."
      fi
    fi

    if [[ -z "${skip[openspec]+set}" ]]; then
      if output="$(run_bounded_probe "$timeout_bin" openspec --version 2>/dev/null)"; then
        candidate="$(grep -Eo '[0-9]+\.[0-9]+\.[0-9]+' <<<"$output" | head -n1 || true)"
        emit_or_warn_installed openspec "$candidate"
      else
        warn "Could not record installed version for openspec."
      fi
    fi

    # `opencode --version` does not open the data directory, so this probe is
    # safe on a machine whose database has not been migrated yet.
    if [[ -z "${skip[opencode]+set}" ]]; then
      opencode_probe_bin="$(opencode_binary_path)"
      if [[ -n "$opencode_probe_bin" ]] &&
          output="$(run_bounded_probe "$timeout_bin" "$opencode_probe_bin" --version 2>/dev/null)"; then
        candidate="$(grep -Eo '[0-9]+\.[0-9]+\.[0-9]+' <<<"$output" | head -n1 || true)"
        emit_or_warn_installed opencode "$candidate"
      else
        warn "Could not record installed version for opencode."
      fi
    fi
  fi

  # superpowers and karpathy-ref have no reliable probe and get no
  # installed.* key at all -- see the design's "Observing installed versions".

  # Zero-invocation provenance: independent of timeout_bin, because recording
  # it runs no command. Empty unless Karpathy was actually installed.
  if [[ -n "$INSTALLED_KARPATHY_SHA256" ]]; then
    printf 'installed.karpathy-sha256=%s\n' "$INSTALLED_KARPATHY_SHA256"
  fi
}

# write_receipt_body emits the install receipt to stdout, in the canonical
# order the design declares: the four provenance literals, skipped=,
# overridden=, every requested.* in catalog order (karpathy-sha256 excepted --
# it is integrity provenance, never a requested value), then installed.* in
# catalog order. Called directly by tests and, in production, only through
# write_install_receipt, which redirects it into the atomic temp file.
source_commit_for_root() {
  local root=$1
  local source_commit="unknown"
  local git_root
  git_root="$(git -C "$root" rev-parse --show-toplevel 2>/dev/null || true)"
  if [[ "$git_root" == "$root" ]] &&
    git -C "$root" rev-parse HEAD >/dev/null 2>&1; then
    source_commit="$(git -C "$root" rev-parse HEAD)"
    if [[ -n "$(git -C "$root" status --porcelain 2>/dev/null)" ]]; then
      source_commit="$source_commit-dirty"
    fi
  fi

  printf '%s\n' "$source_commit"
}

write_receipt_body() {
  local source_commit="unknown"
  if (( ADT_REPOSITORY_LAYOUT == 1 )); then
    source_commit="$(source_commit_for_root "$ADT_INSTALL_ROOT")"
  fi

  printf 'script-version=%s\n' "$SCRIPT_VERSION"
  printf 'installed-at=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  printf 'source-commit=%s\n' "$source_commit"
  printf 'catalog-sha256=%s\n' "$(sha256sum -- "$ADT_CATALOG_FILE" | cut -d' ' -f1)"
  printf 'skipped=%s\n' "$(skipped_keys)"
  printf 'overridden=%s\n' "$(serialize_catalog_set OVERRIDDEN_SET)"

  local key
  for key in "${CATALOG_ORDER[@]}"; do
    [[ "$key" != "karpathy-sha256" ]] || continue
    printf 'requested.%s=%s\n' "$key" "$(requested_value_for "$key")"
  done

  write_installed_versions
}

# write_install_receipt persists write_receipt_body's output atomically at
# ${XDG_STATE_HOME:-$HOME/.local/state}/agentic-dev-toolkit/install-receipt.env.
# Called from main between verify_installation and print_summary: only after
# verification succeeds, and before the summary claims success, so a write
# failure is an installation failure under the ERR trap rather than a warning
# after "Setup complete". --verify-only never reaches this call; --dry-run
# reaches it and returns immediately after describing what would be written.
write_install_receipt() {
  local state_dir="${XDG_STATE_HOME:-$HOME/.local/state}/agentic-dev-toolkit"
  local receipt="$state_dir/install-receipt.env"
  local tmp

  if (( DRY_RUN == 1 )); then
    info "Would write the install receipt to $receipt"
    return 0
  fi

  mkdir -p "$state_dir"
  chmod 0755 "$state_dir"
  tmp="$(mktemp "$state_dir/.install-receipt.XXXXXX")"
  TEMP_PATHS+=("$tmp")
  write_receipt_body > "$tmp"
  chmod 0644 "$tmp"
  mv -f "$tmp" "$receipt"
}

# Verified by behaviour rather than by existence. The failure this wrapper
# exists to prevent is a hang, and a file that is present but not deciding
# correctly hangs exactly as badly as no file at all. So run it with a stub
# delegate and confirm it reports the headless decision.
#
# "Headless" is the wrapper's own test: /dev/tty cannot be opened. An operator
# running the installer has a controlling terminal, so the wrapper is run in a
# new session, which has none; `< /dev/null` alone would not remove it.
verify_git_credential_wrapper() {
  [[ -x "$GIT_CREDENTIAL_WRAPPER" ]] || die "the Git credential wrapper is missing at $GIT_CREDENTIAL_WRAPPER"

  local stub decision
  stub="$(mktemp)"
  TEMP_PATHS+=("$stub")
  # Written literally: the stub expands these when the wrapper execs it.
  # shellcheck disable=SC2016
  printf '#!/usr/bin/env bash\nprintf "%%s|%%s\\n" "${GCM_INTERACTIVE-unset}" "${WSLENV-unset}"\n' > "$stub"
  chmod 755 "$stub"

  # An exported GCM_INTERACTIVE is the documented escape hatch and would win over
  # the decision under test, so it is removed for this run only.
  decision="$(env -u GCM_INTERACTIVE GCM_EXE="$stub" setsid --wait "$GIT_CREDENTIAL_WRAPPER" get < /dev/null 2>/dev/null || true)"
  [[ -n "$decision" ]] ||
    die "the Git credential wrapper produced no output; the check needs 'setsid --wait' (util-linux 2.30 or later)"
  [[ "$decision" == never\|*GCM_INTERACTIVE* ]] ||
    die "the Git credential wrapper did not disable prompting without a terminal (got '$decision')"
  info "Git credential wrapper declines to prompt with no terminal, and exports WSLENV."
}

verify_installation() {
  log "Verifying workstation"

  if (( DRY_RUN == 1 )); then
    info "Dry-run verification: commands are listed but not executed."
  fi

  if (( SKIP_RUNTIMES == 0 )); then
    if (( DRY_RUN == 1 )); then
      quote_command "$MISE_BIN" --version
      quote_command "$MISE_BIN" doctor
      quote_command "$MISE_BIN" ls
      quote_command "$MISE_BIN" exec -- node --version
      quote_command "$MISE_BIN" exec -- python --version
      quote_command "$MISE_BIN" exec -- uv --version
      quote_command "$MISE_BIN" exec -- dotnet --list-sdks
      quote_command "$MISE_BIN" exec "java@$JAVA_21_VERSION" -- java -version
      quote_command "$MISE_BIN" exec "java@$JAVA_17_VERSION" -- java -version
      quote_command "$MISE_BIN" exec -- mvn -version
      quote_command "$MISE_BIN" exec -- dotnet-ef --version
      quote_command "$MISE_BIN" exec -- bun --version
    else
      [[ -x "$MISE_BIN" ]] || die "mise is missing at $MISE_BIN"
      "$MISE_BIN" --version
      "$MISE_BIN" doctor
      "$MISE_BIN" ls
      "$MISE_BIN" exec -- node --version
      "$MISE_BIN" exec -- python --version
      "$MISE_BIN" exec -- uv --version
      "$MISE_BIN" exec -- dotnet --list-sdks
      "$MISE_BIN" exec "java@$JAVA_21_VERSION" -- java -version
      "$MISE_BIN" exec "java@$JAVA_17_VERSION" -- java -version
      # Reported, not asserted: `mvn -version` prints the Maven home and the JDK
      # it resolved, which is exactly what distinguishes a mise-managed Maven
      # from one inherited off /mnt/c through the WSL interop PATH.
      "$MISE_BIN" exec -- mvn -version
      "$MISE_BIN" exec -- dotnet-ef --version
      "$MISE_BIN" exec -- bun --version
    fi
  fi

  verify_command() {
    local name="$1"
    shift
    if (( DRY_RUN == 1 )); then
      quote_command "$@"
    else
      command -v "$name" >/dev/null 2>&1 || die "$name is not available on PATH"
      "$@"
    fi
  }

  (( SKIP_OPENCODE == 1 )) || verify_command opencode opencode --version
  (( SKIP_CLAUDE == 1 )) || verify_command claude claude --version
  (( SKIP_CODEX == 1 )) || verify_command codex codex --version
  (( SKIP_OPENSPEC == 1 )) || verify_command openspec openspec --version
  verify_command direnv direnv --version

  if (( SKIP_RUNTIMES == 0 && SKIP_QUALITY_TOOLS == 0 )); then
    if (( DRY_RUN == 1 )); then
      quote_command "$MISE_BIN" exec -- shellcheck --version
      quote_command "$MISE_BIN" exec -- gitleaks version
      quote_command "$MISE_BIN" exec -- python -c 'import yaml; print(yaml.__version__)'
    else
      "$MISE_BIN" exec -- shellcheck --version
      "$MISE_BIN" exec -- gitleaks version
      # Reported rather than fatal, matching the install step: the library is a
      # convenience for other repositories' test suites, not something this
      # workstation depends on to function.
      "$MISE_BIN" exec -- python -c 'import yaml; print("PyYAML", yaml.__version__)' ||
        warn "PyYAML is not importable from the mise-managed Python; suites that skip on it will skip."
    fi
  fi

  if (( SKIP_GIT_CREDENTIAL == 0 && DRY_RUN == 0 )) && is_wsl; then
    verify_git_credential_wrapper
  fi

  if (( SKIP_DOCKER_WINCRED == 0 && DRY_RUN == 0 )) && is_wsl; then
    [[ -e "$DOCKER_WINCRED_SHIM" || -L "$DOCKER_WINCRED_SHIM" ]] ||
      die "the Docker credential shim is missing at $DOCKER_WINCRED_SHIM"
    grep -qF '# docker-credential-wincred.exe - expose Rancher Desktop' "$DOCKER_WINCRED_SHIM" 2>/dev/null ||
      die "unmanaged Docker credential helper at $DOCKER_WINCRED_SHIM was not verified"
    [[ -x "$DOCKER_WINCRED_SHIM" ]] ||
      die "the managed Docker credential shim is not executable at $DOCKER_WINCRED_SHIM"

    local docker_wincred_stub docker_wincred_observed docker_wincred_status=0
    docker_wincred_stub="$(mktemp)"
    TEMP_PATHS+=("$docker_wincred_stub")
    # Written literally: the stub expands these when the shim execs it.
    # shellcheck disable=SC2016
    printf '#!/usr/bin/env bash\ninput="$(cat)"\nprintf "%%s|%%s\\n" "$*" "$input"\nexit 23\n' > "$docker_wincred_stub"
    chmod 755 "$docker_wincred_stub"

    docker_wincred_observed="$(printf 'protocol-check' |
      DOCKER_WINCRED_EXE="$docker_wincred_stub" "$DOCKER_WINCRED_SHIM" list 2>/dev/null)" ||
      docker_wincred_status=$?
    [[ "$docker_wincred_status" == 23 && "$docker_wincred_observed" == 'list|protocol-check' ]] ||
      die "the Docker credential shim did not preserve the helper protocol (exit $docker_wincred_status)"
    info "Docker credential shim preserves arguments, standard streams, and delegate status."
  fi

  if (( SKIP_AZ_SHIM == 0 && DRY_RUN == 0 )) && is_wsl; then
    # Verified by behaviour, for the same reason as the wrapper above. What
    # makes this file safe to leave reachable by an agent is the allowlist, and
    # a shim that is present but forwards everything is worse than no shim: it
    # looks like a restriction and is not one. So the check is that a verb
    # outside the allowlist is actually refused.
    #
    # A stub delegate stands in for the Windows CLI, so verification neither
    # needs Azure nor can obtain a token.
    [[ -x "$AZ_SHIM" ]] || die "the Azure CLI shim is missing at $AZ_SHIM"

    local az_stub az_status=0
    az_stub="$(mktemp)"
    TEMP_PATHS+=("$az_stub")
    printf '#!/usr/bin/env bash\nexit 0\n' > "$az_stub"
    chmod 755 "$az_stub"

    AZ_PY="$az_stub" "$AZ_SHIM" group delete --name adt-verification </dev/null >/dev/null 2>&1 || az_status=$?
    (( az_status == 1 )) ||
      die "the Azure CLI shim did not refuse a verb outside its allowlist (exit $az_status)"
    info "Azure CLI shim refuses write verbs; AZ_UNSAFE=1 is the deliberate override."
  fi

  verify_opencode_superpowers

  if (( SKIP_KARPATHY == 0 && DRY_RUN == 0 )); then
    # An instruction file that every agent on the machine reads is worth
    # verifying by content, not by filename. On the pinned ref the expected
    # digest is known, so a corrupted or swapped body is caught; on a custom ref
    # the caller's own digest is the reference.
    local skill skill_sha expected_skill_sha=""
    if [[ "$KARPATHY_REF" == "$KARPATHY_DEFAULT_REF" ]]; then
      expected_skill_sha="$KARPATHY_DEFAULT_SHA256"
    elif [[ -n "$KARPATHY_SHA256" ]]; then
      expected_skill_sha="${KARPATHY_SHA256,,}"
    fi

    for skill in "$HOME/.claude/skills/karpathy-guidelines/SKILL.md" \
                 "$CODEX_HOME/skills/karpathy-guidelines/SKILL.md"; do
      [[ -s "$skill" ]] || die "The Karpathy guidelines skill is missing at $skill"
      [[ "$(sed -n 's/^name: //p' "$skill" | head -n1)" == "karpathy-guidelines" ]] || \
        die "$skill does not declare 'name: karpathy-guidelines' and no harness will load it"
      if [[ -n "$expected_skill_sha" ]]; then
        skill_sha="$(sha256sum -- "$skill" | cut -d' ' -f1)"
        [[ "$skill_sha" == "$expected_skill_sha" ]] || \
          die "$skill does not match the expected digest: expected $expected_skill_sha, got $skill_sha"
      fi
    done
  fi
}

print_summary() {
  log "Setup complete"

  if (( DRY_RUN == 1 )); then
    info "No changes were made because --dry-run was used."
    return
  fi

  local karpathy_note
  if (( SKIP_KARPATHY == 1 )); then
    karpathy_note="     The Karpathy guidelines skill was NOT installed (--skip-karpathy)."
  else
    karpathy_note="     The Karpathy guidelines skill needs no such step: it is already installed
     for all three harnesses at
       \$HOME/.claude/skills/karpathy-guidelines/  (Claude Code, and OpenCode)
       $CODEX_HOME/skills/karpathy-guidelines/  (Codex)
     OpenCode reads the Claude Code directory, so it needs no copy of its own."
  fi

  local credential_note=""
  if (( SKIP_GIT_CREDENTIAL == 0 )) && is_wsl; then
    credential_note="
Git credentials on WSL:
  credential.helper is $GIT_CREDENTIAL_WRAPPER,
  a wrapper around the Windows Git Credential Manager. With no terminal
  reachable it declines to prompt, so an agent harness or CI job gets a
  one-second error instead of a session hung on an invisible auth window.
  Authenticate once from your own terminal and the cached credential serves
  every later non-interactive run.

  For GitHub specifically, routing to the GitHub CLI avoids the Windows round
  trip altogether. This installer does not install gh, so it is not configured
  here; once gh is present and logged in:
    git config --global credential.https://github.com.helper ''
    git config --global --add credential.https://github.com.helper '!gh auth git-credential'
  The empty value first is required, not decoration: credential.helper is a
  list, and a URL-specific section appends to the global helper unless an empty
  value resets it."
  fi

  local az_note=""
  if (( SKIP_AZ_SHIM == 0 )) && is_wsl; then
    az_note="
Azure CLI on WSL:
  az is $AZ_SHIM, a shim onto the Windows Azure CLI, so this
  machine keeps one login rather than two credential stores. It allows only
  version, login, logout and account {get-access-token,show,list}; anything
  else needs AZ_UNSAFE=1 typed deliberately.

  Sign in once from Windows or by running 'az login' here. Note that
  'az account get-access-token' prints a bearer token, so keep its output out
  of transcripts, logs and issues."
  fi

  local docker_wincred_note=""
  if (( SKIP_DOCKER_WINCRED == 0 )) && is_wsl; then
    docker_wincred_note="
Docker credentials on WSL:
  $DOCKER_WINCRED_SHIM delegates only Docker's credential-helper protocol to
  Rancher Desktop's Windows helper. Rancher's broader win32/bin directory stays
  off PATH, so docker.exe, kubectl.exe and the other Windows tools remain hidden."
  fi

  cat <<EOF_SUMMARY
$credential_note
$docker_wincred_note
$az_note

Manual steps after installation:
  1. Open a fresh shell, or run: exec bash -l
  2. OpenCode: run 'opencode', enter '/connect', select OpenAI, and authenticate
     with your ChatGPT Plus/Pro account.
  3. Claude Code: run 'claude' and complete the interactive sign-in.
  4. Codex: run 'codex' and sign in with your ChatGPT account.
  5. Install Superpowers separately in Claude Code and Codex using each
     harness's plugin/skill installation mechanism.
$karpathy_note
  6. For the streamlined OpenSpec workflow, run once:
       openspec config profile core
   7. To initialize or update OpenSpec for a specific Git project, run:
        ./$SCRIPT_NAME --project <path>
      This creates a safe .envrc when one is absent. Review it, then run:
        cd <path> && direnv allow

Useful maintenance commands:
  ./$SCRIPT_NAME --verify-only
  ./$SCRIPT_NAME --upgrade
  ./$SCRIPT_NAME --repair-claude
  ./$SCRIPT_NAME --repair-codex

Useful checks:
  command -v mise node bun java python dotnet mvn dotnet-ef uv direnv opencode claude codex openspec
  mise ls
  shellcheck --version
  gitleaks version
  python -c 'import yaml; print(yaml.__version__)'
  dotnet --list-sdks
  mvn -version
  dotnet-ef --version
  bun --version
  opencode --version
  claude --version
  codex --version
  openspec --version
  direnv --version
EOF_SUMMARY
}

main() {
  parse_args "$@"
  validate_requested_values
  validate_environment
  resolve_opencode_config
  preflight_opencode_superpowers

  if (( VERIFY_ONLY == 1 )); then
    verify_installation
    return
  fi

  preflight_opencode
  install_system_packages
  preflight_opencode_superpowers
  ensure_shell_configuration
  run mkdir -p "$HOME/code"
  install_mise
  configure_runtimes
  install_python_quality_libraries
  install_opencode
  install_claude
  install_codex
  install_openspec
  configure_opencode_superpowers
  install_karpathy_skill
  configure_git_credential_helper
  configure_docker_wincred_shim
  configure_az_shim
  configure_project
  verify_installation
  write_install_receipt
  print_summary
}

main "$@"
