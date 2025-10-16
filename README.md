# PR Review with Codex CLI

AI-powered pull request review tool using the Codex CLI.

---

## Setup

### 1. Clone this repository

```bash
git clone https://github.com/mishrasidhant/codex-review.git
cd codex-review
```

### 2. Install and authenticate Codex CLI

**Install Codex:**
```bash
# macOS (Homebrew)
brew install codex

# Or via npm
npm install -g @openai/codex
```

**Authenticate:**
```bash
codex login
```

This will open your browser to sign in with your ChatGPT account (requires ChatGPT Plus, Pro, Team, or Enterprise subscription).

### 3. (Optional but Recommended) Install jq

`jq` is required to use `GITHUB_TOKEN` features (PR titles, open PRs only, base branch auto-detection).

```bash
# macOS (Homebrew)
brew install jq

# Ubuntu/Debian
sudo apt-get install jq

# CentOS/RHEL
sudo yum install jq
```

### 4. Make the script available globally

```bash
# Make the script executable
chmod +x pr-review.sh

# Create a symlink in your local bin directory
mkdir -p ~/.local/bin
ln -s "$(pwd)/pr-review.sh" ~/.local/bin/pr-review

# Add ~/.local/bin to your PATH if not already there
echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.bashrc
source ~/.bashrc

# For zsh users:
echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.zshrc
source ~/.zshrc
```

### 5. (Optional) Set up GitHub Token

For enhanced functionality with private repositories (requires `jq` from step 3):

```bash
# Create a GitHub Personal Access Token at:
# https://github.com/settings/tokens
# Required scope: repo (for private repos) or public_repo (for public repos)

# Add to your shell profile (~/.bashrc or ~/.zshrc)
export GITHUB_TOKEN="ghp_your_token_here"
```

**With GITHUB_TOKEN, you get:**
- PR titles displayed in the selection menu
- Only open PRs listed (instead of all PRs)
- **Automatic detection of the correct base branch** (e.g., if PR targets `develop`, the diff will be against `develop`)

**Without a token:**
- No PR titles in the menu (shows "No title")
- Lists all PRs (not just open ones)
- **Defaults to `origin/main` as the base branch** (may not match the PR's actual target branch, must be specified with `-b` flag)

---

## Usage

### Run from within your repository

**IMPORTANT:** You must navigate to the repository you want to review before running the script!

```bash
# Navigate to your repository first
cd /path/to/your/repository

# Then run the script
pr-review
```

This will:
1. List all PRs in the repository (only open PRs if `GITHUB_TOKEN` is set)
2. Let you select which PR to review
3. Generate an AI-powered review document in your system's temp directory

**Review files are saved to:** `$TMPDIR/pr-reviews/{org-repo}/PR-{number}-{timestamp}.md`
- On macOS: typically `/var/folders/.../pr-reviews/{org-repo}/`
- On Linux: typically `/tmp/pr-reviews/{org-repo}/`
- Files are automatically organized by repository

### Non-interactive mode

```bash
# Navigate to your repository
cd /path/to/your/repository

# Review a specific PR
pr-review -p 123

# Use a different base branch
pr-review -p 123 -b origin/develop
```

### Command-line options

- `-p NUMBER` — PR number for non-interactive mode
- `-b REF` — Base branch to compare against (overrides auto-detection)
- `-o DIR` — Custom output directory (default: system temp directory organized by repo)
- `-h` — Show help

### Base Branch Selection

The script intelligently determines which branch to diff against:

1. **Explicit `-b` flag** (highest priority) — Use the branch you specify
2. **Auto-detect from PR** (requires `GITHUB_TOKEN`) — Uses the PR's target branch (e.g., `develop`, `staging`, `main`)
3. **Default to `origin/main`** — Fallback when no token is provided

**Examples:**
```bash
# Auto-detect base branch from PR (requires GITHUB_TOKEN)
pr-review -p 123

# Override and force comparison against develop
pr-review -p 123 -b origin/develop

# Without GITHUB_TOKEN, defaults to origin/main
unset GITHUB_TOKEN
pr-review -p 123  # Will compare against origin/main
```

---

## Customizing the AI Review Prompt

To customize what the AI reviews or how it formats the output, edit the `configure_codex_prompt()` function in `pr-review.sh` (lines 20-65).

This is clearly marked in the script with comments:

```bash
# ============================================================================
# CODEX PROMPT CONFIGURATION
# ============================================================================
# To customize the AI review format, modify the configure_codex_prompt()
# function below. This is where you can adjust sections, add new criteria,
# or change the tone of the review.
# ============================================================================
```

---

## What You Get

Each review document includes:

- **Summary** — Brief overview of changes
- **Key Changes** — Main modifications
- **Potential Issues** — Bugs, security concerns, performance problems
- **Suggestions** — Improvements and best practices
- **Risk Assessment** — Overall risk level and reasoning
- **Files Changed** — List of modified files
- **Full Diff** — Complete diff for reference

See `EXAMPLE_OUTPUT.md` for a sample review.

### Finding Your Reviews

Reviews are automatically saved to your system's temp directory and organized by repository:

```bash
# View all reviews for a specific repository
ls $TMPDIR/pr-reviews/org-repo/

# On macOS, you can also use:
open $TMPDIR/pr-reviews/org-repo/

# The script always prints the save location when complete
```

**Note:** Temp directories may be cleaned up by your system periodically. Save important reviews elsewhere if needed.

---

## Requirements

- `bash`
- `git`
- `codex` CLI (authenticated)
- `jq` (optional, but required if using `GITHUB_TOKEN`)

**About jq:**
- Install on macOS: `brew install jq`
- Install on Linux: `apt-get install jq` or `yum install jq`
- Without `jq`, the script will work but cannot use `GITHUB_TOKEN` features (PR titles, open PRs only, base branch detection)

---

## Troubleshooting

**"Cannot infer repo" or "Must be run inside a git repository"**
- Make sure you've navigated to the repository directory: `cd /path/to/your/repo`
- Verify the repository has a GitHub remote: `git remote -v`

**"Codex CLI may not be authenticated"**
- Run `codex login` to authenticate

**"No PRs found in repository"**
- Ensure you have an internet connection
- Verify the repository has PRs (open or closed)
- For private repos, set `GITHUB_TOKEN` to see PR titles and filter to open PRs only

**PR list shows no titles or "No title"**
- This is expected without `GITHUB_TOKEN` set
- The script will still work, but you won't see PR titles in the menu
- Set `GITHUB_TOKEN` for enhanced functionality

**Review is diffing against the wrong branch**
- Without `GITHUB_TOKEN`, the script defaults to `origin/main`
- Set `GITHUB_TOKEN` to auto-detect the PR's actual target branch
- Or use `-b origin/your-branch` to explicitly specify the base branch

**Have GITHUB_TOKEN set but not seeing PR titles or open PRs only**
- You need `jq` installed to parse GitHub API responses
- Install with: `brew install jq` (macOS) or `apt-get install jq` (Linux)
- Without `jq`, the `GITHUB_TOKEN` cannot be used

---

## License
Apache License - Version 2.0, January 2004
