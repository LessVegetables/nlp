#!/usr/bin/env bash
# Moves work between the Mac and the uni GPU server through GitHub.
# Works the same on both machines. Never force-pushes or discards changes.
#
#   ./sync.sh status                    what differs from GitHub
#   ./sync.sh pull                      get the latest from GitHub
#   ./sync.sh push [paths] [-m "msg"]   commit, bring in new commits, push
#
# Without paths, push commits everything that isn't gitignored.

set -euo pipefail

MAX_MB=50 # GitHub rejects files over 100 MB

die() { printf '\n%s\n' "$*" >&2; exit 1; }
usage() { sed -n '2,9s/^# \{0,1\}//p' "$0"; }

# Paths are relative to the repo root, wherever the script is called from.
cd "$(dirname "$0")"

branch=$(git symbolic-ref --quiet --short HEAD) || die "Not on a branch. Run: git switch main"
remote="origin/$branch"
if [ "$(uname)" = Darwin ]; then machine=mac; else machine=server; fi

if [ -e "$(git rev-parse --git-path MERGE_HEAD)" ]; then
  die "A merge is already in progress. Finish it, or run: git merge --abort"
fi

fetch() { git fetch --quiet origin || die "Couldn't reach GitHub. Nothing was changed."; }
ahead() { git rev-list --count "$remote..HEAD"; }
behind() { git rev-list --count "HEAD..$remote"; }

integrate() {
  [ "$(behind)" -gt 0 ] || return 0
  git merge --no-edit "$remote" && return 0

  if [ -e "$(git rev-parse --git-path MERGE_HEAD)" ]; then
    echo
    echo "Changed on both machines:"
    git -c core.quotePath=false diff --name-only --diff-filter=U | sed 's/^/  /'
    git merge --abort
    die "Merge undone. Your work is still committed on this machine, but not on main on GitHub.
To put it on GitHub as a separate branch and sort it out from there:
  git push origin HEAD:refs/heads/from-$machine-$(date +%Y%m%d-%H%M%S)"
  fi
  die "Git refused to merge because of uncommitted changes here (see above). Nothing was lost.
Commit them first with: ./sync.sh push"
}

check_sizes() {
  local file bytes too_big=0
  while IFS= read -r -d '' file; do
    [ -f "$file" ] || continue
    bytes=$(($(wc -c < "$file")))
    if [ "$bytes" -gt $((MAX_MB * 1024 * 1024)) ]; then
      echo "Too big for git: $file ($((bytes / 1024 / 1024)) MB)" >&2
      too_big=1
    fi
  done < <(
    git ls-files -z --modified --others --exclude-standard -- "$@"
    git diff --cached --name-only -z -- "$@"
  )
  [ "$too_big" -eq 0 ] || die "Nothing was committed. Add these files to .gitignore, or move them out of the repo."
}

cmd_status() {
  fetch
  echo "Not on GitHub yet: $(ahead) commit(s)"
  git log --oneline "$remote..HEAD"
  echo "New on GitHub:     $(behind) commit(s)"
  git log --oneline "HEAD..$remote"
  echo "Uncommitted here:"
  git -c core.quotePath=false status --short
}

cmd_pull() {
  fetch
  if [ "$(behind)" -eq 0 ]; then
    echo "Already up to date."
    return
  fi
  integrate
  echo "Pulled. Now at: $(git log -1 --format='%h %s')"
}

cmd_push() {
  local message="" paths=()
  while [ $# -gt 0 ]; do
    case "$1" in
      -m) [ $# -ge 2 ] || die "-m needs a message."; message=$2; shift 2 ;;
      -*) die "Unknown option: $1" ;;
      *) paths+=("$1"); shift ;;
    esac
  done
  if [ ${#paths[@]} -eq 0 ]; then paths=(.); fi
  if [ -z "$message" ]; then
    if [ "${paths[*]}" = . ]; then message="sync from $machine"; else message="${paths[*]}: sync from $machine"; fi
  fi

  check_sizes "${paths[@]}"
  fetch
  git add -A -- "${paths[@]}"
  if git diff --cached --quiet -- "${paths[@]}"; then
    echo "Nothing new to commit."
  else
    # With paths given, git commits only those and leaves other staged files alone.
    git commit --quiet -m "$message" -- "${paths[@]}"
    git -c core.quotePath=false show --stat --format='Committed %h %s' HEAD
  fi

  integrate
  if [ "$(ahead)" -eq 0 ]; then
    echo "Nothing to push."
    return
  fi
  git push origin "HEAD:refs/heads/$branch" || die "Push failed. Your work is committed on this machine but isn't on GitHub.
If GitHub asked for a login, this machine needs GitHub credentials. Otherwise, run the same command again."
  echo "Pushed."
}

command=${1:-help}
[ $# -eq 0 ] || shift
case "$command" in
  status) cmd_status ;;
  pull) cmd_pull ;;
  push) cmd_push "$@" ;;
  help | -h | --help) usage ;;
  *) usage; die "Unknown command: $command" ;;
esac
