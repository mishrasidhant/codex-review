# PR Review with Codex CLI

AI-powered pull request review tool using the Codex CLI.

## Setup

### 1. Install Codex CLI

**On macOS (Homebrew):**
```bash
brew install codex
```

**On other platforms:**
```bash
npm install -g @openai/codex
```

### 2. Authenticate Codex

```bash
codex login
```

This will open your browser to sign in with your ChatGPT account (Plus, Pro, Team, or Enterprise).

### 3. Install the PR Review Script

```bash
# Clone this repo
git clone <this-repo-url>
cd codex-review

# Create symlink (optional but recommended)
ln -s "$(pwd)/pr-review.sh" ~/.local/bin/pr-review
chmod +x ~/.local/bin/pr-review

# Make sure ~/.local/bin is in your PATH
echo 'export PATH="$HOME/.local/bin:$PATH"' >> ~/.bashrc
source ~/.bashrc
```

### 4. Optional - GitHub Token (for private repos)

```bash
export GITHUB_TOKEN="ghp_..."
```

## Usage

### Interactive Mode
```bash
# In any git repository with GitHub remote
pr-review

# Or specify the repository
pr-review -r my-org/my-repo
```

### Non-Interactive Mode
```bash
# Review a specific PR
pr-review -p 123

# With custom base branch
pr-review -p 123 -b origin/develop
```

### Options
- `-r org/repo` - GitHub repository (default: inferred from git remote)
- `-p NUMBER` - PR number for non-interactive mode
- `-b REF` - Base branch to compare against (default: origin/main)
- `-o DIR` - Output directory (default: pr-reviews)
- `-h` - Show help

## Output

The tool generates a markdown file with:
- PR metadata (title, URL, stats)
- **AI-powered code review** with insights on:
  - Summary of changes
  - Key modifications
  - Potential issues (bugs, security, performance)
  - Suggestions for improvements
  - Risk assessment
- List of changed files
- Full diff for reference

## Requirements

- `bash`
- `git`
- `codex` (Codex CLI, authenticated via `codex login`)
- `jq` (optional, for better JSON parsing of GitHub API responses)

## How It Works

1. Fetches PRs from your GitHub repository
2. Lets you interactively choose which PR to review (or specify with `-p`)
3. Generates a git diff between the PR and base branch
4. Sends the diff to Codex CLI for AI-powered code review
5. Generates a comprehensive markdown review document

## Notes

- Uses your local Codex CLI (no API keys needed!)
- Requires active ChatGPT subscription (Plus, Pro, Team, or Enterprise)
- Does not modify your working directory (no branch checkouts)
- Review documents include full diffs for easy reference
- Compatible with both public and private GitHub repositories
- Works completely offline for the git operations (only Codex call requires internet)