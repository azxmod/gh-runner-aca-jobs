# Security policy

## Reporting a vulnerability

Please **don't open a public issue** for security problems. Report them privately through
[GitHub private vulnerability reporting](https://github.com/azxmod/gh-runner-aca-jobs/security/advisories/new)
(*Security → Report a vulnerability*). Include what's affected, how to reproduce it and the impact you see.
You'll get an answer as soon as a maintainer has looked at it; fixes are released as a new version and
noted in [CHANGELOG.md](CHANGELOG.md).

## Supported versions

Only the latest release gets fixes.

## Running the runners safely

How to deploy the runners securely (private repositories only, credential handling, managed identity
scope, image supply chain) is described in [docs/security.md](docs/security.md).
