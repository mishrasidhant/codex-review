#!/usr/bin/env bash
set -euo pipefail

# pr-review.sh — AI-powered PR review using Codex CLI
# Requirements: git, codex (logged in via 'codex login')
# Optional: GITHUB_TOKEN for private repos
#
# Usage:
#   pr-review              # Interactive mode
#   pr-review -p 123       # Review PR #123
#
# IMPORTANT: Run this script from within the repository you want to review!

SCRIPT_NAME="$(basename "$0")"
BASE_REF=""
PR_NUMBER=""
OUTPUT_DIR=""  # Will be set based on repo name

# Global arrays for PR discovery
declare -a PRS
declare -A PR_TITLES

# ============================================================================
# CODEX PROMPT CONFIGURATION
# ============================================================================
# To customize the AI review format, modify the configure_codex_prompt()
# function below. This is where you can adjust sections, add new criteria,
# or change the tone of the review.
# ============================================================================

configure_codex_prompt() {
  local repo_slug="$1"
  local pr_number="$2"
  local pr_title="$3"
  local files_count="$4"
  local lines_added="$5"
  local lines_removed="$6"
  local pr_body="$7"
  local files_changed="$8"
  local diff_output="$9"

  cat <<EOF
You are an expert code reviewer. Review this GitHub pull request and provide a comprehensive review in markdown format with these sections:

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
- Repository: ${repo_slug}
- PR #${pr_number}: ${pr_title}
- Files changed: ${files_count}
- Lines: +${lines_added} -${lines_removed}

${pr_body:+PR Description:
$pr_body

}Files changed:
${files_changed}

Full diff:
${diff_output}
EOF
}

# ============================================================================
# UTILITY FUNCTIONS
# ============================================================================

usage() {
  cat <<EOF
NAME
        $SCRIPT_NAME - AI-powered pull request review using Codex CLI

SYNOPSIS
        $SCRIPT_NAME [-b base_ref] [-o output_dir] [-p pr_number] [-h]

DESCRIPTION
        Generate comprehensive AI-powered code reviews for GitHub pull requests.
        Must be run from within the git repository you want to review.

OPTIONS
        -b base_ref
                Base branch to compare against. Defaults to auto-detection from
                PR target (requires GITHUB_TOKEN) or origin/main.

        -o output_dir
                Output directory for review files.
                Default: $TMPDIR/pr-reviews/{org-repo} (system temp directory)

        -p pr_number
                PR number for non-interactive review mode. Without this flag,
                the script will display an interactive menu to select a PR.

        -h      Display this help message and exit.

ENVIRONMENT
        GITHUB_TOKEN
                Optional personal access token for enhanced functionality:
                  - Fetches PR titles for selection menu
                  - Lists only open PRs (instead of all PRs)
                  - Auto-detects correct base branch from PR target

EXAMPLES
        Interactive mode (select from available PRs):
                cd /path/to/your/repo
                $SCRIPT_NAME

        Review specific PR non-interactively:
                $SCRIPT_NAME -p 123

        Override base branch:
                $SCRIPT_NAME -p 123 -b origin/develop

REQUIREMENTS
        - codex CLI (install and authenticate with 'codex login')
        - git repository with GitHub remote
        - Active ChatGPT Plus/Pro/Team/Enterprise subscription
        - jq (optional, required for GITHUB_TOKEN functionality)

EOF
}

die() { 
  echo "❌ Error: $*" >&2
  exit 1
}

require() { 
  command -v "$1" >/dev/null 2>&1 || die "missing dependency: $1"
}

# ============================================================================
# INITIALIZATION & VALIDATION
# ============================================================================

check_dependencies() {
  require git
  require codex
  
  # Check if codex is authenticated (simple check)
  if ! codex exec "test" --skip-git-repo-check --output-last-message /tmp/.codex-auth-test 2>/dev/null; then
    echo "⚠️  Warning: Codex CLI may not be authenticated. Run 'codex login' if you encounter issues." >&2
  fi
  rm -f /tmp/.codex-auth-test
}

check_git_repo() {
  if ! git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    die "Must be run inside a git repository"
  fi
}

infer_repo_slug() {
  local origin_url
  origin_url="$(git remote get-url origin 2>/dev/null || true)"
  
  if [[ -z "$origin_url" ]]; then
    die "Cannot infer repo. Make sure you're in a git repository with a GitHub remote."
  fi
  
  if [[ "$origin_url" =~ github\.com[:/]([^/]+)/([^/.]+)(\.git)?$ ]]; then
    echo "${BASH_REMATCH[1]}/${BASH_REMATCH[2]}"
  else
    die "Origin remote is not a GitHub URL: $origin_url"
  fi
}

setup_output_directory() {
  local repo_slug="$1"
  
  # If user specified output dir via -o flag, use it
  if [[ -n "$OUTPUT_DIR" ]]; then
    return
  fi
  
  # Use system temp directory (TMPDIR on macOS, /tmp on Linux)
  local temp_base="${TMPDIR:-/tmp}"
  # Remove trailing slash if present
  temp_base="${temp_base%/}"
  
  # Create directory path: /tmp/pr-reviews/org-repo
  local safe_repo_name
  safe_repo_name=$(echo "$repo_slug" | tr '/' '-')
  OUTPUT_DIR="${temp_base}/pr-reviews/${safe_repo_name}"
  
  # Create the directory if it doesn't exist
  mkdir -p "$OUTPUT_DIR" || die "Failed to create output directory: $OUTPUT_DIR"
}

setup_base_ref() {
  if [[ -z "$BASE_REF" ]]; then
    BASE_REF="origin/main"
  fi
  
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
}

# ============================================================================
# PR DISCOVERY & SELECTION
# ============================================================================

fetch_open_prs() {
  local repo_slug="$1"
  
  # Try GitHub API first if jq and token are available
  if command -v jq >/dev/null 2>&1 && [[ -n "${GITHUB_TOKEN:-}" ]]; then
    echo "🔍 Fetching open PRs..."
    local api_url="https://api.github.com/repos/${repo_slug}/pulls?state=open&per_page=100"
    local response
    response=$(curl -sS -H "Authorization: Bearer ${GITHUB_TOKEN}" "$api_url" 2>/dev/null || echo "[]")
    
    if [[ "$response" =~ ^\[.*\]$ ]]; then
      mapfile -t PRS < <(echo "$response" | jq -r '.[].number' | sort -n)
      while IFS=$'\t' read -r num title; do
        PR_TITLES["$num"]="$title"
      done < <(echo "$response" | jq -r '.[] | "\(.number)\t\(.title)"')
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
}

select_pr_interactively() {
  echo ""
  echo "📋 Available PRs:"
  for i in "${!PRS[@]}"; do
    local pr="${PRS[$i]}"
    local title="${PR_TITLES[$pr]:-No title}"
    printf "  %2d) PR #%-4s - %s\n" $((i+1)) "$pr" "$title"
  done
  echo ""
  
  while true; do
    read -rp "Select PR number (or index 1-${#PRS[@]}): " choice
    
    # Check if it's a valid PR number
    for pr in "${PRS[@]}"; do
      if [[ "$pr" == "$choice" ]]; then
        PR_NUMBER="$choice"
        return
      fi
    done
    
    # Check if it's a valid index
    if [[ "$choice" =~ ^[0-9]+$ ]] && [[ $choice -ge 1 ]] && [[ $choice -le ${#PRS[@]} ]]; then
      PR_NUMBER="${PRS[$((choice-1))]}"
      return
    fi
    
    echo "❌ Invalid selection. Try again."
  done
}

# ============================================================================
# PR ANALYSIS
# ============================================================================

fetch_pr_diff() {
  local pr_number="$1"
  local base_ref="$2"
  
  echo "🔄 Fetching PR #$pr_number..."
  local pr_ref="refs/pull/${pr_number}/head"
  git fetch origin "$pr_ref" -q 2>/dev/null || die "Failed to fetch PR #$pr_number. Does it exist?"
  
  echo "📊 Analyzing changes..."
  git diff "$base_ref"...FETCH_HEAD 2>/dev/null || die "Failed to generate diff"
}

get_files_changed() {
  local base_ref="$1"
  git diff --name-status "$base_ref"...FETCH_HEAD 2>/dev/null
}

count_lines() {
  local diff_output="$1"
  local pattern="$2"
  echo "$diff_output" | grep "$pattern" | wc -l | tr -d ' '
}

get_pr_metadata() {
  local repo_slug="$1"
  local pr_number="$2"
  declare -g PR_TITLE=""
  declare -g PR_BODY=""
  declare -g PR_BASE_REF=""
  declare -g PR_URL="https://github.com/${repo_slug}/pull/${pr_number}"
  
  if [[ -n "${GITHUB_TOKEN:-}" ]]; then
    local pr_data
    pr_data=$(curl -sS -H "Authorization: Bearer ${GITHUB_TOKEN}" \
      "https://api.github.com/repos/${repo_slug}/pulls/${pr_number}" 2>/dev/null || echo "{}")
    
    if command -v jq >/dev/null 2>&1; then
      PR_TITLE=$(echo "$pr_data" | jq -r '.title // "No title"')
      PR_BODY=$(echo "$pr_data" | jq -r '.body // "No description"')
      PR_BASE_REF=$(echo "$pr_data" | jq -r '.base.ref // ""')
    fi
  fi
}

# ============================================================================
# AI REVIEW GENERATION
# ============================================================================

generate_codex_review() {
  local review_prompt="$1"
  
  echo "🤖 Requesting AI review from Codex..."
  
  local temp_prompt_file
  local temp_output_file
  temp_prompt_file=$(mktemp)
  temp_output_file=$(mktemp)
  echo "$review_prompt" > "$temp_prompt_file"
  
  echo "   Running codex analysis (this may take a moment)..."
  
  local ai_review
  if codex exec - --skip-git-repo-check --output-last-message "$temp_output_file" < "$temp_prompt_file" >/dev/null 2>&1; then
    ai_review=$(cat "$temp_output_file")
  else
    echo "⚠️  Warning: Codex CLI execution failed. Check if you're logged in with 'codex login'" >&2
    ai_review="Error: Could not generate AI review. Make sure codex CLI is authenticated."
  fi
  
  rm -f "$temp_prompt_file" "$temp_output_file"
  
  # Check if we got a valid review
  if [[ -z "$ai_review" ]] || [[ "$ai_review" =~ ^Error: ]]; then
    echo "⚠️  Warning: AI review generation failed: ${ai_review:0:200}" >&2
  fi
  
  echo "$ai_review"
}

# ============================================================================
# OUTPUT GENERATION
# ============================================================================

save_review_document() {
  local repo_slug="$1"
  local pr_number="$2"
  local pr_title="$3"
  local pr_url="$4"
  local base_ref="$5"
  local files_count="$6"
  local lines_added="$7"
  local lines_removed="$8"
  local ai_review="$9"
  local files_changed="${10}"
  local diff_output="${11}"
  
  mkdir -p "$OUTPUT_DIR"
  local date_tag
  date_tag="$(date +"%Y-%m-%d_%H-%M-%S")"
  local review_file="${OUTPUT_DIR}/PR-${pr_number}-${date_tag}.md"
  
  echo "📝 Generating review document..."
  
  cat > "$review_file" << EOF
# PR Review: ${repo_slug} #${pr_number}

**${pr_title}**

- **PR URL**: ${pr_url}
- **Base Branch**: ${base_ref}
- **Review Generated**: $(date -u +"%Y-%m-%d %H:%M UTC")
- **Files Changed**: ${files_count}
- **Lines**: +${lines_added} / -${lines_removed}

---

## 🤖 AI Code Review

${ai_review}

---

## 📝 Files Changed

\`\`\`
${files_changed}
\`\`\`

---

## 🔍 Full Diff

<details>
<summary>Click to expand diff</summary>

\`\`\`diff
${diff_output}
\`\`\`

</details>

---

*Generated by pr-review.sh with Codex CLI*
EOF

  echo "$review_file"
}

offer_to_open_in_editor() {
  local review_file="$1"
  
  if [[ -n "${EDITOR:-}" ]]; then
    read -rp "Open in editor? [y/N] " open_editor
    if [[ "$open_editor" =~ ^[Yy]$ ]]; then
      "$EDITOR" "$review_file"
    fi
  fi
}

# ============================================================================
# MAIN FUNCTION
# ============================================================================

main() {
  # Parse command line arguments
  local user_specified_base=false
  while [[ $# -gt 0 ]]; do
    case "$1" in
      -b) BASE_REF="$2"; user_specified_base=true; shift 2;;
      -p) PR_NUMBER="$2"; shift 2;;
      -o) OUTPUT_DIR="$2"; shift 2;;
      -h|--help) usage; exit 0;;
      *) echo "Unknown arg: $1"; usage; exit 1;;
    esac
  done
  
  # Initialization
  check_dependencies
  check_git_repo
  local repo_slug
  repo_slug=$(infer_repo_slug)
  echo "📦 Repository: $repo_slug"
  
  # Setup output directory in system temp
  setup_output_directory "$repo_slug"
  echo "📁 Reviews will be saved to: $OUTPUT_DIR"
  
  # PR Discovery and Selection
  fetch_open_prs "$repo_slug"
  
  if [[ -z "$PR_NUMBER" ]]; then
    select_pr_interactively
  fi
  
  [[ "$PR_NUMBER" =~ ^[0-9]+$ ]] || die "PR number must be numeric"
  
  # Get PR metadata (including base branch) if token is available
  get_pr_metadata "$repo_slug" "$PR_NUMBER"
  
  # Determine base ref with priority:
  # 1. User-specified via -b flag (highest priority)
  # 2. Auto-detected from PR's target branch (requires GITHUB_TOKEN)
  # 3. Default to origin/main (fallback)
  if [[ "$user_specified_base" == false ]] && [[ -n "$PR_BASE_REF" ]]; then
    BASE_REF="origin/$PR_BASE_REF"
    echo "📌 Using PR target branch: $BASE_REF"
  fi
  
  setup_base_ref
  
  # Fetch and Analyze PR
  DIFF_OUTPUT=$(fetch_pr_diff "$PR_NUMBER" "$BASE_REF")
  FILES_CHANGED=$(get_files_changed "$BASE_REF")
  
  LINES_ADDED=$(count_lines "$DIFF_OUTPUT" '^+' | grep -v '^+++' | wc -l | tr -d ' ')
  LINES_REMOVED=$(count_lines "$DIFF_OUTPUT" '^-' | grep -v '^---' | wc -l | tr -d ' ')
  FILES_COUNT=$(echo "$FILES_CHANGED" | wc -l | tr -d ' ')
  
  # Generate AI Review
  REVIEW_PROMPT=$(configure_codex_prompt \
    "$repo_slug" \
    "$PR_NUMBER" \
    "$PR_TITLE" \
    "$FILES_COUNT" \
    "$LINES_ADDED" \
    "$LINES_REMOVED" \
    "$PR_BODY" \
    "$FILES_CHANGED" \
    "$DIFF_OUTPUT")
  
  AI_REVIEW=$(generate_codex_review "$REVIEW_PROMPT")
  
  # Save and Display Results
  REVIEW_FILE=$(save_review_document \
    "$repo_slug" \
    "$PR_NUMBER" \
    "$PR_TITLE" \
    "$PR_URL" \
    "$BASE_REF" \
    "$FILES_COUNT" \
    "$LINES_ADDED" \
    "$LINES_REMOVED" \
    "$AI_REVIEW" \
    "$FILES_CHANGED" \
    "$DIFF_OUTPUT")
  
  echo ""
  echo "✅ Review complete!"
  echo "📄 Review saved to: $REVIEW_FILE"
  echo ""
  
  offer_to_open_in_editor "$REVIEW_FILE"
}

# ============================================================================
# SCRIPT ENTRY POINT
# ============================================================================

main "$@"
