# PR Review with Codex CLI

AI-powered pull request review tool using the Codex CLI.

---

## ⚠️ **IMPORTANT WARNING** ⚠️

**This script creates a `pr-reviews/` directory in your repository containing AI-generated review documents.**

**DO NOT COMMIT THE `pr-reviews/` FOLDER TO YOUR REPOSITORY!**

Add this line to your `.gitignore`:
```
pr-reviews/
```

---

## Setup

### 1. Clone this repository

```bash
git clone https://github.com/YOUR_USERNAME/codex-review.git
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

### 3. Make the script available globally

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

### 4. (Optional) Set up GitHub Token

For enhanced functionality (PR titles, better PR listing in interactive menu) with private repositories:

```bash
# Create a GitHub Personal Access Token at:
# https://github.com/settings/tokens
# Required scope: repo (for private repos) or public_repo (for public repos)

# Add to your shell profile (~/.bashrc or ~/.zshrc)
export GITHUB_TOKEN="ghp_your_token_here"
```

**Without a token:** The script will still work using git refs, but won't show PR titles in the selection menu and lists all PRs on the repo instead of open PRs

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
3. Generate an AI-powered review document in `pr-reviews/PR-{number}-{timestamp}.md`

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
- `-b REF` — Base branch to compare against (default: `origin/main`)
- `-o DIR` — Output directory (default: `pr-reviews`)
- `-h` — Show help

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

---

## Requirements

- `bash`
- `git`
- `codex` CLI (authenticated)
- `jq` (optional, for enhanced GitHub API parsing)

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

---

## License

MIT
