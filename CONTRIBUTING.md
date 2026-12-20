# Contributing

Before opening a pull request, run the self-test from the repository root and
include the result in your pull request description.

```sh
bash plugin/skills/autopilot/scripts/selftest.sh
```

GitHub Actions may hold a fork pull request's workflow run for maintainer
approval. The repository's self-hosted CI jobs skip fork pull requests even
after workflow approval. Maintainers can run CI from a branch in this repository
after reviewing the changes.

See [SECURITY.md](SECURITY.md) to report a vulnerability privately.
