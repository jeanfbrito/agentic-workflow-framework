# Evidence manifest

Use one manifest for a delivery across scenarios, repositories or sessions. It links
each reported result to the exact source and conditions of its run.

```bash
python3 -I <skill>/scripts/evidence.py check <manifest.json> --json
```

| Exit | Status | Meaning |
| --- | --- | --- |
| 0 | `PASS` | The declared coverage and the identity checks pass. |
| 1 | `FAIL` | The schema, an identity, a result or an approval has a contradiction. |
| 2 | `UNVERIFIED` | A required scenario, log, artifact or inspection is missing. |

`FAIL` takes precedence over `UNVERIFIED`.

[evidence.schema.json](evidence.schema.json) has the fields and the allowed values:
`$defs.requirements` for the requirements file and `$defs.manifest` for the manifest.
Unknown fields fail. [The example](evidence.example.json) shows both in one wrapper,
which is not itself a manifest.

## 1. Requirements, before any evidence

Write the original request to a separate JSON file, outside the measured source paths.
Keep its SHA-256 on the card: the checker cannot detect a change of both the file and
the hash.

- One scenario for each claim and platform. A browser result does not prove a Desktop
  scenario, and a synthetic result does not prove an application or installed one.
- `source_paths` covers what the checks depend on: lock files, runner configuration,
  generated inputs, and ignored files by their explicit path. The checker cannot find a
  path that you leave out.
- Put no secret in the `environment` map. Use null for a variable that is absent.
- One permission entry for each of the seven actions, with its source. `not-requested` is
  not a prohibition. A closed PR does not cancel an authorized commit or push.

## 2. Run and record

1. Integrate the ready batch.
2. Measure the source identity with `repository_identity(root, base, source_paths)` and
   `runtime_identity()`. Import them from `evidence.py` by absolute path, with `importlib.util`
   under `python3 -I`.
3. Run the exact commands with the project's runner. The checker runs nothing.
4. Keep each log, and measure the identity again. If the source changed during the run,
   the evidence is not valid.
5. Write the manifest and run the checker.

An identity hash is the SHA-256 of
`json.dumps(value, sort_keys=True, separators=(',', ':'), ensure_ascii=True).encode()`.
`repository_sha256` is that hash of the complete `repository` object. An installed claim
needs an artifact whose `source_identity_sha256` is the same hash.

For a server that stays up, put its identity in the log. A reviewer checks that it runs
the recorded source.

## 3. Matrix, scope and conflicts

- Keep one row for each original scenario. When a run is not possible, use `UNVERIFIED`,
  null evidence and the reason. A failed installation is `UNVERIFIED`, not a product failure.
- To reduce the scope, keep the row as `EXCLUDED` with a reason, null evidence and the ID of
  an approved `scope-reduction` decision. That decision lists the scenario, and its source is
  a user instruction or an accepted proposal.
- Copy the original decisions, conflicts, owners and permissions without changes. For a new
  instruction, keep the old requirements file and write a revised one that cites the new source.
- An open conflict gives `UNVERIFIED`. To close it, set its status to `resolved` and its
  `decision` to the ID of an approved `conflict-resolution` decision. Its sources and owner stay.
- In the report, list each `UNVERIFIED` and each `EXCLUDED` row.

## Reuse

Reuse a result only when its full identity still matches: source with dirty and staged
content, command, runtime, environment, provenance and log. The same commit alone is not
enough. When one claim fails, repeat only that claim.

## Stacks

Each node of a stack needs its own manifest with a checker `PASS`:

- The worktree equals `repository.realpath`, and the full head equals `repository.commit`.
- Each `required_commands` entry equals the complete `command` of a scenario, and its row is
  `PASS`, not `EXCLUDED`.
- The row has the hash of the complete repository identity, and the runtime and the
  environment of the node.
- A packaged check has an artifact.

Never search a log or free text for a SHA. To bind the result to the final commit and to
external inputs, use [publication evidence](publication-evidence.md).

## Limits

A `PASS` does not prove that a command ran or that a log is from a real test. It approves
nothing: check the cited user message or policy before each action.
