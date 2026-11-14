#!/usr/bin/env python3
"""Run public config/save/console recipes through real loaders in every layout."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

CORE = Path(__file__).resolve().parent.parent
ENV = {k: v for k, v in os.environ.items() if not k.startswith(("GIT_", "STUDWORK_"))}
ENV.pop("TMPDIR", None)
BASE = Path(os.environ.get("GUARD_TEST_TMP") or CORE / ".cache")
BASE.mkdir(parents=True, exist_ok=True)
WORK = Path(tempfile.mkdtemp(prefix="studwork-dogfood-", dir=BASE)).resolve()
COUNT = 0


def run(label, args, root, env=None):
    global COUNT
    result = subprocess.run([str(a) for a in args], cwd=root, env={**ENV, **(env or {})},
                            text=True, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=180)
    (WORK / (label + ".log")).write_text(result.stdout)
    assert result.returncode == 0, f"{label}: exit {result.returncode}\n{result.stdout[-5000:]}"
    COUNT += 1
    print("PASS", label, flush=True)
    return result.stdout


try:
    for layout, core_dir, game_rel in [("core", ".", "examples/demo"),
                                       ("games-repo", "roblox-core", "games/demo"),
                                       ("single-game", "studwork", ".")]:
        root = WORK / layout
        core = root if core_dir == "." else root / core_dir
        run(layout + "-snapshot", ["rsync", "-a", "--exclude=/.git", "--exclude=/.cache",
                                   "--exclude=/build", "--exclude=/.worktrees", "--exclude=/.env",
                                   "--exclude=/games", str(CORE) + "/", core], CORE)
        if layout == "single-game":
            shutil.copy2(core / "templates/single-game/studwork.json", root / "studwork.json")
        env = {"STUDWORK_PROJECT_ROOT": str(root)}
        if layout == "single-game":
            env["STUDWORK_NEW_PROJECT"] = "1"
        run(layout + "-generate", [core / "tools/new-game", "demo", "--modules", "Items,Inventory,Admin",
                                   "--no-design-doc", *(["--into", "examples"] if layout == "core" else [])], root, env)
        game = root / game_rel
        config = game / "src/shared/Config/init.luau"
        text = config.read_text().replace('\tclient = {', """	itemRenames = { old_pebble = "pebble" },
	client = {
		hud = { toasts = {
			position = UDim2.new(0.5, 0, 1, -16),
			anchorPoint = Vector2.new(0.5, 1),
			width = UDim.new(0, 300),
			maxVisible = 2,
		} },""")
        config.write_text(text)
        # Run verbatim public recipes; documentation drift is an executable failure.
        docs = (CORE / "docs/framework/testing.md").read_text()
        for recipe, name in [("item-renames", "ItemRenames"), ("console-roles", "ConsoleRoles")]:
            body = docs.split("<!-- recipe: " + recipe + " -->", 1)[1].split("```lua\n", 1)[1].split("```", 1)[0]
            (game / ("src/server/" + name + ".spec.luau")).write_text(body)
        scaffold = game / "src/server/GameModule.spec.luau"
        with scaffold.open("a") as out:
            out.write('''
describe("scaffold config projection", function()
    it("passes itemRenames to its real boot helper", function()
        local Inventory = require(ReplicatedStorage.Modules.Inventory.module)
        local h = boot()
        local p = h:addPlayer({ userId = 90, data = {
            _framework = { schemaVersion = 2, _owners = {} }, _versions = { inventory = 1 },
            inventory = { inventory = { copy = { uid = "copy", itemId = "old_pebble", acquiredAt = 1 } } },
        } })
        expect(h:use(Inventory).get(p, "copy").itemId).toBe("pebble")
    end)
end)
''')
        # A real mapped require, not constructors injected only into the spec's environment.
        (game / "src/shared/ToastConstructors.spec.luau").write_text("""local RS = game:GetService("ReplicatedStorage")
local Config = require(RS.Game.Config)
local ToastConfig = (require :: any)("packages/ui/ToastConfig.luau")
describe("documented toast constructors", function()
	it("validates actual GameConfig values in a required module", function()
		local c = ToastConfig.resolve(Config.client.hud.toasts)
		expect(typeof(c.position)).toBe("UDim2")
		expect(typeof(c.anchorPoint)).toBe("Vector2")
		expect(typeof(c.width)).toBe("UDim")
		expect(c.position.Y.Offset).toBe(-16)
		expect(ToastConfig.width(c, 600)).toBe(300)
		expect(function() ToastConfig.resolve({ width = { Scale = 0, Offset = 300 } }) end).toThrow("toasts")
	end)
end)
""")
        out = run(layout + "-mapped-config-harness-sim-no-tmp",
                  [core / "tools/test", game / "src"], root, env)
        assert "6 spec files, 12 tests passed, 0 failed" in out
        # Offline analysis uses real cached definitions, never synthetic declarations or a fetch.
        cache = root / ".cache"
        cache.mkdir(exist_ok=True)
        for defs in (CORE / ".cache").glob("globalTypes-*.d.luau"):
            shutil.copy2(defs, cache / defs.name)
        run(layout + "-typecheck-offline", [core / "tools/typecheck", str(game), "--offline"], root, env)
    print(f"test-dogfood: {COUNT} checks passed")
except BaseException:
    print(f"test-dogfood: FAILED (kept: {WORK})", flush=True)
    raise
else:
    shutil.rmtree(WORK)
