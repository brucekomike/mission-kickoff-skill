#!/usr/bin/env bash
# mission-kickoff: merge a worker's feature branch, governed by the MK_MERGE toggle.
#
#   merge.sh policy [--repo DIR]             print the effective setting: ask | auto (and where it came from)
#   merge.sh branch <feature> [--repo DIR] [--approved]
#                                            merge <feature> into the branch checked out in DIR (default: cwd)
#
# MK_MERGE comes from the workspace profile (<root>/.config/.mission-kickoff.sh); a real
# MK_MERGE in the environment overrides it. Unset or invalid means ask.
#   ask   merging needs the user's yes: the script refuses unless --approved is passed
#   auto  merge a finished, conflict-free branch without asking
#
# This is SEPARATE from pushing. This script never pushes, never deletes the branch and
# never forces anything; whether the result is pushed is the push skill's business
# (<root>/.config/.push.sh), not this setting's.
#
# Exit: 0 merged (or already merged) · 2 refused / needs approval / bad usage · 4 conflict (merge aborted)
set -uo pipefail

HERE="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
PROFILE="$HERE/profile.sh"

die() { printf 'merge: %s\n' "$1" >&2; exit "${2:-2}"; }
say() { printf 'merge: %s\n' "$*"; }

cmd="${1:-policy}"; [ $# -gt 0 ] && shift
case "$cmd" in
  policy|branch) ;;
  -h|--help|help) sed -n '2,17p' "$0"; exit 0 ;;
  *) die "unknown command: $cmd (policy|branch)" ;;
esac

feature=""
if [ "$cmd" = branch ]; then
  feature="${1:-}"; [ -n "$feature" ] || die "usage: merge.sh branch <feature> [--repo DIR] [--approved]"
  shift
fi
REPO="."; approved=0
while [ $# -gt 0 ]; do
  case "$1" in
    --repo) REPO="${2:?--repo needs a directory}"; shift ;;
    --approved) approved=1 ;;
    *) die "unknown option: $1" ;;
  esac
  shift
done

# The profile is the one that belongs to the repo being merged, not to wherever this was
# launched from: profile.sh walks up from $PWD, so step into the repo first.
cd "$REPO" 2>/dev/null || die "no such directory: $REPO"

# A real environment value beats the file, same as the other skills.
ENV_MERGE="${MK_MERGE:-}"
CFG="$(bash "$PROFILE" --config 2>/dev/null || true)"
# shellcheck disable=SC1090
[ -n "$CFG" ] && [ -f "$CFG" ] && . "$CFG"

policy="${ENV_MERGE:-${MK_MERGE:-}}"
if [ -n "$ENV_MERGE" ]; then origin="environment"
elif [ -n "${MK_MERGE:-}" ] && [ -n "$CFG" ]; then origin="$CFG"
else origin="default (no MK_MERGE set)"; fi
policy="$(printf '%s' "${policy:-ask}" | tr '[:upper:]' '[:lower:]')"
case "$policy" in
  ask|auto) ;;
  *) say "WARNING: MK_MERGE='$policy' is not ask|auto — treating it as ask" >&2; policy=ask ;;
esac

[ "$cmd" = policy ] && { printf 'merge: %s  [%s]\n' "$policy" "$origin"; exit 0; }

top="$(git rev-parse --show-toplevel 2>/dev/null)" || die "not a git repository: $REPO"
g() { git -C "$top" "$@"; }

base="$(g symbolic-ref --quiet --short HEAD 2>/dev/null || true)"
[ -n "$base" ] || die "detached HEAD in $top — check out the branch to merge INTO first"
[ "$base" != "$feature" ] || die "'$feature' is the branch checked out here; run this from the checkout that holds the base branch"
g show-ref --verify --quiet "refs/heads/$feature" || die "no local branch '$feature' in $top"

if g merge-base --is-ancestor "$feature" "$base" 2>/dev/null; then
  say "'$feature' is already merged into '$base' — nothing to do"; exit 0
fi

if [ "$policy" = ask ] && [ "$approved" != 1 ]; then
  die "MK_MERGE is ask: get the user's yes to merge '$feature' into '$base', then re-run with --approved" 2
fi

[ -z "$(g status --porcelain)" ] || die "work tree of $top is not clean — commit or stash first; nothing was merged"

# A worker's branch is only finished when its own worktree has nothing uncommitted.
wt=""; while IFS= read -r line; do
  case "$line" in
    "worktree "*) wt="${line#worktree }" ;;
    "branch refs/heads/$feature") if [ "$wt" != "$top" ] && [ -n "$(git -C "$wt" status --porcelain 2>/dev/null)" ]; then
        die "'$feature' has uncommitted changes in its worktree ($wt) — the worker is not finished; nothing was merged"; fi ;;
  esac
done < <(g worktree list --porcelain)

say "$policy: merging '$feature' into '$base' ($(g rev-list --count "$base..$feature") commit(s))"
if g merge --no-ff --no-gpg-sign --no-edit "$feature" >/dev/null 2>&1; then
  say "merged: $(g log -1 --format='%h %s')"
  say "NOT pushed, and '$feature' was left in place. Pushing is governed by the push skill, not MK_MERGE."
  exit 0
fi
g merge --abort >/dev/null 2>&1 || true
die "conflicts merging '$feature' into '$base' — the merge was aborted and nothing changed. Tell the user; do not resolve silently." 4
