# Docs

## How to use - PR review script

```bash
# inside your local clone of the GitHub repo
./pr-review.sh -r my-org/my-repo
# or rely on origin URL if it's the same repo
./pr-review.sh
# use a specific base (e.g., when the PR targets develop)
./pr-review.sh -b origin/develop
# non-interactive for a specific PR
./pr-review.sh -r my-org/my-repo -p 123
# keep your current branch untouched (uses worktree)
./pr-review.sh -r my-org/my-repo --worktree
```