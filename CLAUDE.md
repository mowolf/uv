# Notes for Claude

## Git workflow

- When a change is done, commit it, push the working branch, and also push it to `main`
  (fast-forward, e.g. `git push origin HEAD:main`). No pull request needed. If `main` has moved on,
  merge `origin/main` into the branch first, then push.
