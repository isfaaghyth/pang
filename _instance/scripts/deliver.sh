#!/usr/bin/env bash
#
# deliver.sh - send text and files to the engineer's Telegram chat. This is how
# the agent returns build artifacts and screenshots: hermes agents reply in
# text, but Telegram's upload endpoints take real file uploads, and the agent
# has shell access to call this.
#
#   deliver.sh <file> [caption]          # .png/.jpg -> sendPhoto, else sendDocument
#   deliver.sh --text "<message>"        # sendMessage
#   deliver.sh --album "<caption>" a.png b.png ...   # sendMediaGroup (max 10)
#
#   ./scripts/deliver.sh ~/ippang/helloworld/app/build/outputs/apk/debug/app-debug.apk "helloworld debug build"
#
# Telegram recompresses sendPhoto images, so a pixel-exact diff loses fidelity.
# Set REPORT_MEDIA=document to send an album as documents instead.
#
# Reads the bot token + chat id from .env (grep, not source, to tolerate any
# special characters in values).

set -euo pipefail
cd "$(dirname "$0")/.."
getenv() { grep -E "^$1=" .env | head -n1 | cut -d= -f2- | sed -e "s/^['\"]//" -e "s/['\"]\$//"; }
TOKEN="$(getenv ENG_TELEGRAM_BOT_TOKEN)"
CHAT="$(getenv TELEGRAM_CHAT_ID)"
API="https://api.telegram.org/bot${TOKEN}"

[ -n "$TOKEN" ] || { echo "ENG_TELEGRAM_BOT_TOKEN unset in .env" >&2; exit 1; }
[ -n "$CHAT" ]  || { echo "TELEGRAM_CHAT_ID unset in .env" >&2; exit 1; }

# Telegram answers every call with JSON. The old version used `curl -sf`, which
# throws the body away and left one message covering three unrelated causes;
# print what the API actually said instead.
post() {
	local method="$1"; shift
	local resp
	resp="$(curl -s "$@" "$API/$method")" || { echo "deliver: curl failed calling $method" >&2; return 1; }
	if printf '%s' "$resp" | grep -q '"ok":true'; then
		return 0
	fi
	local desc
	desc="$(printf '%s' "$resp" | sed -n 's/.*"description":"\([^"]*\)".*/\1/p')"
	echo "deliver: $method failed: ${desc:-$resp}" >&2
	return 1
}

case "${1:-}" in
	--text)
		MSG="${2:?usage: deliver.sh --text <message>}"
		post sendMessage -F "chat_id=$CHAT" -F "text=$MSG" \
			&& echo "sent message to Telegram"
		;;

	--album)
		CAPTION="${2:-}"; shift 2
		[ "$#" -gt 0 ] || { echo "usage: deliver.sh --album <caption> <image>..." >&2; exit 1; }
		# Telegram caps a media group at 10.
		TYPE="photo"; [ "${REPORT_MEDIA:-photo}" = "document" ] && TYPE="document"
		ARGS=(-F "chat_id=$CHAT")
		FILES=()
		i=0
		for f in "$@"; do
			[ -f "$f" ] || continue
			[ "$i" -ge 10 ] && break
			ARGS+=(-F "f$i=@$f")
			FILES+=("$f")
			i=$((i + 1))
		done
		[ "${#FILES[@]}" -gt 0 ] || { echo "deliver: no readable images in album" >&2; exit 1; }
		# Build the media array with python3 so captions are JSON-escaped.
		MEDIA="$(python3 -c '
import json, sys
kind, caption, files = sys.argv[1], sys.argv[2], sys.argv[3:]
items = []
for n, _ in enumerate(files):
    item = {"type": kind, "media": f"attach://f{n}"}
    if n == 0 and caption:
        item["caption"] = caption
    items.append(item)
print(json.dumps(items))' "$TYPE" "$CAPTION" "${FILES[@]}")"
		ARGS+=(-F "media=$MEDIA")
		post sendMediaGroup "${ARGS[@]}" \
			&& echo "delivered ${#FILES[@]} image(s) to Telegram"
		;;

	"" | -h | --help)
		sed -n '3,18p' "$0" >&2
		exit 1
		;;

	*)
		FILE="$1"
		CAPTION="${2:-}"
		[ -f "$FILE" ] || { echo "no such file: $FILE" >&2; exit 1; }
		# sendPhoto renders inline in the chat; everything else is a document.
		# APKs are often >20MB; sendDocument allows up to 50MB for bots.
		case "$(printf '%s' "$FILE" | tr '[:upper:]' '[:lower:]')" in
			*.png|*.jpg|*.jpeg|*.webp)
				post sendPhoto -F "photo=@$FILE" -F "chat_id=$CHAT" -F "caption=$CAPTION" ;;
			*)
				post sendDocument -F "document=@$FILE" -F "chat_id=$CHAT" -F "caption=$CAPTION" ;;
		esac && echo "delivered $(basename "$FILE") to Telegram"
		;;
esac
