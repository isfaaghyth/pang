#!/usr/bin/env bash
#
# setup-telegram.sh - connect the engineer to Telegram so you can drive it by
# messaging the bot. Idempotent. Run after putting ENG_TELEGRAM_BOT_TOKEN +
# TELEGRAM_CHAT_ID in .env.
#
# Mechanism (matches ghiath's hermes.sh):
#   - the bot token goes in the PROFILE'S own .env (~/.hermes/profiles/<p>/.env)
#     as TELEGRAM_BOT_TOKEN=... ; hermes reads it there and connects the bot
#     when that profile's gateway runs. (`config set platforms.telegram.*` is
#     NOT valid - hermes treats it as an env-var name.)
#   - allowed_chats is written into the profile's config.yaml.
# Uses a NEW @BotFather bot - never a ghiath token (two pollers on one token make
# both drop messages).

set -euo pipefail
cd "$(dirname "$0")/.."
# shellcheck source=scripts/lib-config.sh
source "scripts/lib-config.sh"
_load_config "."
getenv() { grep -E "^$1=" .env | head -n1 | cut -d= -f2- | sed -e "s/^['\"]//" -e "s/['\"]\$//"; }
TOKEN="$(getenv ENG_TELEGRAM_BOT_TOKEN)"; CHAT="$(getenv TELEGRAM_CHAT_ID)"

[ -n "$TOKEN" ] || { echo "FATAL: ENG_TELEGRAM_BOT_TOKEN unset in .env" >&2; exit 1; }
[ -n "$CHAT" ]  || { echo "FATAL: TELEGRAM_CHAT_ID unset in .env" >&2; exit 1; }
if [ -f "$HOME/ghiath/.env" ] && grep -qF "$TOKEN" "$HOME/ghiath/.env" 2>/dev/null; then
  echo "FATAL: that token belongs to a ghiath bot. Use a SEPARATE bot." >&2; exit 1
fi

PROF="$HOME/.hermes/profiles/$ENGINEER_NAME"
PENV="$PROF/.env"
mkdir -p "$PROF"; touch "$PENV"

# 1. token -> profile .env
grep -v '^TELEGRAM_BOT_TOKEN=' "$PENV" > "$PENV.tmp" 2>/dev/null || true
echo "TELEGRAM_BOT_TOKEN=$TOKEN" >> "$PENV.tmp"
mv "$PENV.tmp" "$PENV"; chmod 600 "$PENV"
echo "  token -> $PENV"

# 2. allowed_chats -> config.yaml (restrict to your chat only). Python edit so
#    we don't clobber the rest of the YAML.
CFG="$PROF/config.yaml" CHAT="$CHAT" python3 - <<'PY'
import os, pathlib
cfg = pathlib.Path(os.environ["CFG"]); chat = os.environ["CHAT"]
lines = cfg.read_text().splitlines() if cfg.exists() else []
# Drop any existing platforms/telegram block we manage, then re-append a clean one.
out, skip = [], False
for l in lines:
    if l.startswith("platforms:"): skip = True; continue
    if skip and (l.startswith(" ") or l.strip()==""):  # inside the block
        continue
    if skip and not l.startswith(" "): skip = False
    out.append(l)
out += ["platforms:", "  telegram:", f"    allowed_chats: [{chat}]"]
cfg.write_text("\n".join(out).rstrip()+"\n")
print(f"  allowed_chats: [{chat}] -> {cfg}")
PY

# 3. gateway
PORT="${ENGINEER_PORT:-8646}" hermes -p "$ENGINEER_NAME" gateway install --force --start-now
echo "  gateway installed + started"
