---
name: test-behavior-not-implementation
description: When writing, revising or deciding whether to keep tests
---

# Test observable behavior

- Assert what callers can observe through the interface, including return values, errors, readable state and external effects. Helpers, call order and intermediate data are implementation details.
- Consider two hypothetical changes for each test.
  - Break behavior with a wrong value, missing effect or duplicate effect. A passing test proves nothing here. Look for weak assertions, expectations computed by the code under test or checks of the test's own setup.
  - Change internals while preserving observable results. Failure indicates implementation coupling.
- Keep only tests that catch the first and tolerate the second. Fix or delete the rest.
- Provide concrete inputs through public interfaces and derive expectations from the row goal and acceptance criteria.
- Pair negative assertions with a case where the event occurs.
- Assert errors by the type or code callers branch on, independent of wording.
