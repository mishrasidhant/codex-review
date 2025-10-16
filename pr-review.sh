#!/usr/bin/env bash
set -euo pipefail

# pr-review.sh — AI-powered PR review using Codex CLI
# Requirements: git, codex (logged in via 'codex login')
# Optional: GITHUB_TOKEN for private repos
#
# Usage:
#   pr-review              # Interactive mode
#   pr-review -p 123       # Review PR #123
#   pr-review -r org/repo  # Specify repo

SCRIPT_NAME="$(basename "$0")"
REPO_SLUG="${GITHUB_REPO:-}"
BASE_REF=""
PR_NUMBER=""
OUTPUT_DIR="pr-reviews"

usage() {
  cat <<EOF
Usage: $SCRIPT_NAME [-r org/repo] [-b base_ref] [-p pr_number] [-o out_dir] [-h]

Options:
  -r  GitHub repo slug (org/repo). Default: infer from git remote origin
  -b  Base branch to diff against (default: origin/main)
  -p  PR number (non-interactive mode)
  -o  Output directory for review files (default: pr-reviews)
  -h  Show help

Requirements:
  - codex CLI must be installed and authenticated (run 'codex login' first)
  - Must be run inside a git repository

Environment:
  GITHUB_TOKEN  Optional, for fetching PR titles from private repos

Examples:
  $SCRIPT_NAME                    # Interactive: choose from open PRs
  $SCRIPT_NAME -p 123             # Review PR #123 non-interactively
  $SCRIPT_NAME -r my-org/my-repo  # Specify repo explicitly
EOF
}

die() { echo "❌ Error: $*" >&2; exit 1; }
require() { command -v "$1" >/dev/null 2>&1 || die "missing dependency: $1"; }

# Parse args
while [[ $# -gt 0 ]]; do
  case "$1" in
    -r) REPO_SLUG="$2"; shift 2;;
    -b) BASE_REF="$2"; shift 2;;
    -p) PR_NUMBER="$2"; shift 2;;
    -o) OUTPUT_DIR="$2"; shift 2;;
    -h|--help) usage; exit 0;;
    *) echo "Unknown arg: $1"; usage; exit 1;;
  esac
done

# Check dependencies
require git
require codex

# Check if codex is authenticated (simple check)
if ! codex exec "test" --skip-git-repo-check --output-last-message /tmp/.codex-auth-test 2>/dev/null; then
  echo "⚠️  Warning: Codex CLI may not be authenticated. Run 'codex login' if you encounter issues." >&2
fi
rm -f /tmp/.codex-auth-test

# Ensure we're in a git repo
if ! git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
  die "Must be run inside a git repository"
fi

# Infer repo slug from origin if not provided
if [[ -z "$REPO_SLUG" ]]; then
  ORIGIN_URL="$(git remote get-url origin 2>/dev/null || true)"
  if [[ -z "$ORIGIN_URL" ]]; then
    die "Cannot infer repo. Use -r org/repo or set GITHUB_REPO env var"
  fi
  if [[ "$ORIGIN_URL" =~ github\.com[:/]([^/]+)/([^/.]+)(\.git)?$ ]]; then
    REPO_SLUG="${BASH_REMATCH[1]}/${BASH_REMATCH[2]}"
  else
    die "Origin is not a GitHub URL. Use -r org/repo"
  fi
fi

# Set default base ref
if [[ -z "$BASE_REF" ]]; then
  BASE_REF="origin/main"
fi

echo "📦 Repository: $REPO_SLUG"
echo "🔄 Fetching latest from origin..."
git fetch origin -q

# Verify base ref exists
if ! git rev-parse --verify "$BASE_REF" >/dev/null 2>&1; then
  echo "⚠️  Base ref '$BASE_REF' not found, trying origin/master..."
  BASE_REF="origin/master"
  if ! git rev-parse --verify "$BASE_REF" >/dev/null 2>&1; then
    die "Cannot find base branch. Use -b to specify (e.g., -b origin/develop)"
  fi
fi

# Get open PRs using GitHub API
declare -a PRS
declare -A PR_TITLES

if command -v jq >/dev/null 2>&1 && [[ -n "${GITHUB_TOKEN:-}" ]]; then
  echo "🔍 Fetching open PRs..."
  API_URL="https://api.github.com/repos/${REPO_SLUG}/pulls?state=open&per_page=100"
  RESPONSE=$(curl -sS -H "Authorization: Bearer ${GITHUB_TOKEN}" "$API_URL" 2>/dev/null || echo "[]")
  
  if [[ "$RESPONSE" =~ ^\[.*\]$ ]]; then
    mapfile -t PRS < <(echo "$RESPONSE" | jq -r '.[].number' | sort -n)
    while IFS=$'\t' read -r num title; do
      PR_TITLES["$num"]="$title"
    done < <(echo "$RESPONSE" | jq -r '.[] | "\(.number)\t\(.title)"')
  fi
fi

# Fallback: discover PRs from git refs
set +u  # Temporarily disable strict mode for array checks
if [[ ${#PRS[@]} -eq 0 ]]; then
  echo "🔍 Discovering PRs from git refs..."
  mapfile -t PRS < <(git ls-remote origin 'refs/pull/*/head' 2>/dev/null | \
    sed -E 's#.+refs/pull/([0-9]+)/head#\1#' | sort -n | uniq)
fi

if [[ ${#PRS[@]} -eq 0 ]]; then
  die "No PRs found in repository"
fi

echo "Found ${#PRS[@]} PR(s)"
set -u  # Re-enable strict mode

# Interactive PR selection
if [[ -z "$PR_NUMBER" ]]; then
  echo ""
  echo "📋 Available PRs:"
  for i in "${!PRS[@]}"; do
    pr="${PRS[$i]}"
    title="${PR_TITLES[$pr]:-No title}"
    printf "  %2d) PR #%-4s - %s\n" $((i+1)) "$pr" "$title"
  done
  echo ""
  
  while true; do
    read -rp "Select PR number (or index 1-${#PRS[@]}): " choice
    
    # Check if it's a valid PR number
    for pr in "${PRS[@]}"; do
      if [[ "$pr" == "$choice" ]]; then
        PR_NUMBER="$choice"
        break 2
      fi
    done
    
    # Check if it's a valid index
    if [[ "$choice" =~ ^[0-9]+$ ]] && [[ $choice -ge 1 ]] && [[ $choice -le ${#PRS[@]} ]]; then
      PR_NUMBER="${PRS[$((choice-1))]}"
      break
    fi
    
    echo "❌ Invalid selection. Try again."
  done
fi

[[ "$PR_NUMBER" =~ ^[0-9]+$ ]] || die "PR number must be numeric"

# Fetch the specific PR
echo "🔄 Fetching PR #$PR_NUMBER..."
PR_REF="refs/pull/${PR_NUMBER}/head"
git fetch origin "$PR_REF" -q 2>/dev/null || die "Failed to fetch PR #$PR_NUMBER. Does it exist?"

# Get the diff without checking out
echo "📊 Analyzing changes..."
DIFF_OUTPUT=$(git diff "$BASE_REF"...FETCH_HEAD 2>/dev/null || die "Failed to generate diff")
FILES_CHANGED=$(git diff --name-status "$BASE_REF"...FETCH_HEAD 2>/dev/null)

# Count changes
LINES_ADDED=$(echo "$DIFF_OUTPUT" | grep '^+' | grep -v '^+++' | wc -l | tr -d ' ')
LINES_REMOVED=$(echo "$DIFF_OUTPUT" | grep '^-' | grep -v '^---' | wc -l | tr -d ' ')
FILES_COUNT=$(echo "$FILES_CHANGED" | wc -l | tr -d ' ')

# Get PR metadata from GitHub API
PR_TITLE=""
PR_BODY=""
PR_URL="https://github.com/${REPO_SLUG}/pull/${PR_NUMBER}"

if [[ -n "${GITHUB_TOKEN:-}" ]]; then
  PR_DATA=$(curl -sS -H "Authorization: Bearer ${GITHUB_TOKEN}" \
    "https://api.github.com/repos/${REPO_SLUG}/pulls/${PR_NUMBER}" 2>/dev/null || echo "{}")
  
  if command -v jq >/dev/null 2>&1; then
    PR_TITLE=$(echo "$PR_DATA" | jq -r '.title // "No title"')
    PR_BODY=$(echo "$PR_DATA" | jq -r '.body // "No description"')
  fi
fi

echo "🤖 Requesting AI review from Codex..."

# Prepare the prompt for Codex
REVIEW_PROMPT="You are an expert code reviewer. Review this GitHub pull request and provide a comprehensive review in markdown format with these sections:

## Summary
Brief overview of changes and purpose (2-3 sentences)

## Key Changes
- Main modifications made
- List the most important changes

## Potential Issues
- Bugs, security concerns, or code quality problems
- Performance issues
- Missing error handling
- Any red flags

## Suggestions
- Specific improvements or best practices to consider
- Code optimization opportunities
- Documentation needs

## Risk Assessment
- Overall risk level: Low/Medium/High
- Reasoning for the risk level
- Areas that need extra attention

---

PR Information:
- Repository: ${REPO_SLUG}
- PR #${PR_NUMBER}: ${PR_TITLE}
- Files changed: ${FILES_COUNT}
- Lines: +${LINES_ADDED} -${LINES_REMOVED}

${PR_BODY:+PR Description:
$PR_BODY

}Files changed:
${FILES_CHANGED}

Full diff:
${DIFF_OUTPUT}"

# Call Codex CLI
TEMP_PROMPT_FILE=$(mktemp)
TEMP_OUTPUT_FILE=$(mktemp)
echo "$REVIEW_PROMPT" > "$TEMP_PROMPT_FILE"

echo "   Running codex analysis (this may take a moment)..."

if codex exec - --skip-git-repo-check --output-last-message "$TEMP_OUTPUT_FILE" < "$TEMP_PROMPT_FILE" >/dev/null 2>&1; then
  AI_REVIEW=$(cat "$TEMP_OUTPUT_FILE")
else
  echo "⚠️  Warning: Codex CLI execution failed. Check if you're logged in with 'codex login'" >&2
  AI_REVIEW="Error: Could not generate AI review. Make sure codex CLI is authenticated."
fi

rm -f "$TEMP_PROMPT_FILE" "$TEMP_OUTPUT_FILE"

# Check if we got a valid review
if [[ -z "$AI_REVIEW" ]] || [[ "$AI_REVIEW" =~ ^Error: ]]; then
  echo "⚠️  Warning: AI review generation failed: ${AI_REVIEW:0:200}" >&2
fi

# Generate output file
mkdir -p "$OUTPUT_DIR"
DATE_TAG="$(date +"%Y-%m-%d_%H-%M-%S")"
REVIEW_FILE="${OUTPUT_DIR}/PR-${PR_NUMBER}-${DATE_TAG}.md"

echo "📝 Generating review document..."

cat > "$REVIEW_FILE" << EOF
# PR Review: ${REPO_SLUG} #${PR_NUMBER}

**${PR_TITLE}**

- **PR URL**: ${PR_URL}
- **Base Branch**: ${BASE_REF}
- **Review Generated**: $(date -u +"%Y-%m-%d %H:%M UTC")
- **Files Changed**: ${FILES_COUNT}
- **Lines**: +${LINES_ADDED} / -${LINES_REMOVED}

---

## 🤖 AI Code Review

${AI_REVIEW}

---

## 📝 Files Changed

\`\`\`
${FILES_CHANGED}
\`\`\`

---

## 🔍 Full Diff

<details>
<summary>Click to expand diff</summary>

\`\`\`diff
${DIFF_OUTPUT}
\`\`\`

</details>

---

*Generated by pr-review.sh with OpenAI Codex*
EOF

echo ""
echo "✅ Review complete!"
echo "📄 Review saved to: $REVIEW_FILE"
echo ""

# Offer to open in editor
if [[ -n "${EDITOR:-}" ]]; then
  read -rp "Open in editor? [y/N] " open_editor
  if [[ "$open_editor" =~ ^[Yy]$ ]]; then
    "$EDITOR" "$REVIEW_FILE"
  fi
fi
