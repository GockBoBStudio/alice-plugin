---
name: migrate-callers-then-delete-legacy-apis
description: When introducing an internal API with existing callers to migrate
---

# Migrate callers and delete legacy APIs

- Migrate all callers and delete the old API in the same row. Leave no compatibility layers, aliases or deprecation markers.
- Search for every caller. After migration search the repository again for old names and report the result.
- Update tests to assert the new contract. Delete tests protecting only old implementation details.
- Apply this during simplification or refactoring when no external users rely on compatibility and a single breaking change is acceptable.
- Exclude contracts, public schemas and other surfaces with dependent consumers. If out-of-area callers prevent a complete migration in one row, stop and report it.
