#!/usr/bin/env python3
"""Run verbatim public recipes with default config, hooks and offline gates in every layout."""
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
        # Default generation is deliberate: retain economy/companions item namespaces.
        run(layout + "-generate", [core / "tools/new-game", "demo",
                                   "--no-design-doc", *(["--into", "examples"] if layout == "core" else [])], root, env)
        game = root / game_rel
        config = game / "src/shared/Config/init.luau"
        text = config.read_text().replace('	client = {', '	itemRenames = { old_pebble = "pebble" },\n	client = {')
        text = text.replace('hud = { widgets = { ["Game.nextGoal"] = false } }', '''hud = {
            widgets = { ["Game.nextGoal"] = false },
            toasts = {
                position = UDim2.new(0.5, 0, 1, -16),
                anchorPoint = Vector2.new(0.5, 1),
                width = UDim.new(0, 300),
                maxVisible = 2,
            },
        }''')
        config.write_text(text)
        # Run verbatim public recipes; documentation drift is an executable failure.
        docs = (CORE / "docs/framework/testing.md").read_text()
        recipe_paths = []
        for recipe, name in [("item-renames", "ItemRenames"), ("console-roles", "ConsoleRoles"),
                             ("leaderboard-replication", "LeaderboardReplication")]:
            body = docs.split("<!-- recipe: " + recipe + " -->", 1)[1].split("```lua\n", 1)[1].split("```", 1)[0]
            path = game / ("src/server/" + name + ".spec.luau")
            path.write_text(body)
            recipe_paths.append(path)
        # The snippets themselves are lint/format clean before project-wide formatting.
        run(layout + "-verbatim-selene", ["selene", *recipe_paths], core)
        run(layout + "-verbatim-stylua", ["stylua", "--config-path", core / "stylua.toml",
                                         "--check", *recipe_paths], core)
        scaffold = game / "src/server/GameModule.spec.luau"
        with scaffold.open("a") as out:
            out.write('''
describe("scaffold config projection", function()
    it("passes default item namespaces and itemRenames to its real boot helper", function()
        local Inventory = require(ReplicatedStorage.Modules.Inventory.module)
        expect(Config.items[1].economy.incomePerSec).toBe(1)
        expect(Config.items[1].companions.movement).toBe("walk")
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
        run(layout + "-format", [core / "tools/format"], root, env)
        # Real clean/tagged snapshot for pin validation; never weaken the guardrails.
        # Only the isolated fixture gets this snapshot tag (same convention as test-games-repo).
        run(layout + "-git-init", ["git", "init", "-q", "-b", "main"], core)
        # Use the contributor's Git identity when configured; CI fixtures have a generic fallback.
        for field, fallback in [("name", "StudWork test"), ("email", "test@studwork.invalid")]:
            identity = subprocess.run(["git", "config", "user." + field], cwd=CORE, env=ENV,
                                      text=True, stdout=subprocess.PIPE).stdout.strip() or fallback
            run(layout + "-git-" + field, ["git", "config", "user." + field, identity], core)
        run(layout + "-git-hooks", ["git", "config", "core.hooksPath", ".githooks"], core)
        run(layout + "-git-release", ["git", "fetch", "--no-tags", str(CORE),
                                     "refs/tags/v1.3.1:refs/tags/v1.3.1"], core)
        run(layout + "-git-add", ["git", "add", "-A"], core)
        hook = run(layout + "-snapshot-hooks", ["git", "commit", "-qm", "Recipe fixture"], core,
                   {"TMPDIR": str(WORK)})
        assert "pre-commit: tests  ... ok" in hook
        version = (core / "packages/framework/shared/init.luau").read_text().split('StudWork.VERSION = "', 1)[1].split('"', 1)[0]
        run(layout + "-snapshot-tag", ["git", "tag", "v" + version], core)
        # New fixture files are already formatted and the exact copied snippets stay unchanged.
        for path in recipe_paths:
            marker = "<!-- recipe: " + {"ItemRenames": "item-renames", "ConsoleRoles": "console-roles",
                                         "LeaderboardReplication": "leaderboard-replication"}[path.stem.split('.')[0]] + " -->"
            assert path.read_text() == docs.split(marker, 1)[1].split("```lua\n", 1)[1].split("```", 1)[0]
        if layout != "core":
            run(layout + "-project-git-init", ["git", "init", "-q", "-b", "main"], root)
        run(layout + "-lint", [core / "tools/lint"], root, env)
        out = run(layout + "-mapped-config-harness-sim-no-tmp",
                  [core / "tools/test", game / "src"], root, env)
        assert "7 spec files, 13 tests passed, 0 failed" in out
        # Offline analysis uses real cached definitions, never synthetic declarations or a fetch.
        cache = root / ".cache"
        cache.mkdir(exist_ok=True)
        for defs in (CORE / ".cache").glob("globalTypes-*.d.luau"):
            shutil.copy2(defs, cache / defs.name)
        run(layout + "-typecheck-offline", [core / "tools/typecheck", str(game), "--offline"], root, env)
        # Core's no-argument suite would recursively run this layout fixture; use its full
        # discovered source roots here, while external layouts run their ordinary full suite.
        run(layout + "-full-test", [core / "tools/test",
                                   *(["packages", "templates", "tools", "examples"] if layout == "core" else [])], root, env)
        run(layout + "-build", [core / "tools/build", *(["demo"] if layout != "single-game" else [])], root, env)
        assert (root / "build/demo.rbxl").stat().st_size > 0
    print(f"test-dogfood: {COUNT} checks passed")
except BaseException:
    print(f"test-dogfood: FAILED (kept: {WORK})", flush=True)
    raise
else:
    shutil.rmtree(WORK)
