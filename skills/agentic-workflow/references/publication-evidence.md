# Evidence for the final commit

`scripts/publication.py` binds an [evidence manifest](evidence.md) to the final commit and to
the external inputs of its run. It reads local Git state only. It runs no recorded command and
contacts no remote.

Write the requirements before the run:

```json
{
  "version": 1,
  "node": {
    "root": "/absolute/worktree",
    "branch": "refs/heads/feature",
    "base": "FULL_BASE_COMMIT",
    "head": "FULL_FINAL_COMMIT",
    "source_paths": ["path/to/tested/scope"]
  },
  "dependencies": [
    {
      "id": "framework-runner",
      "root": "/absolute/framework/worktree",
      "base": "FULL_DEPENDENCY_BASE_COMMIT",
      "source_paths": ["skills/agentic-workflow"]
    }
  ]
}
```

- `source_paths` covers the claim. For a stack, include all tracked inputs that the stack
  checker requires.
- `dependencies` names each other Git repository that the command uses: checker, schema,
  runners, configuration, libraries. An empty list says that there is none. The checker cannot
  find one that you leave out, and it does not inspect package registries.

## Capture, run, seal

1. Create the final commit, when the user authorized it.
2. Capture the state, and keep the hash of the snapshot on the card:

   ```bash
   python3 -I <skill>/scripts/publication.py capture requirements.json > before.json
   shasum -a 256 before.json
   ```

3. Run the exact test command with the project's runner.
4. Write the evidence manifest with the same node identity and source paths.
5. Seal and check:

   ```bash
   python3 -I <skill>/scripts/publication.py seal before.json evidence.json \
     --snapshot-sha256 <PRESERVED_HASH> > publication.json
   python3 -I <skill>/scripts/publication.py check publication.json
   ```

Exit 0 is PASS, 1 is FAIL and 2 is UNVERIFIED. The output of a failed seal is not a record.
Keep the records and logs outside the source paths. Each node of a stack has its own snapshot,
manifest and record. Its optional `publication` field holds the absolute path of the record.

A changed commit, dependency, snapshot or manifest breaks the binding. A new commit needs new
evidence. If the tests ran without a snapshot, report that gap and do not make a snapshot later.

For the split-pr-stack integration test, set `EVIDENCE_FRAMEWORK_ROOT` to the skill folder under
test, not to the repository root. Record the variable in the scenario, and the framework as a
dependency.

## Limits

The record is an integrity check, not a signature. It does not prove that a log is from the
recorded run. After an authorized push, compare the remote ref with the checked commit: a local
PASS does not prove delivery or CI.
