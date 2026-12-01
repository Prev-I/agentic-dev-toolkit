#!/usr/bin/env bash
# Fake `opencode` for the screening sandbox and dispatch tests. Two commands:
#
#   serve --hostname H --port P
#       like fake-opencode-serve.sh, it answers GET /api/config like a 2.x
#       server, then execs fake-api.py on port P (so the server's pid is this
#       script's, and fake-api.py's). Every agent in the config's `agents` gets
#       a lazy GET /api/agent/<name> fixture with the row's model as
#       {id, providerID, variant}.
#   --server URL run (--agent A | --model P/M#V) --format json --archived --auto PROMPT
#       emits 2.x JSONL for the scenario keyed by A (or P/M#V), and writes the
#       session's messages into the running fake server's fixtures.
#
# Both start under `env -i`, so settings arrive only through a wrapper that
# exports FAKE_SCREEN_STATE=<dir> and execs this script:
#   FAKE_SCREEN_STATE/log          receives, per serve:
#                                    "serve pid=<pid> cwd=<cwd> home=<home>"
#                                    "serve-title disabled=<true|false> keys=<sorted keys of the
#                                      config's agents.title row, comma-separated>"
#                                    "serve-env <sorted exported NAMES, comma-separated>"
#                                    "serve-cwd-entries <its cwd's entries, comma-separated>"
#                                  and per run:
#                                    "run pid=<pid> cwd=<cwd> xdg_config=<XDG_CONFIG_HOME>"
#                                    "run-argv [arg] [arg] ..."
#                                    "run-env <sorted exported NAMES>"
#                                    "run-stdout <the file its stdout is>"
#                                  Names only: values (the password) are never logged.
#   FAKE_SCREEN_STATE/models.json  served as GET /api/model, when present
#   FAKE_SCREEN_STATE/models-warmup  an integer N: the first N GET /api/model
#                                  answer {"data":[]} (OpenCode 2.4.2 lists a
#                                  config's providers only after a delay)
#   FAKE_SCREEN_STATE/mode         `leak` adds a layer /etc/opencode-outside;
#                                  `die` makes serve print FAKE-SERVER-LOG-MARKER
#                                  on stderr and exit 1 before it listens
#   FAKE_SCREEN_STATE/version      served as GET /api/info's version, when
#                                  present (default 2.3.0-fake)
#   FAKE_SCREEN_STATE/agent-model.json  when present, replaces the model of every
#                                  agent fixture ({id, providerID, variant})
#   FAKE_SCREEN_STATE/fixtures     written by serve: the server's fixture directory
#   FAKE_SCREEN_STATE/scenario.json  read by run: {KEY: {text, cost_per_step,
#                                  steps, step_sleep, exit, error_message,
#                                  partial, observed_model: {providerID, id,
#                                  variant}, write_file: {path, content},
#                                  write_binary: {path, text}}}; write_binary
#                                  writes NUL, text, NUL (a binary file).
#                                  Defaults: text "", cost_per_step 0, steps 1,
#                                  step_sleep 0, exit 0, partial false;
#                                  cost_per_step null omits every step_finish
#                                  (unknown cost); partial true runs the steps
#                                  with no step_finish for the last one, then
#                                  applies `exit` (an error event when non-zero);
#                                  observed_model defaults to the agent's
#                                  fixture model, or to the --model value.
#                                  For --agent A, a key "A@P/M#V" (the agent's
#                                  fixture model) is tried before "A". When the
#                                  prompt is the capability probe's ("Reply with
#                                  exactly: CAPABILITY_OK"), a scenario's
#                                  `probe` object overrides its fields.
# Serve's layers are the config document ($XDG_CONFIG_HOME/opencode/opencode.json)
# and the working directory; the first GET /api/config answers 404, as a server
# still loading would. Fixtures are written under $XDG_CACHE_HOME, inside the
# sandbox. The API password is the OPENCODE_PASSWORD the fake was given. Run's
# sessions are ses_1, ses_2, ... (a counter in FAKE_SCREEN_STATE).
set -Eeuo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
state=${FAKE_SCREEN_STATE:?FAKE_SCREEN_STATE is not set}

env_names() {
  compgen -e | sort | paste -sd, -
}

serve() {
  local port='' mode=''
  while (( $# )); do
    case "$1" in
      --port) port=${2:?}; shift 2 ;;
      --hostname) shift 2 ;;
      *) printf 'fake-opencode-screening: unknown flag %s\n' "$1" >&2; exit 2 ;;
    esac
  done
  [[ ! -f "$state/mode" ]] || mode=$(<"$state/mode")
  printf 'serve pid=%s cwd=%s home=%s\n' "$$" "$PWD" "$HOME" >>"$state/log"
  if [[ "$mode" == die ]]; then
    printf 'FAKE-SERVER-LOG-MARKER: cannot start\n' >&2
    exit 1
  fi
  {
    printf 'serve-title disabled=%s keys=%s\n' \
      "$(jq -r '(.agents.title.disabled // false) == true' "${XDG_CONFIG_HOME:?}/opencode/opencode.json")" \
      "$(jq -r '(.agents.title // {}) | keys | join(",")' "${XDG_CONFIG_HOME:?}/opencode/opencode.json")"
    printf 'serve-env %s\n' "$(env_names)"
    printf 'serve-cwd-entries %s\n' "$(find . -mindepth 1 -maxdepth 1 -printf '%f\n' | sort | paste -sd, -)"
  } >>"$state/log"

  local fixtures="${XDG_CACHE_HOME:?}/fake-api"
  mkdir -p "$fixtures"
  printf '%s\n' "$fixtures" >"$state/fixtures"
  python3 -B - "${XDG_CONFIG_HOME:?}/opencode/opencode.json" "$fixtures" "$PWD" "$mode" "$state" <<'PY'
import json
import os
import sys

cfg_path, fixtures, cwd, mode, state = sys.argv[1:]
version = "2.3.0-fake"
if os.path.exists(os.path.join(state, "version")):
    version = open(os.path.join(state, "version")).read().strip()
override = None
if os.path.exists(os.path.join(state, "agent-model.json")):
    override = json.load(open(os.path.join(state, "agent-model.json")))
with open(cfg_path) as f:
    cfg = json.load(f)
layers = [{"path": cfg_path, "type": "document", "info": cfg},
          {"path": cwd, "type": "directory", "info": None}]
if mode == "leak":
    layers.append({"path": "/etc/opencode-outside", "type": "directory", "info": None})
with open(os.path.join(fixtures, "api_config.json"), "w") as f:
    json.dump(layers, f)
open(os.path.join(fixtures, "api_config.lazy"), "w").close()
with open(os.path.join(fixtures, "api_info.json"), "w") as f:
    json.dump({"version": version}, f)
for name, row in (cfg.get("agents") or {}).items():
    model = row.get("model") if isinstance(row, dict) else None
    if not isinstance(model, dict):
        continue
    data = {"id": name, "name": name, "mode": row.get("mode"),
            "model": {"id": model.get("model"), "providerID": model.get("providerID"),
                      "variant": model.get("variant")}}
    if override is not None:
        data["model"] = override
    stem = os.path.join(fixtures, "api_agent_" + name)
    with open(stem + ".json", "w") as f:
        json.dump({"location": {"directory": cwd}, "data": data}, f)
    open(stem + ".lazy", "w").close()
PY
  if [[ -f "$state/models.json" ]]; then
    cp "$state/models.json" "$fixtures/api_model.json"
  fi
  if [[ -f "$state/models-warmup" ]]; then
    cp "$state/models-warmup" "$fixtures/api_model.warmup"
  fi
  exec env FAKE_API_PASSWORD="${OPENCODE_PASSWORD:?}" python3 -B "$here/fake-api.py" "${port:?}" "$fixtures"
}

run() {
  local agent='' model='' key n sid fixtures i steps cost sleep_s text code message prompt='' fixture_use=''
  local observed write_path write_content partial binary_path binary_text
  local stdout_file
  stdout_file=$(readlink "/proc/$$/fd/1" || true)
  {
    printf 'run pid=%s cwd=%s xdg_config=%s\n' "$$" "$PWD" "${XDG_CONFIG_HOME:-}"
    printf 'run-argv'; printf ' [%s]' "$@"; printf '\n'
    printf 'run-env %s\n' "$(env_names)"
    printf 'run-stdout %s\n' "$stdout_file"
  } >>"$state/log"
  [[ "${1:-}" == --server && "${3:-}" == run ]] \
    || { printf 'fake-opencode-screening: expected --server URL run ...\n' >&2; exit 2; }
  shift 3
  while (( $# )); do
    case "$1" in
      --agent) agent=$2; shift 2 ;;
      --model) model=$2; shift 2 ;;
      --format) shift 2 ;;
      --archived|--auto) shift ;;
      -*) printf 'fake-opencode-screening: unknown run flag %s\n' "$1" >&2; exit 2 ;;
      *) prompt=$1; shift ;;
    esac
  done
  key=${agent:-$model}
  [[ -n "$key" ]] || { printf 'fake-opencode-screening: run needs --agent or --model\n' >&2; exit 2; }
  fixtures=$(<"$state/fixtures")
  n=$(( $(cat "$state/session-counter" 2>/dev/null || printf 0) + 1 ))
  printf '%s\n' "$n" >"$state/session-counter"
  sid="ses_$n"

  if [[ -n "$agent" && -f "$fixtures/api_agent_$agent.json" ]]; then
    fixture_use=$(jq -r --arg a "$agent" '.data.model | "\($a)@\(.providerID)/\(.id)#\(.variant)"' \
      "$fixtures/api_agent_$agent.json")
  fi
  local sc='{}'
  [[ ! -f "$state/scenario.json" ]] || sc=$(jq -c --arg k "$key" --arg u "$fixture_use" \
    --arg p "$prompt" '((if $u == "" then null else .[$u] end) // .[$k] // {})
      | if $p == "Reply with exactly: CAPABILITY_OK" and has("probe") then . + .probe else . end' \
    "$state/scenario.json")
  steps=$(jq -r '.steps // 1' <<<"$sc")
  cost=$(jq -r 'if has("cost_per_step") then .cost_per_step else 0 end' <<<"$sc")
  sleep_s=$(jq -r '.step_sleep // 0' <<<"$sc")
  text=$(jq -r '.text // ""' <<<"$sc")
  code=$(jq -r '.exit // 0' <<<"$sc")
  message=$(jq -r '.error_message // ""' <<<"$sc")
  partial=$(jq -r '.partial // false' <<<"$sc")
  write_path=$(jq -r '.write_file.path // ""' <<<"$sc")
  write_content=$(jq -r '.write_file.content // ""' <<<"$sc")
  binary_path=$(jq -r '.write_binary.path // ""' <<<"$sc")
  binary_text=$(jq -r '.write_binary.text // ""' <<<"$sc")
  observed=$(jq -c '.observed_model // empty' <<<"$sc")
  if [[ -z "$observed" && -n "$agent" && -f "$fixtures/api_agent_$agent.json" ]]; then
    observed=$(jq -c '.data.model' "$fixtures/api_agent_$agent.json")
  elif [[ -z "$observed" && -n "$model" ]]; then
    observed=$(jq -cn --arg m "$model" \
      '{providerID: ($m | split("/")[0]), id: ($m | split("/")[1:] | join("/") | split("#")[0]), variant: ($m | split("#")[1])}')
  fi

  jq -n --arg a "${agent:-build}" --argjson m "${observed:-null}" \
    '{data: ([{id: "msg_u0", type: "user", text: "prompt", files: [], time: {}}]
             + (if $m == null then [] else [{id: "msg_a1", type: "assistant", agent: $a, model: $m,
                 finish: "stop", time: {}, tokens: {}, content: []}] end))}' \
    >"$fixtures/api_session_${sid}_message.json"

  if [[ "$code" != 0 && "$partial" != true ]]; then
    jq -cn --arg s "$sid" --arg m "$message" '{type: "error", sessionID: $s, error: {data: {message: $m}}}'
    exit "$code"
  fi
  for ((i = 1; i <= steps; i++)); do
    printf '{"type":"step_start","sessionID":"%s","part":{"type":"step-start"}}\n' "$sid"
    if (( i == 1 )); then
      printf '{"type":"tool_use","sessionID":"%s","part":{"tool":"read","state":{"status":"completed"}}}\n' "$sid"
    fi
    sleep "$sleep_s"
    if [[ "$partial" == true ]] && (( i == steps )); then
      break
    fi
    if [[ "$cost" != null ]]; then
      printf '{"type":"step_finish","sessionID":"%s","part":{"reason":"stop","cost":%s,"tokens":{"total":%s}}}\n' \
        "$sid" "$cost" "$(( i * 10 ))"
    fi
  done
  if [[ "$partial" == true && "$code" != 0 ]]; then
    jq -cn --arg s "$sid" --arg m "$message" '{type: "error", sessionID: $s, error: {data: {message: $m}}}'
    exit "$code"
  fi
  if [[ -n "$write_path" ]]; then
    mkdir -p "$(dirname "$write_path")"
    printf '%s' "$write_content" >"$write_path"
  fi
  if [[ -n "$binary_path" ]]; then
    mkdir -p "$(dirname "$binary_path")"
    printf '\0%s\0' "$binary_text" >"$binary_path"
  fi
  jq -cn --arg s "$sid" --arg t "$text" '{type: "text", sessionID: $s, part: {text: $t}}'
}

case "${1:-}" in
  serve) shift; serve "$@" ;;
  --server) run "$@" ;;
  *) printf 'fake-opencode-screening: only "serve" and "--server URL run" are supported\n' >&2; exit 2 ;;
esac
