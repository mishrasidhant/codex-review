#!/usr/bin/env bash
set -euo pipefail

# pr-review.sh — Interactive PR fetch + diff + review file generator
# Requirements: git, bash, (optional) curl for PR titles, $EDITOR (optional)
# Repo sources:
#   -r org/repo            # preferred
#   GITHUB_REPO=org/repo   # env fallback
#
# Auth:
#   Public repos need no auth. For private repos (or titles), set:
#   export GITHUB_TOKEN=ghp_xxx

SCRIPT_NAME="$(basename "$0")"
REPO_SLUG="${GITHUB_REPO:-}"
BASE_REF=""
PR_NUMBER=""
OUTPUT_DIR="pr-reviews"
WORKTREE_MODE="false"

usage() {
  cat <<EOF
Usage: $SCRIPT_NAME [-r org/repo] [-b base_ref] [-p pr_number] [-o out_dir] [--worktree]
Options:
  -r  GitHub repo slug (org/repo). Or set env GITHUB_REPO.
  -b  Base ref to diff against (default: origin/HEAD's target, e.g. origin/main)
  -p  Non-interactive: PR number to checkout
  -o  Output directory for review files (default: pr-reviews)
  --worktree  Use a temporary git worktree instead of switching your current branch
  -h  Show help

Examples:
  $SCRIPT_NAME -r my-org/my-repo
  GITHUB_REPO=my-org/my-repo $SCRIPT_NAME -b origin/main
  $SCRIPT_NAME -r my/repo -p 123 --worktree
EOF
}

die() { echo "error: $*" >&2; exit 1; }
require() { command -v "$1" >/dev/null 2>&1 || die "missing dependency: $1"; }

# Parse args
while [[ $# -gt 0 ]]; do
  case "$1" in
    -r) REPO_SLUG="$2"; shift 2;;
    -b) BASE_REF="$2"; shift 2;;
    -p) PR_NUMBER="$2"; shift 2;;
    -o) OUTPUT_DIR="$2"; shift 2;;
    --worktree) WORKTREE_MODE="true"; shift;;
    -h|--help) usage; exit 0;;
    *) echo "unknown arg: $1"; usage; exit 1;;
  esac
done

require git

# Ensure we're inside a git repo
if ! git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  die "run inside a git repo (with 'origin' pointing to the GitHub repo) or clone it first."
fi

# Determine repo slug if not provided
if [[ -z "$REPO_SLUG" ]]; then
  # Try to infer from origin URL
  ORIGIN_URL="$(git remote get-url origin 2>/dev/null || true)"
  if [[ -z "$ORIGIN_URL" ]]; then
    die "cannot infer repo slug (no -r and no origin). Set -r org/repo or GITHUB_REPO."
  fi
  # Handle git@github.com:org/repo.git or https://github.com/org/repo.git
  if [[ "$ORIGIN_URL" =~ github\.com[:/]+([^/]+)/([^/.]+)(\.git)?$ ]]; then
    REPO_SLUG="${BASH_REMATCH[1]}/${BASH_REMATCH[2]}"
  else
    die "origin is not a GitHub URL; specify -r org/repo."
  fi
fi

# Ensure origin remote points to the right repo (warn only)
if git remote get-url origin >/dev/null 2>&1; then
  ORIGIN_URL="$(git remote get-url origin)"
  if [[ ! "$ORIGIN_URL" =~ $REPO_SLUG ]]; then
    echo "warning: origin URL ($ORIGIN_URL) doesn't match -r $REPO_SLUG. Proceeding anyway..." >&2
  fi
fi

# Compute default base if not provided
if [[ -z "$BASE_REF" ]]; then
  # Figure out origin/HEAD target (e.g., refs/remotes/origin/main)
  DEFAULT_REMOTE_HEAD="$(git symbolic-ref -q --short refs/remotes/origin/HEAD || true)"
  if [[ -n "$DEFAULT_REMOTE_HEAD" ]]; then
    BASE_REF="$DEFAULT_REMOTE_HEAD"
  else
    BASE_REF="origin/main"
  fi
fi

# Fetch PR refs and discover open PRs
echo "⟲ Fetching PR refs from origin..."
git fetch origin '+refs/pull/*/head:refs/remotes/origin/pr/*' -q || true

# Discover open PR numbers
declare -A PR_TITLES
if [[ -n "${GITHUB_TOKEN:-}" ]] && command -v curl >/dev/null 2>&1; then
  # Use GitHub API to get only open PRs (up to 100)
  echo "⟲ Fetching open PRs via GitHub API..."
  API_URL="https://api.github.com/repos/${REPO_SLUG}/pulls?state=open&per_page=100"
  TITLES_JSON="$(curl -sS -H "Authorization: Bearer ${GITHUB_TOKEN}" -H "Accept: application/vnd.github+json" "$API_URL" 2>/dev/null || true)"
  
  # Check if API call was successful (not an error response)
  if [[ "$TITLES_JSON" =~ ^\[.*\]$ ]] && ! [[ "$TITLES_JSON" =~ "Bad credentials"|"Not Found"|"message" ]]; then
    # Extract PR numbers and titles from API response
    if command -v jq >/dev/null 2>&1; then
      # Use jq if available (more reliable)
      mapfile -t PRS < <(printf "%s\n" "$TITLES_JSON" | jq -r '.[].number' | sort -n)
      while IFS=$'\t' read -r num title; do
        PR_TITLES["$num"]="$title"
      done < <(printf "%s\n" "$TITLES_JSON" | jq -r '.[] | "\(.number)\t\(.title)"')
    else
      # Fallback: simpler awk approach
      mapfile -t PRS < <(printf "%s\n" "$TITLES_JSON" \
          | awk -F'"' '/"number":/ {print $4}' \
          | sort -n | uniq)
      
      # Extract titles with simpler parsing
      while IFS= read -r line; do
        if [[ "$line" =~ \"number\":[[:space:]]*([0-9]+) ]]; then
          num="${BASH_REMATCH[1]}"
        elif [[ "$line" =~ \"title\":[[:space:]]*\"([^\"]+)\" ]]; then
          title="${BASH_REMATCH[1]}"
          PR_TITLES["$num"]="$title"
        fi
      done < <(printf "%s\n" "$TITLES_JSON")
    fi
  else
    # API failed, fall back to git discovery
    echo "   API call failed, falling back to git discovery..."
    mapfile -t PRS < <(git ls-remote --quiet origin 'refs/pull/*/head' | sed -E 's#.+\trefs/pull/([0-9]+)/head#\1#' | sort -n | uniq)
  fi
else
  # Fallback: discover all PRs with git (no API)
  echo "⟲ Discovering PRs via git (no API token available)..."
  echo "   Note: To see only open PRs, set GITHUB_TOKEN environment variable"
  mapfile -t PRS < <(git ls-remote --quiet origin 'refs/pull/*/head' | sed -E 's#.+\trefs/pull/([0-9]+)/head#\1#' | sort -n | uniq)
fi

if [[ ${#PRS[@]} -eq 0 ]]; then
  die "no PR refs found. Repo private? Ensure you have access. For open PRs only, set GITHUB_TOKEN."
fi

# Show count of discovered PRs
if [[ -n "${GITHUB_TOKEN:-}" ]] && command -v curl >/dev/null 2>&1; then
  echo "   Found ${#PRS[@]} open PRs"
else
  echo "   Found ${#PRS[@]} PRs (all statuses - set GITHUB_TOKEN for open PRs only)"
fi

choose_pr_interactive() {
  echo >&2
  echo "Open PRs for $REPO_SLUG:" >&2
  i=1
  declare -A INDEX_TO_PR
  for pr in "${PRS[@]}"; do
    title="${PR_TITLES[$pr]:-}"
    if [[ -n "$title" ]]; then
      printf "  [%2d] #%s — %s\n" "$i" "$pr" "$title" >&2
    else
      printf "  [%2d] #%s\n" "$i" "$pr" >&2
    fi
    INDEX_TO_PR["$i"]="$pr"
    ((i++))
  done
  echo >&2
  while true; do
    read -rp "Select a PR by index or type a PR number: " choice
    if [[ "$choice" =~ ^[0-9]+$ ]]; then
      # First check if it's an actual PR number
      for p in "${PRS[@]}"; do
        if [[ "$p" == "$choice" ]]; then
          printf "%s" "$choice"
          return 0
        fi
      done
      # Then check if it's an index
      if [[ -n "${INDEX_TO_PR[$choice]:-}" ]]; then
        printf "%s" "${INDEX_TO_PR[$choice]}"
        return 0
      fi
    fi
    echo "Invalid selection. Try again." >&2
  done
}

if [[ -z "$PR_NUMBER" ]]; then
  PR_NUMBER="$(choose_pr_interactive)"
fi

[[ "$PR_NUMBER" =~ ^[0-9]+$ ]] || die "PR number must be numeric."

PR_BRANCH="pr-${PR_NUMBER}"
REMOTE_PR_REF="refs/pull/${PR_NUMBER}/head"

echo "⟲ Fetching PR #$PR_NUMBER → $PR_BRANCH"
git fetch origin "${REMOTE_PR_REF}:${PR_BRANCH}" -q

# Prepare workspace (either switch branch or create worktree)
WORK_DIR="$(pwd)"
TEMP_WORKTREE_DIR=""
if [[ "$WORKTREE_MODE" == "true" ]]; then
  TEMP_WORKTREE_DIR="$(mktemp -d -t pr-${PR_NUMBER}-XXXX)"
  echo "➕ Creating temporary worktree at ${TEMP_WORKTREE_DIR}"
  git worktree add --detach "$TEMP_WORKTREE_DIR" "$PR_BRANCH" >/dev/null
  cd "$TEMP_WORKTREE_DIR"
else
  # Save current ref to restore later
  CURRENT_REF="$(git rev-parse --abbrev-ref HEAD || echo HEAD)"
  echo "⎇ Checking out $PR_BRANCH (was on ${CURRENT_REF})"
  git switch -q "$PR_BRANCH"
fi

# Determine full base ref (ensure fetched)
echo "⟲ Ensuring base '$BASE_REF' is up to date..."
git fetch -q origin
if ! git rev-parse --verify "$BASE_REF" >/dev/null 2>&1; then
  die "Base ref '$BASE_REF' not found. Try -b origin/main"
fi

# Collect metadata
PR_SHA="$(git rev-parse --short HEAD)"
BASE_SHA="$(git rev-parse --short "$BASE_REF")"
DATE_TAG="$(date +"%Y-%m-%d_%H-%M-%S")"
mkdir -p "$WORK_DIR/$OUTPUT_DIR"

REVIEW_FILE="$WORK_DIR/$OUTPUT_DIR/PR-${PR_NUMBER}-${DATE_TAG}.md"

echo "📝 Generating review file: $REVIEW_FILE"

# Produce a zero-context diff (line-precise) and a regular diff for readability
DIFF_ZERO="$(git diff --unified=0 --no-color "$BASE_REF"...HEAD || true)"
DIFF_READABLE="$(git diff --no-color "$BASE_REF"...HEAD || true)"
FILES_CHANGED="$(git diff --name-only "$BASE_REF"...HEAD || true)"

# Optional: get PR title/body via API (token required)
PR_TITLE=""
PR_URL="https://github.com/${REPO_SLUG}/pull/${PR_NUMBER}"
if [[ -n "${GITHUB_TOKEN:-}" ]] && command -v curl >/dev/null 2>&1; then
  PR_JSON="$(curl -sS -H "Authorization: Bearer ${GITHUB_TOKEN}" -H "Accept: application/vnd.github+json" "https://api.github.com/repos/${REPO_SLUG}/pulls/${PR_NUMBER}" || true)"
  PR_TITLE="$(printf "%s" "$PR_JSON" | awk -F'"' '/"title":/ {print $4; exit}')"
fi

# Render markdown
{
cat <<HDR
# Review Template — ${REPO_SLUG} PR #${PR_NUMBER} ${PR_TITLE:+— $PR_TITLE}

- **PR URL:** $PR_URL
- **Base:** \`$BASE_REF\` ($BASE_SHA)
- **Head:** \`$PR_BRANCH\` ($PR_SHA)
- **Generated:** $(date -u +"%Y-%m-%d %H:%M UTC")

---

## 1) Summary
> _Write a 2–4 sentence summary of the change set and its intent._

## 2) Risk Assessment
- Overall Risk: [ ] Low  [ ] Medium  [ ] High
- Notes: _Edge cases, migrations, perf hotspots, breaking changes._

## 3) Checklist for the Author
- [ ] Unit tests updated/added
- [ ] Docs/CHANGELOG updated
- [ ] Handles errors and edge cases
- [ ] Backward-compatible (public APIs, DB schemas)
- [ ] Security concerns addressed (input validation, secrets, perms)
- [ ] Performance considerations (N+1, allocations, IO)

---

## 4) Inline Comment Drafts (file:line → comment)

> Use these anchors (from the zero-context diff) to leave precise comments.

| File | Line | Severity | Comment |
|------|------|----------|---------|
HDR

# Parse zero-context diff to provide file:line anchors
# Lines beginning with @@ -L1,L2 +R1,R2 @@ hold hunk ranges; for comments we want R1..R1+R2-1
current_file=""
while IFS= read -r line; do
  if [[ "$line" =~ ^\+\+\+\  ]]; then
    # +++ b/path
    current_file="$(sed -E 's#^\+\+\+\ b/##' <<< "$line")"
  elif [[ "$line" =~ ^@@\  ]]; then
    # extract right-hand (new) range
    # format: @@ -l,s +r,s @@
    rng="$(sed -E 's/^@@ -[0-9]+(,[0-9]+)? \+([0-9]+)(,[0-9]+)? @@.*/\2 \3/' <<< "$line")"
    rstart="$(awk '{print $1}' <<< "$rng")"
    rcount="$(awk '{print $2}' <<< "$rng" | sed 's/,//g')"
    if [[ -z "$rcount" ]]; then rcount=1; else rcount="${rcount#,}"; fi
    # add a placeholder row for the start line of hunk
    if [[ -n "$current_file" ]]; then
      echo "| \`$current_file\` | $rstart |  |  |"
    fi
  fi
done <<< "$DIFF_ZERO"

cat <<'FILES'
---

## 5) Files Changed

FILES

if [[ -n "$FILES_CHANGED" ]]; then
  while IFS= read -r f; do
    echo "- \`$f\`"
  done <<< "$FILES_CHANGED"
else
  echo "_No file changes detected (unexpected)._"
fi

cat <<'DR'
---

## 6) Diff (Readable)

```diff
DR
printf "%s\n" "$DIFF_READABLE"
cat <<'DR2'
> Tip: Copy rows from the Inline Comment table above and fill in comments to paste into GitHub review.
DR2
} > "$REVIEW_FILE"

# Restore cwd and cleanup worktree if used

if [[ "$WORKTREE_MODE" == "true" ]]; then
    cd "$WORK_DIR"
    echo "🧹 Removing temporary worktree..."
    git worktree remove --force "$TEMP_WORKTREE_DIR" >/dev/null
else
    echo "⎇ Returning to previous branch..."
    git switch -q -
fi

printf "\n✅ Done. Review file ready:\n %s\n" "$REVIEW_FILE"

if [[ -n "${EDITOR:-}" ]]; then
  read -rp "Open in $EDITOR ($EDITOR)? [y/N] " ans
  if [[ "$ans" =~ ^[Yy]$ ]]; then
    "$EDITOR" "$REVIEW_FILE"
  fi
fi