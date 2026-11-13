# moderation kit

Built-in StudWork modules for keeping a game safe, one folder per module (module-api.md §1). Each
folder is `<Module>/module.luau` (the definition), `server/` (server part), and optionally
`client/`, `shared/` and `net.blink`. Rojo maps every module folder the same way
(`tools/sync-projects` writes the entries of every project):
`ReplicatedStorage.Modules.<Module>.{module,client,shared}`, `ServerScriptService.Modules.<Module>`.

A game lists a module by its definition:
`require(ReplicatedStorage:WaitForChild("Modules"):WaitForChild("<Module>"):WaitForChild("module"))`.

| Module | Folder | What |
|---|---|---|
| Admin | `Admin/` | staff roles and permissions (users, groups), the staff panel; the base the other two register into |
| Moderation | `Moderation/` | bans (`BanAsync`, retried while Roblox is down), kicks, mutes, warnings, offence ladders, the audit log |
| Reports | `Reports/` | players report players (rate-limited, reporters kept private); the staff queue |

Admin depends on nothing; Moderation and Reports list it as optional and each works alone.

Docs: [docs/framework/kits/moderation.md](../../../docs/framework/kits/moderation.md).

Kit-level specs and the engine fakes they use (`Fakes.luau`: Players bans, GroupService,
TextChatService) (Lune, not synced by Rojo): `tests/`.
