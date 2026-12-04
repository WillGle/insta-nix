# Dependency update candidates

The experimental E01 workflow checks `nixpkgs`, `nixpkgs-unstable`,
`home-manager`, and `rofi-hub` weekly. It creates at most one candidate per
input and validates the lockfile and A01 before uploading a candidate artifact.
Manual dispatch can select one input and defaults to dry-run. No automatic
merge, deployment, tag, or production activation is included.

PR creation is disabled unless the owner sets the repository variable
`DEPENDENCY_PR_ENABLED` to `true` and provides `DEPENDENCY_PR_TOKEN`. Use a
repository-scoped GitHub App installation token or equivalent credential with
only contents and pull-request write permissions. A GitHub-provided
`GITHUB_TOKEN` can suppress workflows triggered by its own push or PR, so do
not assume it satisfies the PR-validation requirement. The owner must confirm
that the chosen token actually triggers the normal pull-request validation and
that required checks are configured before enabling automatic PRs. Do not put
the token in the repository or workflow logs.

The workflow refuses to overwrite an existing candidate branch or open PR and
stops if main advances during validation. Remove or resolve stale candidates
manually after review; a branch left by a failed PR creation is not deleted
automatically. A failed update, validation, permission check, or push stops the
candidate. Artifacts and logs are evidence for the exact run, not approval to
merge.

For urgent security work, run the workflow manually with one input selected.
Leave dry-run enabled to inspect the artifact; only disable it when PR creation
has been explicitly enabled and authorized. This workflow is not yet fully
validated; no actual PR or hosted workflow run has been demonstrated.
