#!/usr/bin/env bash
# Runs inside the tab opened by the `worktree_new` Rex action.
#   worktree-new.sh <checkout-dir> [branch]
#
# Picks/asks for a branch, creates a worktree for it, renames the Rex tab to the
# branch name and replaces itself with a shell inside the worktree.
#
# New branches start from <checkout-dir>'s HEAD. Worktrees live in
# <main-repo>/.worktrees/<branch>, which is added to .git/info/exclude so it stays
# out of `git status` without touching the repo's .gitignore.

set -uo pipefail

src="$1"
branch="${2:-}"

fail() {
    printf '\n\e[31m%s\e[0m\n' "$*" >&2
    read -rsn1 -p "Press any key to close this tab…"
    exit 1
}

cd "$src" || fail "cannot cd into $src"

# The main checkout, even when the action was run from inside a linked worktree.
common_dir=$(git rev-parse --path-format=absolute --git-common-dir) || fail "not a git repository: $src"
main_repo=$(dirname "$common_dir")
repo_name=$(basename "$main_repo")
root="$main_repo/.worktrees"

if [[ -z "$branch" ]]; then
    printf 'New worktree for \e[1m%s\e[0m (from %s)\n\n' "$repo_name" "$(git rev-parse --abbrev-ref HEAD)"
    if command -v fzf >/dev/null; then
        # Pick an existing branch, or type a name that matches nothing to create it.
        out=$(git for-each-ref --format='%(refname:short)' refs/heads refs/remotes \
                | grep -v '/HEAD$' \
                | fzf --print-query --height=40% --reverse \
                      --prompt='branch> ' --header='enter: pick branch, or type a new name')
        status=$?
        [[ $status -eq 130 ]] && exit 0 # esc / ctrl-c closes the tab
        query=$(sed -n 1p <<<"$out")
        pick=$(sed -n 2p <<<"$out")
        branch="${pick:-$query}"
    else
        read -rep 'branch> ' branch
    fi
fi

branch="${branch#"${branch%%[![:space:]]*}"}"
branch="${branch%"${branch##*[![:space:]]}"}"
[[ -z "$branch" ]] && exit 0

# A picked remote branch (origin/foo) becomes a local tracking branch foo.
for remote in $(git remote); do
    if [[ "$branch" == "$remote/"* ]] && git show-ref --verify --quiet "refs/remotes/$branch"; then
        branch="${branch#"$remote/"}"
        break
    fi
done

git check-ref-format --branch "$branch" >/dev/null 2>&1 || fail "invalid branch name: $branch"

path="$root/${branch//\//-}"

exclude="$common_dir/info/exclude"
if ! grep -qxF '/.worktrees/' "$exclude" 2>/dev/null; then
    mkdir -p "$(dirname "$exclude")" && printf '/.worktrees/\n' >>"$exclude"
fi

existing=$(git worktree list --porcelain | awk -v b="refs/heads/$branch" '
    /^worktree /{ wt = substr($0, 10) } $0 == "branch " b { print wt; exit }')

if [[ -n "$existing" ]]; then
    printf 'Branch %s is already checked out at %s\n' "$branch" "$existing"
    path="$existing"
elif git show-ref --verify --quiet "refs/heads/$branch"; then
    git worktree add "$path" "$branch" || fail "git worktree add failed"
elif git for-each-ref --format='%(refname)' "refs/remotes/*/$branch" | grep -q .; then
    # git DWIMs this into a local branch tracking the remote one.
    git worktree add "$path" "$branch" || fail "git worktree add failed"
else
    git worktree add -b "$branch" "$path" || fail "git worktree add failed"
fi

# Name the tab after the branch.
rex_bin="${REX_BIN_DIR:+$REX_BIN_DIR/rex}"
rex_bin="${rex_bin:-$(command -v rex)}"
if [[ -n "$rex_bin" && -n "${REX_BLOCK:-}" ]]; then
    window=$("$rex_bin" block inspect "$REX_BLOCK" --json 2>/dev/null | jq -r '.block.window_id // empty' 2>/dev/null)
    [[ -n "$window" ]] && "$rex_bin" window rename "$window" "$branch" >/dev/null 2>&1
fi

cd "$path" || fail "cannot cd into $path"
exec "${SHELL:-/bin/zsh}" -l
