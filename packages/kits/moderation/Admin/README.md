# Admin (moderation kit, v1.0.0 module)

Staff roles with ranks and permissions (`ServerConfig.Admin` users and group rules through
`GroupService:GetRolesInGroupAsync`), per-staff limits, and the staff panel the other moderation
modules register into. Depends on nothing; optional Economy (the grant action) and TextFilter
(free panel text).

Layout (one folder per module, module-api.md §1): `module.luau` (the definition: config schema and
defaults, strings, exported types), `server/` (server part), `client/` (tiny: `isStaff`,
`permissions`, `role`, `panel`), `net.blink` (RemoteScope `STUDWORK_ADMIN`). Rojo:
`ReplicatedStorage.Modules.Admin`, `ServerScriptService.Modules.Admin`.

Design and API: [docs/framework/kits/moderation.md](../../../../docs/framework/kits/moderation.md#admin).

Two surfaces: the API (`ctx.deps[Admin]`, `StudWork.use(Admin)`: `can`, `allow`, the rank calls,
`limitsOf`, ...) and the extensions (`ctx.depsExt[Admin]`, from a module's `init`: `registerAction`,
`registerTab`, `onStaffMove`, ...); the kit page lists which is which.

Files: `server/init.luau` (the part: roles, `can`/`allow`/`rankOfUserId`/`rankOfChecked`/`limitsOf`,
extensions, the `run`/`fetch`/`panelOpen` actions, built-in actions, replication, panel delivery, console),
`server/Check.luau` (config, ActionDef and TabDef checks), `server/Panel/init.luau` (the React
panel, cloned into staff PlayerGuis only) and `server/Panel/State.luau` (its pure view state),
`client/init.luau`. Specs: `packages/kits/moderation/tests/Admin*.spec.luau`.

## v1.9.0 generic console policy

Admin consumes ctx.console.setAuthorizer and adds framework.console permission (owner/admin
by default). Framework code never names this module. Its flag off restores the legacy rule;
unresolved roles while on fail closed. See
[module-api §25.6](../../../../docs/framework/module-api.md#256-generic-console-authorization-added-in-190).

The outer hook delegates `admin`, `moderation` and `reports` commands with nil, preserving their
real fine-grained handlers. Ordinary commands, including module-owned economy grants, require
cached `can(player, "framework.console")`; `isStaff` is not authority and no lookup occurs in the
callback. `ctx.framework.isAdmin(player)` exposes the same broad policy to custom modules.

**Broad console authority is not action parity:** an allowed console handler may bypass panel
`grant.max`, currency restrictions, action counters and audit sinks. The policy uses `can`, not
`allow`, and does not promise those limits or audit behavior. Register only one authorizer.
