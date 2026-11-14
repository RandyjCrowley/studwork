# Numeric-only leaderboard source fixtures

These are the real previous-release leaderboard implementation from commit `5f9ae29`, used
through the public `submit` API, not a hand-written numeric producer.

- `LegacyMerge.luau` and `LegacyPeriod.luau` are byte-identical copies.
- `LegacyServer.luau` preserves every executable old-server statement except redirecting its
  two local dependencies to those copies. Because fixtures are not Rojo-mapped, their dynamic
  `require` calls use the existing harness node loader; the two dependencies' exact exported
  type shapes are copied to local `LegacyRow` / `LegacyInfo` aliases. Only those static type
  references are renamed. The file remains strict and runs in the normal suite/hooks.
- The source copies' final newlines are retained. No production module loads these files.

The regression suites interleave the real old public submission at storage boundaries of the
new server and its refresh-only repair worker. Their old-only control executes the same old
atomic numeric path on both sides. These in-flight-write models do not assert that concurrent
profile ownership for one user is generally allowed.
