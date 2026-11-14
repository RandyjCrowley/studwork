# Notifications (engagement kit, v1.7.0 module)

Experience notifications: Roblox's opt-in prompt at a good moment, templates in config, sends through Open Cloud (`ctx.openCloud`), a sharded due list for future sends.

Layout (one folder per module, module-api.md §1): `module.luau` (the definition: config schema and
defaults, save section, strings), `server/` (server part), `client/` (the prompt), `net.blink` (PromptOptIn, OptInShown, SetUtcOffset; generated `server/Net.luau` and `client/Net.luau`), Rojo:
`ReplicatedStorage.Modules.Notifications`, `ServerScriptService.Modules.Notifications`.

Design and API: [docs/framework/kits/notifications.md](../../../../docs/framework/kits/notifications.md).

Server files: `init.luau` (the part: API, actions, opt-in, join and leave), `Engine.luau` (sends, due list,
ledger, claims, retries, poll), and the pure rules `Templates`, `Ledger`, `Quiet`, `Sender`, `OptInRules`
(each with its spec in `../tests/NotificationsRules.spec.luau`). Client files: `init.luau` and `OptIn.luau`
(the seam over `ExperienceNotificationService`). Specs: `../tests/Notifications{Rules,Kit,Sim}.spec.luau`,
everything mocked (no Roblox call).

## v1.9.0 accepted-send safety

Pre-acquire separate operation tickets (12 nominal units for one row) before polling. Durable generation intents suppress
replay; after 2xx retry only acknowledgement/cleanup, never HTTP. A pre-POST crash can lose a
send; this is the intentional availability trade-off, not exactly-once delivery. Retire due
generations by matching atomic terminal updates, never remove a reusable key unconditionally.
Placeholder first-use messages are info lines, not warnings. See
[Notifications design](../../../../docs/framework/kits/notifications.md#v190-accepted-send-safety-design-contract-implementation-pending).

The final fresh clock check runs after intent reads/writes, reconciliation and secret initialization,
immediately before entering the warmed request wrapper. The original generation deadline is never
extended. Explicit 429/5xx responses permit retries only after durable classification; an unknown
transport result does not. Terminal markers expire after 60 seconds. Accepted completion retries
retain the original acceptance time and cannot enter the HTTP path. Each one-row poll reserves
seven independent tickets (2,2,1,2,1,2,2 units); the last five remain protected until POST.
