"""Installed-vs-bundle alignment for the Claude Code routing bundle.

Asks whether the files Claude Code reads still match this repository. It
makes no model calls and never repairs anything: drift is sometimes
deliberate, so every decision stays with a human. When the installed hook
matches the bundle, it also runs it on two synthetic dispatches, from an
empty temporary directory, since a hook that fails open shows its failure
nowhere else.

DRIFT  routing or permission state differs. Fails the check.
STALE  prose differs while routing and permissions match. Informational.

Only what the bundle installs is compared. Every other setting, hook, agent
and rule belongs to the user and is never reported.
"""
import argparse
import json
import os
import signal
import subprocess
import sys
import tempfile
from pathlib import Path

from routing import (PERMISSION_FIELDS, PIN_HOOK_NAME, ROUTING_FIELDS, FrontmatterError,
                     hook_command_target, load_json, normalized, parse_agent,
                     pin_hook_commands)


HOOK_TIMEOUT = 15
# A pinned role with both overrides and extra members of several JSON types:
# the hook must remove exactly the overrides. An unpinned role must pass as is.
PINNED_INPUT = {"subagent_type": "reviewer", "description": "alignment probe",
                "prompt": "p", "model": "sonnet", "effort": "max",
                "run_in_background": True, "isolation": None, "extra": [1, "two", {}]}
UNPINNED_INPUT = {"subagent_type": "general-purpose", "description": "alignment probe",
                  "prompt": "p", "model": "sonnet"}


def run_hook(path, tool_input, timeout):
    """Runs the hook on one Agent dispatch; returns (exit, stdout, stderr) or a reason."""
    event = {"hook_event_name": "PreToolUse", "tool_name": "Agent", "tool_input": tool_input}
    env = {k: v for k, v in os.environ.items()
           if k not in ("PYTHONPATH", "PYTHONDONTWRITEBYTECODE")}
    with tempfile.TemporaryDirectory() as cwd:
        try:
            proc = subprocess.Popen([str(path)], cwd=cwd, env=env, stdin=subprocess.PIPE,
                                    stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                                    start_new_session=True)
        except OSError as error:
            return f"could not start ({error})"
        # The hook leads its own process group; whatever stops the wait, the
        # group goes with it. A command the hook starts in a group of its own,
        # as `timeout` does for mise, is bounded by that command instead.
        try:
            out, err = proc.communicate(json.dumps(event).encode(), timeout=timeout)
        except subprocess.TimeoutExpired:
            kill_group(proc)
            return f"no result within {timeout} s"
        except BaseException:
            kill_group(proc)
            raise
    return proc.returncode, out.decode(errors="replace"), err.decode(errors="replace")


def kill_group(proc):
    try:
        os.killpg(proc.pid, signal.SIGKILL)
    except ProcessLookupError:
        pass
    try:
        proc.communicate(timeout=5)
    except subprocess.TimeoutExpired:
        pass


def canonical(value):
    # Python equates True, 1 and 1.0; JSON does not.
    return json.dumps(value, sort_keys=True)


def probe_hook(path, timeout=HOOK_TIMEOUT):
    """None when the hook pins as the bundle intends, else what went wrong."""
    expected = {"hookSpecificOutput": {"hookEventName": "PreToolUse", "updatedInput": {
        k: v for k, v in PINNED_INPUT.items() if k not in ("model", "effort")}}}
    for tool_input, want in ((PINNED_INPUT, expected), (UNPINNED_INPUT, None)):
        result = run_hook(path, tool_input, timeout)
        if isinstance(result, str):
            return result
        code, out, err = result
        if code != 0:
            first = err.strip().splitlines()[0][:200] if err.strip() else "no stderr"
            return f"exit {code}: {first}"
        # stderr on exit 0 is not a failure: Claude never sees it there.
        try:
            have = json.loads(out) if out.strip() else None
        except ValueError:
            have = out
        if canonical(have) != canonical(want):
            return f"unexpected output for {tool_input['subagent_type']}: {out.strip()[:200]!r}"
    return None


def dig(data, path):
    for key in path:
        if not isinstance(data, dict) or key not in data:
            return None
        data = data[key]
    return data


def compare(bundle, installed):
    findings = []

    def add(severity, item, detail):
        findings.append({"severity": severity, "item": item, "detail": detail})

    fragment = load_json(bundle / "settings.fragment.json")
    settings_path = installed / "settings.json"
    settings = load_json(settings_path) if settings_path.is_file() else {}
    if not isinstance(settings, dict):
        raise ValueError(f"{settings_path} is not a JSON object")

    # Per-model keys and env slots come from the fragment, so a change of
    # Build's model or of the slot set cannot leave the check comparing an
    # entry nobody sets, or skipping one the bundle now sets.
    model_paths = tuple(("modelSettings", model, key)
                        for model, entry in fragment.get("modelSettings", {}).items()
                        for key in entry)
    env_paths = tuple(("env", name) for name in fragment.get("env", {}))
    for path in (("model",),) + model_paths + env_paths:
        want, have = dig(fragment, path), dig(settings, path)
        if want != have:
            add("DRIFT", "settings." + ".".join(path), f"bundle={want!r} installed={have!r}")
    commands = pin_hook_commands(settings)
    installed_hook = (installed / "hooks" / PIN_HOOK_NAME).resolve()
    if not commands:
        add("DRIFT", "settings.hooks.PreToolUse", "no Agent matcher runs pin-agent-model.sh")
    elif not any(hook_command_target(command) == installed_hook for command in commands):
        add("DRIFT", "settings.hooks.PreToolUse",
            f"registered command {commands[0]!r} does not run {installed_hook}")

    for agent in sorted((bundle / "agents").glob("*.md")):
        item = f"agents/{agent.name}"
        target = installed / "agents" / agent.name
        if not target.is_file():
            add("DRIFT", item, "not installed")
            continue
        want_fields, want_body = parse_agent(agent)
        try:
            have_fields, have_body = parse_agent(target)
        except FrontmatterError as error:
            add("DRIFT", item, f"unparseable: {error}")
            continue
        for field in ROUTING_FIELDS + PERMISSION_FIELDS:
            want, have = want_fields.get(field), have_fields.get(field)
            if normalized(field, want) != normalized(field, have):
                add("DRIFT", item, f"{field}: bundle={want!r} installed={have!r}")
        if want_body != have_body:
            add("STALE", item, "prompt body differs")

    item = "hooks/pin-agent-model.sh"
    source, target = bundle / item, installed / item
    if not target.is_file():
        add("DRIFT", item, "not installed")
    elif target.read_bytes() != source.read_bytes():
        add("DRIFT", item, "content differs")
    elif not os.access(target, os.X_OK):
        add("DRIFT", item, "not executable")
    else:
        # Only bytes identical to the bundle's are ever run.
        failure = probe_hook(target)
        if failure:
            add("DRIFT", item, f"run: {failure}")

    target = installed / "rules" / "model-routing.md"
    if not target.is_file():
        add("DRIFT", "rules/model-routing.md", "not installed")
    elif target.read_bytes() != (bundle / "model-routing.md").read_bytes():
        add("STALE", "rules/model-routing.md", "content differs")

    return findings


def main(argv=None):
    parser = argparse.ArgumentParser(prog="check-alignment.sh")
    parser.add_argument("--bundle", required=True, type=Path)
    parser.add_argument("--installed", required=True, type=Path)
    parser.add_argument("--json", dest="json_out", type=Path)
    args = parser.parse_args(argv)

    if not (args.installed / "settings.json").is_file() and not (args.installed / "agents").is_dir():
        print(f"check-alignment: nothing installed under {args.installed}", file=sys.stderr)
        return 2
    try:
        findings = compare(args.bundle, args.installed)
    except json.JSONDecodeError as error:
        print(f"check-alignment: {args.installed / 'settings.json'} is not valid JSON: {error}",
              file=sys.stderr)
        return 2
    except ValueError as error:
        print(f"check-alignment: {error}", file=sys.stderr)
        return 2

    severities = {finding["severity"] for finding in findings}
    status = "DRIFT" if "DRIFT" in severities else "STALE" if findings else "ALIGNED"
    for finding in findings:
        print(f"{finding['severity']}  {finding['item']}  {finding['detail']}")
    print(f"STATUS: {status}")
    if args.json_out:
        report = {"status": status, "bundle": str(args.bundle),
                  "installed": str(args.installed), "findings": findings}
        args.json_out.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    return 1 if status == "DRIFT" else 0


if __name__ == "__main__":
    sys.exit(main())
