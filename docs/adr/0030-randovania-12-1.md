# 0030. Randovania 12.1.0: no cryptography override

- Status: Proposed
- Date: 2026-12-29
- Supersedes: [ADR 0010](0010-phase0-randovania-findings.md) decision 6 (override
  Randovania's `cryptography<49` pin). ADR 0010's other decisions stand.

## Context

ADR 0010 decision 6 overrode Randovania 12.0.0's `cryptography<49` pin with
`cryptography>=50`, because 48.x is affected by CVE-2026-69247, CVE-2026-69248
and CVE-2026-69249. A test was written to fail once Randovania allowed a fixed
release itself, so the override could go.

Randovania 12.1.0 (released 2026-12-01) requires `cryptography` with no upper
bound, and that test failed on Dependabot's update, as intended. It still pins
`open-dread-rando==2.21.0` in its `exporters` extra, the version already in use.

## Decision

1. **Update to Randovania 12.1.0**, with `open-dread-rando` staying at 2.21.0.
2. **Remove `override-dependencies`.** The project's own `cryptography>=50`
   requirement keeps the fixed releases.
3. **The test now guards the floor instead:** it fails if the installed
   `cryptography` is older than 50, or if Randovania pins it below 50 again, in
   which case decision 6 of ADR 0010 applies once more.

## Consequences

- One less `uv` override to maintain. `pip-audit` stays clean.
- Permalinks shared from Randovania 12.1 work. A permalink records a hash of
  each game's logic database, and 12.1 changed Dread's (new trick paths in
  Artaria and Cataris), so Randovania 12.0 refuses every Dread permalink made
  with 12.1: "Expected Metroid Dread database with hash 37, but found 235
  instead." The server has to keep up with the Randovania version people share
  permalinks from.
