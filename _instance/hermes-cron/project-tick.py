#!/usr/bin/env python3
"""ippang project tick - run by `hermes cron` in --no-agent mode, every minute.

This is the TRIGGER for the engineering agentic workflow. It replaces the n8n
"vault watch" design, for the same reason the ghiath instance moved its handoffs
off n8n: hermes agents have NO HTTP endpoint. The gateway is a Telegram
long-poller and binds nothing, so a webhook aimed at 127.0.0.1:8646 hits a dead
port. A detached CLI one-shot (`hermes -p <profile> -z <prompt>`) is how you
invoke an agent from a script.

Two jobs:

1. Ingestion (spec 4.1). Scan the engineering vault for project notes whose
   `status` moved backlog -> in-progress, and spawn the orchestrator one-shot to
   provision them. Deduped by (project, status) in a state file, so a note edit
   that does not change `status` never re-fires - that is the debounce.

2. Reporting (spec 4.5). When a project reaches a terminal status (deployed /
   blocked / error / awaiting-confirmation), print one line to stdout. Under
   `hermes cron --deliver telegram`, stdout goes to the chat. Everything else
   goes to stderr, which lands in journald and stays out of Telegram.

Retry: a spawn that fails to launch is retried on the next tick, up to
MAX_ATTEMPTS. After that the note is flagged `status: error` with a reason, so
the failure is visible in Obsidian on every device rather than only in a log.

Install (on the host, once):
    ~/ippang/_instance/scripts/seed-cron.sh
    hermes cron create '* * * * *' --no-agent --script project-tick.py \\
        --deliver telegram --name ippang-projects

Config is read from ~/ippang/_instance/{agents.conf,.env}. It NEVER reads
~/ghiath: this script only ever opens paths under IPPANG_ROOT, and refuses to
run if that root resolves inside the personal instance.
"""
import hashlib
import json
import os
import shutil
import subprocess
import sys
from datetime import datetime, timezone
from pathlib import Path

IPPANG_ROOT = Path(os.environ.get("IPPANG_ROOT", str(Path.home() / "ippang")))
INSTANCE = IPPANG_ROOT / "_instance"
STATE_FILE = Path.home() / ".hermes" / "ippang-project-state.json"
SPAWN_LOG = Path.home() / ".hermes" / "ippang-spawn.log"
MAX_ATTEMPTS = 3

# Statuses that mean "a human should know". Printed to stdout -> Telegram.
TERMINAL = {"deployed", "blocked", "error", "awaiting-confirmation"}

HERMES = (
    os.environ.get("HERMES_BIN")
    or shutil.which("hermes")
    or str(Path.home() / ".local" / "bin" / "hermes")
)


def log(msg: str) -> None:
    # stderr -> journald, never delivered to Telegram
    print(f"[project-tick] {msg}", file=sys.stderr)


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


def parse_fm(raw: str):
    """Split YAML-ish frontmatter. Deliberately not a YAML parser: these notes
    are written by templates and by agents, and a hard dependency on PyYAML in a
    cron script that must never fail is not worth it."""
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
            # Strip a trailing YAML inline comment (" # ..."). The templates put
            # helpful comments after values (instance: ippang  # never ghiath),
            # and without this the value would read as "ippang  # never ghiath"
            # and never match. Only " #" (space-hash) starts a comment, so a
            # value like a URL fragment is left intact.
            v = v.split(" #", 1)[0]
            fm[k.strip()] = v.strip()
    return {"fm": fm, "block": block, "rest_at": end + 4}


def set_field(block: str, key: str, val: str) -> str:
    lines = block.split("\n")
    for i, line in enumerate(lines):
        if line.startswith(key + ":"):
            lines[i] = f"{key}: {val}"
            return "\n".join(lines)
    lines.append(f"{key}: {val}")
    return "\n".join(lines)


def write_fields(path: Path, updates: dict) -> None:
    """Read-modify-write the note's frontmatter in place.

    The livesync-bridge picks the change up off disk and replicates it to
    CouchDB, so the edit reaches every device. Writing here rather than through
    CouchDB directly avoids fighting the bridge over a document revision.
    """
    raw = path.read_text()
    p = parse_fm(raw)
    if not p:
        log(f"cannot patch {path}: no frontmatter")
        return
    block = p["block"]
    for k, v in updates.items():
        block = set_field(block, k, v)
    path.write_text("---\n" + block + "\n---" + raw[p["rest_at"]:])


def load_state() -> dict:
    try:
        return json.loads(STATE_FILE.read_text())
    except (FileNotFoundError, json.JSONDecodeError):
        return {}


def save_state(state: dict) -> None:
    STATE_FILE.parent.mkdir(parents=True, exist_ok=True)
    STATE_FILE.write_text(json.dumps(state, indent=2))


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


def main() -> int:
    # Guard: this script must never walk the personal instance's tree.
    if "ghiath" in IPPANG_ROOT.parts:
        log(f"refusing to run: IPPANG_ROOT {IPPANG_ROOT} is inside the personal instance")
        return 1

    conf = load_env(INSTANCE / "agents.conf")
    env = load_env(INSTANCE / ".env")
    engineer = conf.get("ENGINEER_NAME", "engineer")
    prefix = conf.get("PROJECT_PROFILE_PREFIX", "eng-")
    vault = Path(os.path.expandvars(conf.get("ENG_VAULT", str(IPPANG_ROOT / "vault-project"))))
    vault = Path(str(vault).replace("$HOME", str(Path.home())))

    if not vault.is_dir():
        log(f"vault not found: {vault}")
        return 0

    state = load_state()
    reports = []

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

        # Second line of defence behind the vault path: only ever act on notes
        # this instance owns. A personal note can never reach here anyway.
        if fm.get("instance") != "ippang":
            continue

        project = fm.get("project") or note.parent.name
        status = fm.get("status", "")
        platform = fm.get("platform", "")
        if not status:
            continue

        rec = state.setdefault(project, {"acted": None, "attempts": 0})

        # --- 2. reporting: terminal status reached, tell the human once -----
        if status in TERMINAL and rec.get("reported") != status:
            rec["reported"] = status
            url = fm.get("preview_url", "").strip()
            extra = f" -> {url}" if url else ""
            if status == "error":
                extra = f" ({fm.get('error_reason', 'no reason recorded')})"
            reports.append(f"[{project}] {status}{extra}")

        # --- 1. ingestion: backlog -> in-progress fires provisioning --------
        if status != "in-progress":
            # Remember the current status so the NEXT transition into
            # in-progress is detectable, and reset the attempt counter.
            if rec.get("acted") != status:
                rec["acted"] = status
                rec["attempts"] = 0
            continue

        if rec.get("acted") == "in-progress":
            continue  # already dispatched; the agent owns it now

        if rec.get("attempts", 0) >= MAX_ATTEMPTS:
            if rec.get("acted") != "error":
                write_fields(note, {
                    "status": "error",
                    "error_reason": f"orchestrator spawn failed after {MAX_ATTEMPTS} attempts",
                })
                rec["acted"] = "error"
                reports.append(f"[{project}] error (spawn failed x{MAX_ATTEMPTS})")
            continue

        prompt = (
            f"Project '{project}' just moved to in-progress in the engineering vault.\n"
            f"Note: {note}\n"
            f"Declared platform: {platform or 'unset'}\n\n"
            "Do this, in order:\n"
            "1. Read the note for the concept and constraints.\n"
            "2. Confirm the target platform with me over Telegram: Web, Mobile, or "
            "Backend-only. If Mobile, warn that mobile prototyping is significantly "
            "more expensive and offer a web prototype first; do NOT scaffold native "
            "until I explicitly confirm past that checkpoint.\n"
            f"3. Once confirmed, run: {INSTANCE}/scripts/new-project.sh {project} <platform>\n"
            "4. Keep the note's `status` field current as you go "
            "(infra-provisioning -> prototype-review -> deployed), and record what you "
            "did in the project's 20-task-log.md.\n"
            f"5. The project agent is '{prefix}{project}'; delegate the build to it.\n"
        )

        rec["attempts"] = rec.get("attempts", 0) + 1
        if spawn(engineer, prompt):
            rec["acted"] = "in-progress"
            rec["attempts"] = 0
            log(f"dispatched {project} to {engineer}")
        else:
            log(f"spawn attempt {rec['attempts']} failed for {project}")

    save_state(state)

    # stdout -> Telegram. Silence unless there is something worth saying.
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
