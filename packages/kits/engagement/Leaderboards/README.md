# Leaderboards (engagement kit, v1.7.0 module)

All-time boards (`ctx.data.ordered`) and daily or weekly boards (`ctx.data.sortedMap`), a top N shared by every server, the player's own rank, and `UI.Leaderboard`.

Layout (one folder per module, module-api.md §1): `module.luau` (the definition: config schema and
defaults, save section, strings), `server/` (server part), `client/` (rows from state), Rojo:
`ReplicatedStorage.Modules.Leaderboards`, `ServerScriptService.Modules.Leaderboards`.

Design and API: [docs/framework/kits/leaderboards.md](../../../../docs/framework/kits/leaderboards.md).

Files: `server/init.luau` (the part: stores, shared top N with the reader lease, writes, replication),
`server/Period.luau` and `server/Merge.luau` (pure rules), `client/init.luau` (api, screen registration),
`client/State.luau` (pure readers), `client/Views.luau` (React: the screen and the single board view).
Specs: `packages/kits/engagement/tests/Leaderboards*.spec.luau`, `client/State.spec.luau`,
`packages/ui/Leaderboard.spec.luau`.

## v1.9.0 precision/ties

Optional tieBreak="earliest" keeps server achievement time through saves/retries and drains
complete boundary ties; the default remains userId. UI format="centiseconds" reads hundredths.
All-time max means better by order (smaller on asc), not always larger. See
[module-api §25.2](../../../../docs/framework/module-api.md#252-leaderboards-and-complete-boundary-ties-added-in-190).

The live achievement clock is seconds, not centiseconds; equal recorded times use userId and
skew can reverse chronology. All-time writers enroll durable discovery membership before
canonical/index writes; bounded kit-owned sweeps repair even hidden users after a crash or a
late stale index completion, without new submit/login. Membership is not cleared on success.

`tieScanLimit` defaults to 1000 (100..10000). A cap or failed/inconsistent page keeps the last
complete cache rather than presenting an approximate tie subset. Equal untimed legacy values stay
untimed; equal independently timed max/sum values keep the earlier time and greatest revision
fence. Set chooses the whole pair by recorded revision, not by arrival order.

`server/Repair.luau` maintains a permanent append-only 16-digit radix directory (at most ten
edges per node, up to sixteen new nodes per member). Every enrollment edge is acknowledged before
canonical/index mutation. Enabled empty servers also sweep clean members, resuming node, user,
board and operation cursors across slices of at most 32 underlying attempts, including retries.
The directory grows with historical membership and healthy complete passes do ongoing reads;
there is no constant-time repair or fixed outage/churn convergence SLA.

### Numeric-only producer coexistence

A newly created all-time canonical board records `numeric[boardId] = "<mode>/<order>"`
for `max` and `sum`, atomically with its first pair. Both submit and background repair then
publish with an atomic numeric merge: max keeps the better value by order; sum keeps the
larger submitted cumulative total (it does not add totals). An acknowledged strictly better
numeric winner is folded into the current canonical pair as `{ v = winner }`, without inventing
a timestamp or revision. Equal numeric acknowledgements leave existing metadata unchanged;
a concurrent better canonical pair retains its whole achievement metadata. Permanent membership
recovers a crash between numeric acknowledgement and canonical fold, and a legacy write after
that fold, without another submit or login.

The marker is provenance, not permission for every index to override metadata. It is installed
only while the canonical board is absent, never retrofitted to an existing canonical pair. Rows
without a matching marker retain canonical authority over stale unversioned index values, as do
`set` boards and boards whose mode/order differs from the marker. Set continues to choose the
whole pair by revision; an unversioned numeric value cannot supply a revision. Numeric-only
writers must therefore be drained before enabling earliest **set**, or before adopting an
already-canonical unmarked board. There is no way to distinguish an old set completion from a
stale set index using its numeric value alone. The mixed-producer guarantee applies to fresh
canonical max/sum boards under a stable rule, including upgrading the numeric-only release;
it does not promise an atomic snapshot across the two stores or sum independent producers'
totals. Older canonical writers that do not preserve the marker must not run concurrently.
