#!/usr/bin/env bash
#
# setup-assistant.sh - Provision the single consolidated Personal Assistant profile on Telegram.
#
#   ./scripts/setup-assistant.sh
#
# Uses environment variables from .env:
#   ASSISTANT_TELEGRAM_BOT_TOKEN
#   ISFA_TELEGRAM_CHAT_ID
#   WIFE_TELEGRAM_CHAT_ID
#   FAMILY_GROUP_CHAT_ID

set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd)"

# shellcheck source=scripts/lib-config.sh
source "$ROOT/scripts/lib-config.sh"
_load_config "$ROOT"

getenv() { grep -E "^$1=" .env 2>/dev/null | head -n1 | cut -d= -f2- | sed -e "s/^['\"]//" -e "s/['\"]\$//"; }

TOKEN="$(getenv ASSISTANT_TELEGRAM_BOT_TOKEN || getenv ENG_TELEGRAM_BOT_TOKEN || echo "")"
ME_CHAT="$(getenv ME_TELEGRAM_CHAT_ID || getenv ISFA_TELEGRAM_CHAT_ID || getenv TELEGRAM_CHAT_ID || echo "")"
WIFE_CHAT="$(getenv WIFE_TELEGRAM_CHAT_ID || echo "")"
GROUP_CHAT="$(getenv FAMILY_GROUP_CHAT_ID || echo "")"

did()  { printf '    \033[32mdone\033[0m  %s\n' "$1"; }
step() { printf '\n\033[1m==> %s\033[0m\n' "$1"; }

step "Provisioning Consolidated Personal Assistant Profile"

[ -n "$TOKEN" ] || { echo "FATAL: ASSISTANT_TELEGRAM_BOT_TOKEN unset in .env" >&2; exit 1; }

# Profile name from agents.yaml or fallback to assistant
PROF_NAME="assistant"
PROF_DIR="$HOME/.hermes/profiles/$PROF_NAME"
PENV="$PROF_DIR/.env"

mkdir -p "$PROF_DIR"
touch "$PENV"

# 1. Profile config
hermes profile create "$PROF_NAME" 2>/dev/null || true
hermes -p "$PROF_NAME" config set model.default "openrouter/deepseek/deepseek-v4-flash"
hermes -p "$PROF_NAME" config set model.provider custom
hermes -p "$PROF_NAME" config set model.base_url "$KEIROUTER_BASE_URL"

# Workspace restricted to personal vault
mkdir -p "$IPPANG_ROOT/vault-personal"
hermes -p "$PROF_NAME" config set workspace.root "$IPPANG_ROOT/vault-personal"
hermes -p "$PROF_NAME" config set workspace.deny "[$HOME/ghiath,$IPPANG_ROOT/_instance,$ENG_VAULT]"

did "configured profile $PROF_NAME (model: openrouter/deepseek/deepseek-v4-flash)"

# 2. Token -> profile .env
grep -v '^TELEGRAM_BOT_TOKEN=' "$PENV" > "$PENV.tmp" 2>/dev/null || true
echo "TELEGRAM_BOT_TOKEN=$TOKEN" >> "$PENV.tmp"
mv "$PENV.tmp" "$PENV"; chmod 600 "$PENV"
did "token -> $PENV"

# 3. Write soul
# shellcheck source=scripts/lib-profile.sh
source "$ROOT/scripts/lib-profile.sh"
write_soul "$PROF_NAME" "$ROOT/souls/assistant.md"

# 4. allowed_chats -> config.yaml (including Isfa, Wife, and Group Chat)
CHATS_LIST=""
[ -n "$ME_CHAT" ] && CHATS_LIST="$ME_CHAT"
if [ -n "$WIFE_CHAT" ]; then
    [ -n "$CHATS_LIST" ] && CHATS_LIST="$CHATS_LIST, $WIFE_CHAT" || CHATS_LIST="$WIFE_CHAT"
fi
if [ -n "$GROUP_CHAT" ]; then
    [ -n "$CHATS_LIST" ] && CHATS_LIST="$CHATS_LIST, $GROUP_CHAT" || CHATS_LIST="$GROUP_CHAT"
fi

CFG="$PROF_DIR/config.yaml" CHATS="$CHATS_LIST" python3 - <<'PY'
import os, pathlib
cfg = pathlib.Path(os.environ["CFG"])
chats = os.environ["CHATS"]
lines = cfg.read_text().splitlines() if cfg.exists() else []

out, skip = [], False
for l in lines:
    if l.startswith("platforms:"): skip = True; continue
    if skip and (l.startswith(" ") or l.strip()==""): continue
    if skip and not l.startswith(" "): skip = False
    out.append(l)

out += ["platforms:", "  telegram:", f"    allowed_chats: [{chats}]"]
cfg.write_text("\n".join(out).rstrip()+"\n")
print(f"  allowed_chats: [{chats}] -> {cfg}")
PY

did "allowed_chats configured"

# 5. Start gateway
hermes -p "$PROF_NAME" gateway install --force --start-now
did "started hermes-gateway-assistant.service"

echo
echo "✅ Consolidated Personal Assistant setup complete!"
echo "   Profile: $PROF_NAME"
echo "   Model:   openrouter/deepseek/deepseek-v4-flash"
echo "   Allowed Chats: [$CHATS_LIST]"
