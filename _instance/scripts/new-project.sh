#!/usr/bin/env bash
#
# new-project.sh - provision one project. Idempotent at every step.
#
#   ./scripts/new-project.sh <projectname> <web|mobile|backend>
#
# Creates, in this order (task tracking starts WITH infra, not after):
#   ~/ippang/<name>/              repo + .env (mode 600)
#   ~/ippang/vault-project/<name>/  context, decisions, task log, reports
#   hermes profile eng-<name>       scoped to those two paths only
#   Supabase or Railway project     (backend)
#   OpenPanel project + SigNoz svc  (analytics/APM)
#   Cloudflare route <name>.projects.ghiath.id
#
# Every one of those has a matching teardown in teardown-project.sh.
#
# NOT DONE HERE: native mobile scaffolding. Section 4.3 of the spec requires an
# explicit second confirmation past the cost checkpoint before KMP is
# scaffolded; passing 'mobile' sets the target and stops, leaving the note at
# status: awaiting-confirmation.

set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd)"
# shellcheck disable=SC1091
# shellcheck source=lib-config.sh
source "$ROOT/scripts/lib-config.sh"
_load_config "$ROOT"
set -a; # shellcheck disable=SC1091
source "$ROOT/.env"; set +a
# shellcheck source=lib-profile.sh
source "$ROOT/scripts/lib-profile.sh"

NAME="${1:?usage: new-project.sh <projectname> <web|mobile|android|kmp|backend>}"
PLATFORM="${2:?usage: new-project.sh <projectname> <web|mobile|android|kmp|backend>}"

# --- name validation -------------------------------------------------------
# The name is used as a DNS label, a directory and a
# hermes profile suffix at once. Anything that is not a lowercase DNS label
# will break at least one of them, usually silently.
case "$NAME" in
	_*)  echo "FATAL: names starting with '_' are reserved (_shared, _upstream, _instance)" >&2; exit 1 ;;
esac
if ! printf '%s' "$NAME" | grep -qE '^[a-z0-9]([a-z0-9-]{0,38}[a-z0-9])?$'; then
	echo "FATAL: '$NAME' is not a valid DNS label (lowercase alnum + hyphen, <=40 chars)" >&2; exit 1
fi
# android/kmp are native-mobile platforms - they scaffold Android/Kotlin and
# therefore still pass through the cost checkpoint below, exactly like 'mobile'.
case "$PLATFORM" in
	web|mobile|android|kmp|backend|multi|fullstack) ;;
	*) echo "FATAL: platform must be web|mobile|android|kmp|backend|multi|fullstack" >&2; exit 1 ;;
esac

# Is this a native-mobile platform (governed by the cost checkpoint)?
is_native_mobile() { case "$1" in mobile|android|kmp) return 0 ;; *) return 1 ;; esac; }

PROFILE="${PROJECT_PROFILE_PREFIX}${NAME}"
PROJ_DIR="${PROJECTS_DIR:-$IPPANG_ROOT/projects}/$NAME"
VAULT_DIR="$ENG_VAULT/$NAME"

skip() { printf '    \033[33mskip\033[0m  %s\n' "$1"; }
did()  { printf '    \033[32mdone\033[0m  %s\n' "$1"; }
step() { printf '\n\033[1m==> %s\033[0m\n' "$1"; }

# --- port allocation -------------------------------------------------------
# Lowest free nominal port in the project range. Recorded so two concurrent
# projects never claim the same number.
alloc_port() {
	local p used
	used="$(grep -rhoE '^port: [0-9]+' "$ENG_VAULT"/*/00-context.md 2>/dev/null | awk '{print $2}' | sort -un)"
	for ((p = PROJECT_PORT_MIN; p <= PROJECT_PORT_MAX; p++)); do
		echo "$used" | grep -qx "$p" && continue
		ss -tlnH 2>/dev/null | awk '{print $4}' | grep -qE "[:.]${p}\$" && continue
		echo "$p"; return
	done
	echo "FATAL: no free port in $PROJECT_PORT_MIN-$PROJECT_PORT_MAX" >&2; exit 1
}

step "1/6  Directories"
if [ -d "$PROJ_DIR" ]; then
	skip "$PROJ_DIR exists"
else
	mkdir -p "$PROJ_DIR"
	did "created $PROJ_DIR"
fi

if [ "$PLATFORM" = "multi" ] || [ "$PLATFORM" = "fullstack" ]; then
	mkdir -p "$PROJ_DIR/app" "$PROJ_DIR/backend" "$PROJ_DIR/fe/user" "$PROJ_DIR/fe/admin"
	did "created multi-service scale directories: app/, backend/, fe/user/, fe/admin/"
fi
if [ -d "$VAULT_DIR" ]; then skip "$VAULT_DIR exists"; else mkdir -p "$VAULT_DIR"; did "created $VAULT_DIR"; fi

step "2/6  Project secrets file"
# Secrets live HERE, on disk, mode 600 - never in a vault note. Vault notes
# replicate to CouchDB and from there to every subscribed device; a token in a
# note is a token on your phone's filesystem and in CouchDB's revision history,
# where deleting the note does not remove it.
if [ -f "$PROJ_DIR/.env" ]; then
	skip "$PROJ_DIR/.env exists - not overwriting"
else
	sed "s/__PROJECT__/$NAME/g" "$ROOT/templates/project.env.example" > "$PROJ_DIR/.env"
	chmod 600 "$PROJ_DIR/.env"
	did "wrote $PROJ_DIR/.env (mode 600)"
fi
printf '.env\n.env.*\n!.env.example\nnode_modules/\ndist/\n.DS_Store\n' > "$PROJ_DIR/.gitignore"
did ".gitignore written"

step "3/6  Vault subtree"
PORT="$(alloc_port)"
if [ -f "$VAULT_DIR/00-context.md" ]; then
	skip "00-context.md exists - leaving status field alone"
	PORT="$(awk '/^port:/{print $2}' "$VAULT_DIR/00-context.md")"
else
	sed -e "s/__PROJECT__/$NAME/g" -e "s/__PLATFORM__/$PLATFORM/g" \
	    -e "s/__PORT__/$PORT/g"    -e "s/__DATE__/$(date -Iseconds)/g" \
	    "$ENG_VAULT/_templates/00-context.md" > "$VAULT_DIR/00-context.md"
	did "00-context.md (port $PORT)"
fi
for F in 10-architecture 20-task-log 30-api 40-reports; do
	if [ -f "$VAULT_DIR/$F.md" ]; then skip "$F.md exists"
	else sed "s/__PROJECT__/$NAME/g" "$ENG_VAULT/_templates/$F.md" > "$VAULT_DIR/$F.md"; did "$F.md"; fi
done

step "4/6  hermes profile $PROFILE"
if [ -d "$HOME/.hermes/profiles/$PROFILE" ]; then
	skip "profile $PROFILE exists - reconfiguring in place"
else
	hermes profile create "$PROFILE"; did "created $PROFILE"
fi
hermes -p "$PROFILE" config set model.default  "$PROJECT_MODEL"
hermes -p "$PROFILE" config set model.provider custom
hermes -p "$PROFILE" config set model.base_url "$KEIROUTER_BASE_URL"
hermes -p "$PROFILE" config set model.api_key  "$KEIROUTER_VIRTUAL_KEY"

# --- cross-project isolation (spec 4.2) ------------------------------------
# Enforced at the FILESYSTEM boundary, not the database boundary.
#
# The spec offered "separate CouchDB DB per project, or ACL within one DB".
# Both were rejected:
#   - one DB per project: Obsidian LiveSync binds one plugin config to one
#     database, so N projects would mean N vaults to add on every device by
#     hand. It does not scale past a handful and it is manual work on mobile.
#   - per-document ACL inside one DB: CouchDB's _security is per-database
#     only. There is no document-level ACL to configure. It does not exist.
#
# What actually holds: each project profile's workspace is restricted to its
# own two directories. It cannot open a sibling project's files, ~/ghiath, or
# the instance's own .env, because those paths are outside its root. The vault
# is one CouchDB database, so a project's NOTES are visible to a device syncing
# the vault - that is intended, you need to read them - but no project AGENT
# can read another project's code or secrets.
hermes -p "$PROFILE" config set workspace.root "$PROJ_DIR"
hermes -p "$PROFILE" config set workspace.allow "[$VAULT_DIR]"
hermes -p "$PROFILE" config set workspace.deny  "[$HOME/ghiath,$IPPANG_ROOT/_instance,$ENG_VAULT]"
did "workspace: rw $PROJ_DIR + $VAULT_DIR; all else denied"

# Skills + soul. The platform-specific skill and the per-project role give this build
# agent the toolchain knowledge and its boundaries. __PROJECT__ in
# the role text is substituted with the project name.
# Lifecycle skills (always loaded)
seed_skill "$PROFILE" scaffold
seed_skill "$PROFILE" build-report
seed_skill "$PROFILE" teardown

# Platform-specific skills
case "$PLATFORM" in
	android|kmp|mobile) seed_skill "$PROFILE" android-dev ;;
	web|astro|react)    seed_skill "$PROFILE" web-dev ;;
	backend)            seed_skill "$PROFILE" backend-dev ;;
esac

# On-demand remote skill repositories declared in agents.yaml (e.g. chrisbanes/skills)
"$ROOT/scripts/fetch-skill-repo.sh" "$PROFILE" "$PLATFORM"
write_soul "$PROFILE" "$ROOT/souls/project.md" "$NAME"

# No gateway is installed for project profiles. They are spawned by the
# orchestrator (`hermes -p <profile> -z`), not driven directly over Telegram,
# so there is no second poller and no extra systemd unit per project.
did "no gateway installed (spawned by orchestrator, by design)"

# Android/KMP: make ./gradlew work with zero env by pinning the SDK path, and
# add the Android-specific ignores + keystore var names to the project.
if is_native_mobile "$PLATFORM"; then
	if [ -f "$IPPANG_ROOT/_shared/android-env.sh" ]; then
		# shellcheck disable=SC1091
		SDK_DIR="$(. "$IPPANG_ROOT/_shared/android-env.sh"; echo "$ANDROID_HOME")"
		printf 'sdk.dir=%s\n' "$SDK_DIR" > "$PROJ_DIR/local.properties"
		did "wrote local.properties (sdk.dir=$SDK_DIR)"
	else
		skip "android SDK not installed - run ./scripts/install-android-sdk.sh, then re-run"
	fi
	# local.properties and keystores must never be committed.
	printf 'local.properties\n*.jks\n*.keystore\n.gradle/\nbuild/\n' >> "$PROJ_DIR/.gitignore"
	# Keystore vars belong in the project .env (mode 600), never the vault.
	if ! grep -q ANDROID_KEYSTORE_PATH "$PROJ_DIR/.env" 2>/dev/null; then
		cat >> "$PROJ_DIR/.env" <<-'AND'

		# --- Android release signing (never commit, never put in a vault note) ---
		ANDROID_KEYSTORE_PATH=
		ANDROID_KEYSTORE_PASSWORD=
		ANDROID_KEY_ALIAS=
		ANDROID_KEY_PASSWORD=
		AND
		did "added Android signing vars to project .env"
	fi
fi

step "5/6  Infrastructure"
"$ROOT/scripts/provision-infra.sh" "$NAME" "$PLATFORM"

step "6/6  Preview route"
# Only web gets a Cloudflare preview subdomain. Native mobile has no web URL to
# serve, and backend-only is not user-facing.
if [ "$PLATFORM" = "web" ]; then
	"$ROOT/scripts/cloudflare-route.sh" create "$NAME"
else
	skip "$PLATFORM: no web preview subdomain"
fi

echo
if is_native_mobile "$PLATFORM"; then
	cat <<EOF

  ==> COST CHECKPOINT - stopping before native scaffolding.

  Mobile builds are significantly more expensive to prototype than web. Nothing
  native has been scaffolded. The vault note is at status: awaiting-confirmation.

  To start with a web prototype instead (recommended):
      ./scripts/new-project.sh $NAME web

  The eng-$NAME profile already carries the android-dev skill and SDK path, so
  once you confirm, scaffolding builds immediately. To proceed:
      ./scripts/scaffold.sh $NAME ${PLATFORM/mobile/kmp} --i-confirm-mobile-cost

EOF
else
	echo "  Project '$NAME' provisioned. Validate: ./scripts/validate.sh project $NAME"
fi
