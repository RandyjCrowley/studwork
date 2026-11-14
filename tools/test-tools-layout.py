#!/usr/bin/env python3
"""Real generator entrypoints, exact write sets and mapped regressions in three layouts."""
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

CORE = Path(__file__).resolve().parent.parent
ENV = {k: v for k, v in os.environ.items() if not k.startswith("GIT_") and not k.startswith("STUDWORK_")}
BASE = Path(os.environ.get("GUARD_TEST_TMP") or os.environ.get("TMPDIR") or CORE / ".cache")
BASE.mkdir(parents=True, exist_ok=True)
WORK = Path(tempfile.mkdtemp(prefix="studwork-tools-", dir=BASE)).resolve()
COUNT = 0


def run(label, command, root, ok=True, unset_tmp=False, env=None):
    global COUNT
    child = dict(ENV, **(env or {}))
    if unset_tmp:
        child.pop("TMPDIR", None)
    result = subprocess.run([str(a) for a in command], cwd=root, env=child, text=True,
                            stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=120)
    (WORK / (label + ".log")).write_text(result.stdout)
    assert (result.returncode == 0) == ok, f"{label}: exit {result.returncode}\n{result.stdout[-4000:]}"
    COUNT += 1
    print("PASS", label, flush=True)
    return result.stdout


def write(path, text):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text)


def hashes(root):
    return {str(p.relative_to(root)): hashlib.sha256(p.read_bytes()).hexdigest()
            for p in root.rglob("*") if p.is_file()}


try:
    for layout, core_dir, game_rel in [("core", ".", "examples/demo"), ("games-repo", "roblox-core", "games/demo"),
                                       ("single-game", "studwork", ".")]:
        root = WORK / layout
        core = root if core_dir == "." else root / core_dir
        core.mkdir(parents=True)
        for folder in ["tools", "templates"]:
            shutil.copytree(CORE / folder, core / folder)
        for name in ["rokit.toml", "stylua.toml"]:
            shutil.copy2(CORE / name, core / name)
        version = core / "packages/framework/shared/init.luau"
        env = {"STUDWORK_PROJECT_ROOT": str(root)}
        for number in ["2.7.12", "3.4.9"]:
            write(version, 'StudWork.VERSION = "' + number + '"\n')
            dest = root / ("generated-" + number)
            run(layout + "-version-" + number, [core / "tools/make-module", "Probe", "--dir", dest], root, env=env)
            expected = ".".join(number.split(".")[:2]) + ".0"
            assert 'framework = "^' + expected + '"' in (dest / "module.luau").read_text()
        write(version, '-- VERSION = "9.9.9" is not the framework assignment\nreturn {}\n')
        failed = root / "failed-module"
        out = run(layout + "-version-failure", [core / "tools/make-module", "Probe", "--dir", failed], root, ok=False, env=env)
        assert "cannot read framework version" in out and not failed.exists()
        game = root / game_rel
        write(game / "src/shared/Config/init.luau", 'return { gameId = "demo" }\n')
        if layout == "single-game":
            write(root / "studwork.json", '{"layout":"single-game"}\n')
        module = game / "modules/demo"
        source = '''local Save = require(script.Parent.shared.Save)
local StudWork = require(game:GetService("ReplicatedStorage").Framework)
return StudWork.defineModule({
	name = "Demo",
	version = "1.0.0",
	framework = "^1.8.0",
	data = {
		key = Save.KEY,
		version = Save.VERSION,
		default = {},
	},
})
'''
        write(module / "module.luau", source)
        write(module / "shared/Save.luau", 'local Save = {}\nSave.VERSION = 2\nSave.KEY = "section-id"\nreturn Save\n')
        untouched = "local  x=  1\nreturn x\n"
        for rel in ["server/Net.luau", "client/Net.luau", "server/Other.luau", "tests/Existing.spec.luau"]:
            write(module / rel, untouched)
        project = game / "default.project.json"
        write(project, json.dumps({"tree": {"$className": "DataModel", "ReplicatedStorage": {
            "GameModule": {"module": {"$path": "modules/demo/module.luau"}}}}}, indent=2) + "\n")
        before = hashes(game)
        run(layout + "-migration", [core / "tools/make-migration", module, "--name", "add gems"], root, env=env)
        after = hashes(game)
        changed = {k for k in before.keys() | after.keys() if before.get(k) != after.get(k)}
        assert changed == {"modules/demo/module.luau", "modules/demo/shared/Save.luau", "modules/demo/migrations/003_add_gems.luau",
                           "modules/demo/tests/Migration003.spec.luau", "default.project.json"}, changed
        assert "save section 'section-id'" in (module / "migrations/003_add_gems.luau").read_text()
        mapped = project.read_bytes()
        write(module / "module.luau", (module / "module.luau").read_text().replace("key = Save.KEY", "key = Unknown.KEY"))
        run(layout + "-unknown-key", [core / "tools/make-migration", module], root, env=env)
        assert "save section '?'" in (module / "migrations/004_migration.luau").read_text()
        assert project.read_bytes() == mapped
        # A computed owner cannot be bumped: no migration, formatting or project edit may leak.
        write(module / "shared/Save.luau", 'local Save = {}\nSave.VERSION = 4 + 1\nreturn Save\n')
        before = hashes(game)
        out = run(layout + "-atomic-refusal", [core / "tools/make-migration", module], root, ok=False, env=env)
        assert "nothing was written" in out and hashes(game) == before
        # Rojo-mapped (not plain filesystem) specs, without TMPDIR, at each project's game path.
        write(game / "src/server/Mapping.spec.luau", '''local Ref = require(game:GetService("ReplicatedStorage").GameModule.module)
describe("mapping", function()
	it("loads the actual mapped definition", function()
		expect(Ref.name).toBe("Demo")
	end)
end)
''')
        # Minimal mapped definition avoids unrelated runtime/dependency setup in this generator fixture.
        write(module / "module.luau", 'return { name = "Demo" }\n')
        # The established runner indexes only projects with src and gameConfig; the mapped
        # project's GameModule path must therefore be discovered, not required by file path.
        lune = "lune" if layout == "core" else root / ".cache/studwork-bin/lune"
        out = run(layout + "-mapped-no-tmp", [lune, "run", core / "tools/lune/testkit/run", game / "src/server/Mapping.spec.luau"],
                  root, unset_tmp=True, env={"STUDWORK_CORE_DIR": core_dir, "STUDWORK_LAYOUT": layout})
        assert "1 tests passed, 0 failed" in out
        # Real filesystem deletion and CLI sync, not just a pure callback fixture.
        kit = core / "packages/kits/demo/Kit"
        example = core / "examples/modules/board"
        for folder in [kit, example]:
            write(folder / "module.luau", 'return { name = "Fixture" }\n')
            write(folder / "client/init.luau", "return {}\n")
        local = game / "modules/local"
        write(local / "module.luau", "return {}\n")
        write(local / "client/init.luau", "return {}\n")
        def holder(folder, client=None):
            rel = os.path.relpath(folder, game)
            return {"module": {"$path": rel + "/module.luau"},
                    "client": {"$path": client or rel + "/client"},
                    "Other": {"$className": "Folder"}}
        data = json.loads(project.read_text())
        rs = data["tree"]["ReplicatedStorage"]
        rs["GameModule"] = holder(module)
        rs["Modules"] = {"Kit": holder(kit), "board": holder(example), "Local": holder(local),
                         "Custom": holder(game / "modules/custom", "custom-client")}
        write(project, json.dumps(data, indent=2) + "\n")
        for folder in [kit, example, local, module]:
            shutil.rmtree(folder / "client")
        run(layout + "-sync-delete", [core / "tools/sync-projects"], root, env=env)
        synced = project.read_bytes()
        rs = json.loads(synced)["tree"]["ReplicatedStorage"]
        for h in [rs["GameModule"], rs["Modules"]["Kit"], rs["Modules"]["board"], rs["Modules"]["Local"]]:
            assert "client" not in h and "Other" in h, h
        assert rs["Modules"]["Custom"]["client"]["$path"] == "custom-client"
        run(layout + "-sync-twice", [core / "tools/sync-projects"], root, env=env)
        assert project.read_bytes() == synced
    print(f"test-tools-layout: {COUNT} checks passed")
except BaseException:
    print(f"test-tools-layout: FAILED (kept: {WORK})", flush=True)
    raise
else:
    shutil.rmtree(WORK)
