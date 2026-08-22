#!/usr/bin/env bash
#
# lib-profile.sh - shared helpers for seeding skills and writing the SOUL role
# block into a hermes profile. Sourced by provision.sh and new-project.sh.
#
# Mirrors the ghiath convention exactly (see ~/ghiath/scripts/hermes.sh):
#   - skills are copied additively into profiles/<p>/skills/custom/
#   - the role lives in profiles/<p>/SOUL.md inside a managed marker block that
#     is replaced whole each run, so re-running never duplicates it and any text
#     you add OUTSIDE the markers is left untouched.

IPPANG_ROLE_BEGIN="<!-- ippang:role:begin - managed by provision, edits here are overwritten -->"
IPPANG_ROLE_END="<!-- ippang:role:end -->"

# seed_skill <profile> <skill-name>  - copy ONE named skill into the profile.
seed_skill() {
	local profile="$1" skill="$2" base_dir src dest
	base_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/../skills" && pwd)"
	src="$(find "$base_dir" -maxdepth 4 -type d -name "$skill" | head -n1)"
	[ -n "$src" ] && [ -d "$src" ] || { echo "    WARN  skill '$skill' not found in $base_dir" >&2; return 0; }
	dest="$HOME/.hermes/profiles/$profile/skills/custom/$skill"
	mkdir -p "$dest"
	cp -R "$src/." "$dest/"
	echo "    done  seeded skill [$skill] -> $profile"
}

# seed_skills <profile>  - copy every skill under _instance/skills/ into the
# profile's custom skills dir. Additive; never removes a hand-placed skill.
seed_skills() {
	local profile="$1" src dest
	src="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/skills"
	[ -d "$src" ] || return 0
	dest="$HOME/.hermes/profiles/$profile/skills/custom"
	mkdir -p "$dest"
	cp -R "$src/." "$dest/"
	echo "    done  seeded skills [$(cd "$src" && ls -d */ 2>/dev/null | tr -d / | tr '\n' ' ')] -> $profile"
}

# write_soul <profile> <role-file> [project]  - render the role file into the
# profile's SOUL.md managed block. If <project> is given, __PROJECT__ in the
# role text is substituted.
write_soul() {
	local profile="$1" rolefile="$2" project="${3:-}"
	local soul="$HOME/.hermes/profiles/$profile/SOUL.md"
	[ -f "$rolefile" ] || { echo "    WARN  role file $rolefile missing" >&2; return 0; }
	mkdir -p "$(dirname "$soul")"; touch "$soul"

	# Strip any previous managed block so the role never duplicates.
	awk -v b="$IPPANG_ROLE_BEGIN" -v e="$IPPANG_ROLE_END" '
		$0 == b { skip = 1; next }
		$0 == e { skip = 0; next }
		skip { next }
		{ print }
	' "$soul" > "$soul.tmp"
	# Trim trailing blank lines.
	awk 'NF {p = NR} {l[NR] = $0} END {for (i = 1; i <= p; i++) print l[i]}' "$soul.tmp" > "$soul"
	rm -f "$soul.tmp"

	{
		printf '\n%s\n' "$IPPANG_ROLE_BEGIN"
		local agents_md="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/AGENTS.md"
		if [ -f "$agents_md" ]; then
			cat "$agents_md"
			printf '\n---\n\n'
		fi
		if [ -n "$project" ]; then
			sed "s/__PROJECT__/$project/g" "$rolefile"
		else
			cat "$rolefile"
		fi
		printf '%s\n' "$IPPANG_ROLE_END"
	} >> "$soul"
	echo "    done  wrote SOUL role block -> $profile"
}
