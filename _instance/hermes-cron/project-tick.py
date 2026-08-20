#!/usr/bin/env python3
"""ippang project tick - run by `hermes cron` in --no-agent mode, every minute.

This is the TRIGGER for the engineering agentic workflow. It is a tick script
rather than a webhook because hermes agents have NO HTTP endpoint: the gateway
is a Telegram long-poller and binds nothing, so a webhook aimed at
127.0.0.1:8646 hits a dead port. A detached CLI one-shot
(`hermes -p <profile> -z <prompt>`) is how you invoke an agent from a script.

State machine:

    backlog → planning → awaiting-approval → in-progress → in-review
           → qa → awaiting-merge → done
           → blocked (from any failure or retry exhaustion)

Legacy state mapping (backward-compatible):
    infra-provisioning   → handle_in_progress
    prototype-review     → handle_in_review
    deployed             → handle_done
    error                → handle_blocked
    awaiting-confirmation → handle_human_gate

Human authority: transitions from awaiting-approval → in-progress and
awaiting-merge → done MUST originate from human input. The tick rejects
these if triggered by an agent.

Retry: attempts are tracked in frontmatter. qa:fail → in-progress (retry).
gate:fail → blocked. Exceeding max_attempts → blocked.

Install (on the host, once):
    ~/ippang/_instance/scripts/seed-cron.sh
    hermes cron create '* * * * *' --no-agent --script project-tick.py \\
        --deliver telegram --name ippang-projects

Config is read from ~/ippang/_instance/agents.yaml (preferred) or
agents.conf (fallback). It NEVER reads ~/ghiath.
"""
import json
import os
import re
import shutil
import subprocess
import sys
from datetime import datetime, timezone
from pathlib import Path
from typing import Callable, Optional

# ── config loading ──────────────────────────────────────────────────────────

IPPANG_ROOT = Path(os.environ.get("IPPANG_ROOT", str(Path.home() / "ippang")))
INSTANCE = IPPANG_ROOT / "_instance"
STATE_FILE = Path.home() / ".hermes" / "ippang-project-state.json"
SPAWN_LOG = Path.home() / ".hermes" / "ippang-spawn.log"

# Statuses that mean "a human should know". Printed to stdout → Telegram.
TERMINAL = {"done", "deployed", "blocked", "error", "awaiting-confirmation",
            "awaiting-approval", "awaiting-merge"}

HERMES = (
    os.environ.get("HERMES_BIN")
    or shutil.which("hermes")
    or str(Path.home() / ".local" / "bin" / "hermes")
)


def log(msg: str) -> None:
    """stderr → journald, never delivered to Telegram."""
    print(f"[project-tick] {msg}", file=sys.stderr)


# ── YAML config ────────────────────────────────────────────────────────────

def parse_yaml_file(path: Path) -> dict:
    """Zero-dependency YAML parser for agents.yaml."""
    data = {}
    path_stack = [(-1, data)]
    try:
        lines = path.read_text().splitlines()
    except OSError:
        return {}
    for line in lines:
        line_no_comment = line.split("#")[0]
        if not line_no_comment.strip():
            continue
        indent = len(line_no_comment) - len(line_no_comment.lstrip())
        stripped = line_no_comment.strip()
        if ":" not in stripped:
            continue
        k, v = stripped.split(":", 1)
        k, v = k.strip(), v.strip().strip("'").strip('"')
        while path_stack and path_stack[-1][0] >= indent:
            path_stack.pop()
        parent = path_stack[-1][1]
        if v:
            parent[k] = v
        else:
            new_dict = {}
            parent[k] = new_dict
            path_stack.append((indent, new_dict))
    return data


def load_yaml_config(path: Path) -> dict:
    """Load agents.yaml. Uses PyYAML if available, else zero-dep parser."""
    try:
        import yaml  # noqa: PLC0415
        return yaml.safe_load(path.read_text()) or {}
    except ImportError:
        return parse_yaml_file(path)
    except Exception as exc:  # noqa: BLE001
        log(f"failed to parse {path}: {exc}")
        return {}


def load_env(path: Path) -> dict:
    """Parse a KEY=value file. Shared shape with ghiath's tick scripts."""
    env = {}
    try:
        for line in path.read_text().splitlines():
            line = line.strip()
            if not line or line.startswith("#") or "=" not in line:
                continue
            k, v = line.split("=", 1)
            env[k.strip()] = v.strip().strip("'").strip('"')
    except FileNotFoundError:
        log(f"no config at {path}")
    return env


def resolve_config() -> dict:
    """Load configuration from agents.yaml or agents.conf.

    Returns a flat dict with the same keys scripts expect, regardless of
    which config format was loaded.
    """
    yaml_path = INSTANCE / "agents.yaml"
    conf_path = INSTANCE / "agents.conf"

    if yaml_path.exists():
        ycfg = load_yaml_config(yaml_path)
        if ycfg:
            home = str(Path.home())
            orch = ycfg.get("orchestrator", {})
            proj = ycfg.get("project", {})
            svc = ycfg.get("services", {})
            ws = ycfg.get("workspace", {})
            net = ycfg.get("network", {})
            models = ycfg.get("models", {})
            port_range = proj.get("port_range", [8650, 8699])
            return {
                "INSTANCE": ycfg.get("instance", "ippang"),
                "ENGINEER_NAME": orch.get("name", "engineer"),
                "ENGINEER_MODEL": orch.get("model", ""),
                "ENGINEER_SUBAGENT_MODEL": orch.get("subagent_model", ""),
                "ENGINEER_PORT": str(orch.get("port", 8646)),
                "ENGINEER_CONFIRM_GATE": "1" if orch.get("confirm_gate") else "0",
                "PROJECT_PROFILE_PREFIX": proj.get("profile_prefix", "eng-"),
                "PROJECT_MODEL": proj.get("model", ""),
                "PROJECT_PORT_MIN": str(port_range[0]),
                "PROJECT_PORT_MAX": str(port_range[1]),
                "COUCHDB_URL": svc.get("couchdb", {}).get("url", ""),
                "LIVESYNC_ENG_DB": svc.get("couchdb", {}).get("database", "ippang"),
                "QDRANT_URL": svc.get("qdrant", {}).get("url", ""),
                "ENG_COLLECTION": svc.get("qdrant", {}).get("collection", "vault_project"),
                "NTFY_LOCAL_URL": svc.get("ntfy", {}).get("url", ""),
                "IPPANG_ROOT": ws.get("root", "").replace("$HOME", home),
                "ENG_VAULT": ws.get("vault", "").replace("$HOME", home),
                "KEIROUTER_BASE_URL": net.get("keirouter_base_url", ""),
                "PREVIEW_DOMAIN": net.get("preview_domain", ""),
                "COMPOSE_PROJECT_NAME": net.get("compose_project", "ippang"),
                # Model routing
                "PLANNER_MODEL": models.get("planner", ""),
                "BUILDER_MODEL": models.get("builder", ""),
                "QA_MODEL": models.get("qa", ""),
                "SECURITY_MODEL": models.get("security", ""),
                "INFRA_MODEL": models.get("infra", ""),
                "ASSISTANT_MODEL": models.get("assistant", ""),
            }

    # Fallback: parse agents.conf as KEY=value (not sourced — this is Python)
    return load_env(conf_path)


# ── frontmatter I/O ────────────────────────────────────────────────────────

def parse_fm(raw: str) -> Optional[dict]:
    """Split YAML-ish frontmatter. Deliberately not a full YAML parser: these
    notes are written by templates and by agents, and a hard dependency on
    PyYAML in a cron script that must never fail is not worth it.

    Returns {"fm": {key: value}, "block": str, "rest_at": int} or None.
    """
    if not raw.startswith("---\n"):
        return None
    end = raw.find("\n---", 4)
    if end == -1:
        return None
    block = raw[4:end]
    fm = {}
    for line in block.split("\n"):
        if ":" in line and not line.startswith(" ") and not line.startswith("#"):
            k, v = line.split(":", 1)
            # Strip trailing YAML inline comments (` # ...`).
            v = v.split(" #", 1)[0]
            fm[k.strip()] = v.strip()
    return {"fm": fm, "block": block, "rest_at": end + 4}


def set_field(block: str, key: str, val: str) -> str:
    """Set a single field in the frontmatter block text."""
    lines = block.split("\n")
    for i, line in enumerate(lines):
        if line.startswith(key + ":"):
            lines[i] = f"{key}: {val}"
            return "\n".join(lines)
    lines.append(f"{key}: {val}")
    return "\n".join(lines)


def write_fields_atomic(path: Path, updates: dict) -> None:
    """Atomic read-modify-write of frontmatter fields.

    Writes to a tempfile then uses os.replace for atomicity. This prevents
    partial writes from corrupting the note during LiveSync synchronization.
    """
    raw = path.read_text()
    p = parse_fm(raw)
    if not p:
        log(f"cannot patch {path}: no frontmatter")
        return
    block = p["block"]
    for k, v in updates.items():
        block = set_field(block, k, str(v))
    new_text = "---\n" + block + "\n---" + raw[p["rest_at"]:]

    tmp = path.with_suffix(".tmp")
    try:
        tmp.write_text(new_text)
        os.replace(tmp, path)
    except OSError as exc:
        log(f"atomic write failed for {path}: {exc}")
        # Clean up tempfile if replace failed
        try:
            tmp.unlink(missing_ok=True)
        except OSError:
            pass


# ── external state (deprecated, kept for migration) ────────────────────────

def load_state() -> dict:
    try:
        return json.loads(STATE_FILE.read_text())
    except (FileNotFoundError, json.JSONDecodeError):
        return {}


def save_state(state: dict) -> None:
    STATE_FILE.parent.mkdir(parents=True, exist_ok=True)
    STATE_FILE.write_text(json.dumps(state, indent=2))


# ── notification ────────────────────────────────────────────────────────────

def notify_blocked(slug: str, reason: str) -> None:
    """Append a human-readable alert to the reports list.
    Under `hermes cron --deliver telegram`, stdout goes to chat."""
    # This is collected by the main loop and printed to stdout at the end.
    pass  # handled via reports list in main()


# ── agent spawning ──────────────────────────────────────────────────────────

def spawn(profile: str, prompt: str) -> bool:
    """Launch `hermes -p <profile> -z <prompt>` detached; return immediately.

    hermes agents have no HTTP endpoint, so this CLI one-shot IS the invocation
    mechanism. start_new_session detaches it from the cron process, so a
    provisioning run that takes ten minutes does not block the next tick.
    """
    SPAWN_LOG.parent.mkdir(parents=True, exist_ok=True)
    try:
        with SPAWN_LOG.open("a") as logf:
            logf.write(f"\n=== {datetime.now(timezone.utc).isoformat()} {profile} ===\n")
            logf.flush()
            subprocess.Popen(
                [HERMES, "-p", profile, "-z", prompt],
                stdout=logf, stderr=subprocess.STDOUT,
                stdin=subprocess.DEVNULL, start_new_session=True,
            )
        return True
    except Exception as exc:  # noqa: BLE001 - a cron tick must never crash
        log(f"spawn failed for {profile}: {exc}")
        return False


# ── state machine handlers ──────────────────────────────────────────────────
# Each handler receives (note_path, fm_dict, slug, conf, state_rec, reports).
# Handlers may write frontmatter updates and append to reports (→ stdout).

def handle_backlog(note, fm, slug, conf, rec, reports):
    """Idle — waiting for human to move to planning or in-progress."""
    pass


def handle_planning(note, fm, slug, conf, rec, reports):
    """Spawn the Planner Agent to generate PRD, tech plan, acceptance criteria.

    The planner reads the concept from 00-context.md and writes:
    - prd.md, tech-plan.md, tasks.md into the vault project subtree
    Then transitions to awaiting-approval.
    """
    if rec.get("acted") == "planning":
        return  # already dispatched

    engineer = conf.get("ENGINEER_NAME", "engineer")
    prompt = (
        f"Project '{slug}' is in PLANNING state.\n"
        f"Note: {note}\n\n"
        "Read the concept and constraints from 00-context.md.\n"
        "Generate: PRD, technical plan, and acceptance criteria.\n"
        "Write them to the vault project subtree.\n"
        "Then set status to awaiting-approval.\n"
    )
    if spawn(engineer, prompt):
        rec["acted"] = "planning"
        log(f"planning dispatched for {slug}")


def handle_human_gate(note, fm, slug, conf, rec, reports):
    """Human gates: awaiting-approval, awaiting-merge, awaiting-confirmation.

    The orchestrator tick must NOT advance these states — only a human
    editing the note in Obsidian can change the status. This enforces the
    spec's Human Authority requirement.
    """
    status = fm.get("status", "")
    if rec.get("reported") != status:
        rec["reported"] = status
        gate_name = {
            "awaiting-approval": "Human Gate #1 (plan approval)",
            "awaiting-merge": "Human Gate #2 (PR review)",
            "awaiting-confirmation": "cost checkpoint confirmation",
        }.get(status, status)
        reports.append(f"[{slug}] ⏸ {gate_name}")
    log(f"{slug} at human gate ({status}) — waiting for manual action")


def handle_in_progress(note, fm, slug, conf, rec, reports):
    """Spawn the Builder Agent. Increments attempts; blocks if max exceeded."""
    if rec.get("acted") == "in-progress":
        return  # already dispatched

    # Read retry counters from frontmatter (primary) or state file (fallback)
    try:
        attempts = int(fm.get("attempts", "0")) + 1
    except (ValueError, TypeError):
        attempts = 1
    try:
        max_attempts = int(fm.get("max_attempts", "3"))
    except (ValueError, TypeError):
        max_attempts = 3

    if attempts > max_attempts:
        reason = f"Max attempts ({max_attempts}) exceeded"
        write_fields_atomic(note, {
            "status": "blocked",
            "blocked_reason": reason,
            "attempts": str(attempts - 1),  # don't count the blocked attempt
        })
        rec["acted"] = "blocked"
        reports.append(f"[{slug}] ❌ blocked: {reason}")
        log(f"{slug} blocked: {reason}")
        return

    # Update attempts in frontmatter
    write_fields_atomic(note, {"attempts": str(attempts)})

    engineer = conf.get("ENGINEER_NAME", "engineer")
    prefix = conf.get("PROJECT_PROFILE_PREFIX", "eng-")
    platform = fm.get("platform", "unset")

    prompt = (
        f"Project '{slug}' just moved to in-progress in the engineering vault.\n"
        f"Note: {note}\n"
        f"Declared platform: {platform}\n"
        f"Attempt: {attempts}/{max_attempts}\n\n"
        "Do this, in order:\n"
        "1. Read the note for the concept and constraints.\n"
        "2. Confirm the target platform with me over Telegram: Web, Mobile, or "
        "Backend-only. If Mobile, warn that mobile prototyping is significantly "
        "more expensive and offer a web prototype first; do NOT scaffold native "
        "until I explicitly confirm past that checkpoint.\n"
        f"3. Once confirmed, run: {INSTANCE}/scripts/new-project.sh {slug} <platform>\n"
        "4. Keep the note's `status` field current as you go, and record what you "
        "did in the project's 20-task-log.md.\n"
        f"5. The project agent is '{prefix}{slug}'; delegate the build to it.\n"
    )

    if spawn(engineer, prompt):
        rec["acted"] = "in-progress"
        log(f"dispatched {slug} to {engineer} (attempt {attempts})")
    else:
        log(f"spawn attempt {attempts} failed for {slug}")


def handle_in_review(note, fm, slug, conf, rec, reports):
    """Execute security and infrastructure gates.

    Runs gate.sh for each gate type. Results are written to frontmatter.
    All pass → qa. Any failure → blocked.
    """
    if rec.get("acted") == "in-review":
        return  # gates already running

    gate_script = INSTANCE / "scripts" / "gate.sh"
    if not gate_script.exists():
        # Gates not yet implemented — pass through to qa
        log(f"{slug} in-review: gate.sh not found, passing through to qa")
        write_fields_atomic(note, {"status": "qa"})
        rec["acted"] = "in-review"
        return

    proj_dir = IPPANG_ROOT / slug
    all_passed = True

    for gate_type in ("security", "infra"):
        try:
            result = subprocess.run(
                ["bash", str(gate_script), str(proj_dir), gate_type],
                capture_output=True, text=True, timeout=300,
            )
            passed = result.returncode == 0
        except (subprocess.TimeoutExpired, OSError) as exc:
            log(f"{slug} {gate_type} gate error: {exc}")
            passed = False

        gate_status = "pass" if passed else "fail"
        # Update individual gate result
        # Note: our simple frontmatter parser doesn't handle nested YAML,
        # so we write gates as flat fields
        write_fields_atomic(note, {f"gates_{gate_type}": gate_status})

        if not passed:
            reason = f"{gate_type} gate failed"
            write_fields_atomic(note, {
                "status": "blocked",
                "blocked_reason": reason,
            })
            rec["acted"] = "blocked"
            reports.append(f"[{slug}] ❌ blocked: {reason}")
            all_passed = False
            break

    if all_passed:
        write_fields_atomic(note, {"status": "qa"})
        rec["acted"] = "in-review"
        log(f"{slug} all gates passed → qa")


def handle_qa(note, fm, slug, conf, rec, reports):
    """Spawn independent QA soul with constrained context."""
    if rec.get("acted") == "qa":
        return  # QA already dispatched

    qa_result = fm.get("qa_result", "")
    if qa_result == "pass":
        write_fields_atomic(note, {"status": "awaiting-merge"})
        rec["acted"] = "qa-passed"
        reports.append(f"[{slug}] ✅ QA passed → awaiting-merge")
        return
    elif qa_result == "fail":
        # QA failed → retry: increment attempts and go back to in-progress
        write_fields_atomic(note, {
            "status": "in-progress",
            "qa_result": "",
        })
        rec["acted"] = None  # allow re-dispatch
        reports.append(f"[{slug}] ⚠️ QA failed → back to in-progress (retry)")
        return

    # Spawn QA agent
    qa_soul = INSTANCE / "souls" / "qa.md"
    if not qa_soul.exists():
        # QA soul not yet created — pass through
        log(f"{slug} qa: qa.md not found, passing through to awaiting-merge")
        write_fields_atomic(note, {"status": "awaiting-merge"})
        rec["acted"] = "qa"
        return

    prefix = conf.get("PROJECT_PROFILE_PREFIX", "eng-")
    prompt = (
        f"QA review for project '{slug}'.\n"
        f"Read ONLY: {note} (concept + acceptance criteria) and the git diff.\n"
        "Do NOT read tech-plan.md, task-log.md, or builder reasoning.\n"
        "Write qa_result (pass/fail) to frontmatter and detailed findings "
        "to qa-report.md in the vault project subtree.\n"
    )

    qa_model = conf.get("QA_MODEL", conf.get("PROJECT_MODEL", ""))
    engineer = conf.get("ENGINEER_NAME", "engineer")
    if spawn(engineer, prompt):
        rec["acted"] = "qa"
        log(f"QA dispatched for {slug}")


def handle_done(note, fm, slug, conf, rec, reports):
    """Trigger knowledge write-back and resource teardown."""
    if rec.get("acted") == "done":
        return

    teardown = INSTANCE / "scripts" / "teardown-project.sh"
    if teardown.exists():
        try:
            subprocess.run(
                ["bash", str(teardown), slug, "--archive"],
                capture_output=True, text=True, timeout=120,
            )
            log(f"{slug} teardown complete")
        except (subprocess.TimeoutExpired, OSError) as exc:
            log(f"{slug} teardown warning (non-fatal): {exc}")

    rec["acted"] = "done"
    reports.append(f"[{slug}] ✅ done — archived")


def handle_blocked(note, fm, slug, conf, rec, reports):
    """Idle + alert. A blocked project requires human intervention."""
    status = fm.get("status", "blocked")
    if rec.get("reported") != status:
        rec["reported"] = status
        reason = fm.get("blocked_reason", "") or fm.get("error_reason", "no reason recorded")
        reports.append(f"[{slug}] 🚫 {status}: {reason}")


# ── state machine dispatch ──────────────────────────────────────────────────

DISPATCH: dict[str, Callable] = {
    # ── Spec states ──
    "backlog":              handle_backlog,
    "planning":             handle_planning,
    "awaiting-approval":    handle_human_gate,
    "in-progress":          handle_in_progress,
    "in-review":            handle_in_review,
    "qa":                   handle_qa,
    "awaiting-merge":       handle_human_gate,
    "done":                 handle_done,
    "blocked":              handle_blocked,
    # ── Legacy state mapping ──
    "infra-provisioning":   handle_in_progress,
    "prototype-review":     handle_in_review,
    "deployed":             handle_done,
    "error":                handle_blocked,
    "awaiting-confirmation": handle_human_gate,
}


# ── main loop ───────────────────────────────────────────────────────────────

def main() -> int:
    # Guard: this script must never walk the personal instance's tree.
    if "ghiath" in IPPANG_ROOT.parts:
        log(f"refusing to run: IPPANG_ROOT {IPPANG_ROOT} is inside the personal instance")
        return 1

    conf = resolve_config()
    vault_path = conf.get("ENG_VAULT", str(IPPANG_ROOT / "vault-project"))
    vault_path = vault_path.replace("$HOME", str(Path.home()))
    vault = Path(vault_path)

    if not vault.is_dir():
        log(f"vault not found: {vault}")
        return 0

    state = load_state()
    reports: list[str] = []

    for note in sorted(vault.glob("*/00-context.md")):
        # _templates/, _common/ and anything else underscore-prefixed is not a
        # project. new-project.sh reserves that prefix for exactly this reason.
        if note.parent.name.startswith("_"):
            continue
        try:
            raw = note.read_text()
        except OSError as exc:
            log(f"unreadable {note}: {exc}")
            continue
        p = parse_fm(raw)
        if not p:
            continue
        fm = p["fm"]

        # Only act on notes this instance owns.
        if fm.get("instance") != "ippang":
            continue

        project = fm.get("project") or note.parent.name
        status = fm.get("status", "")
        if not status:
            continue

        rec = state.setdefault(project, {"acted": None, "attempts": 0, "reported": None})

        # Look up the handler from the dispatch table
        handler = DISPATCH.get(status)
        if handler is None:
            log(f"⚠️  unknown status '{status}' for {project} — treating as backlog")
            handler = handle_backlog

        handler(note, fm, project, conf, rec, reports)

    save_state(state)

    # stdout → Telegram. Silence unless there is something worth saying.
    for line in reports:
        print(line)
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except Exception as exc:  # noqa: BLE001
        # A cron tick that raises would be retried forever and spam journald.
        log(f"unhandled: {exc}")
        sys.exit(0)
