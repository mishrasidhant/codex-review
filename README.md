# Docs

## How to use - PR review script

1. Clone repo
2. Setup symlink for script in your local bin directory
3. Make sure your ~/.local/bin is appended to your path



```bash
# Help menu
pr-review -h
# inside your local clone of the GitHub repo
pr-review -r my-org/my-repo
# or rely on origin URL if it's the same repo
pr-review
# use a specific base (e.g., when the PR targets develop)
pr-review -b origin/develop
# non-interactive for a specific PR
pr-review -r my-org/my-repo -p 123
# keep your current branch untouched (uses worktree)
pr-review -r my-org/my-repo --worktree
```