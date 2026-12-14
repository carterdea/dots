---
name: make-tests
description: Add tests for the change you're working on
user-invocable: true
---

# Make Tests

Add tests for the change you're working on.

## Steps

1. Identify the code under test
git diff --name-only

2. Pick 3-6 tests (happy path + edge + error/regression) and state each in one line before writing them.

3. Write tests following existing patterns (no excessive mocking).

4. Run the smallest relevant test command: the new test files or a name filter. Leave the full suite to the pre-push hook.

5. Summarize what's covered and what's not.
