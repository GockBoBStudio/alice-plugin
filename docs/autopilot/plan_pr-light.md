# Plan: PR mode leaves full checks to the PR

Source: user direction (2026-12-17). With `review env: github-pr`, the work machine runs only tests for the change; the PR side (`check runs` CI or the gate) runs the full check. Running `check` locally before submit duplicates it.

## Rows
