--!nocheck
local SharedStore = require(script.Parent.Parent.server.SharedStore)
local Legacy = require(script.Parent.Parent.server.Legacy)
local Harness = require(script.Parent.harness)
local StudWork = require(script.Parent.Parent.shared)
describe("shared.get", function()
	it("reads absent/tombstones without update; returns detached recursively frozen snapshots", function()
		local backend = SharedStore.memory()
		local s = SharedStore.new({ backend = backend }).forModule("Sample")
		local ok, value = s.get("absent")
		expect(ok).toBe(true)
		expect(value).toBeNil()
		expect(backend.calls).toBe(0)
		backend.values["Sample/k"] = { inner = { n = 1 } }
		ok, value = s.get("k")
		expect(ok).toBe(true)
		expect(table.isfrozen(value.inner)).toBe(true)
		backend.values["Sample/k"].inner.n = 2
		expect(value.inner.n).toBe(1)
		expect(select(2, s.get("k")).inner.n).toBe(2)
		backend.values["Sample/k"] = { ["$deleted"] = true }
		expect(select(2, s.get("k"))).toBeNil()
		expect(backend.calls).toBe(0)
	end)
	it("uses GetAsync UseCache=false and no write/version change across two adapters", function()
		local legacy = Legacy.memory()
		local service = legacy.dataStoreService()
		local reads = 0
		local wrapped = {
			GetDataStore = function(_, name)
				local ds = service:GetDataStore(name)
				return {
					GetAsync = function(_, key, options)
						reads += 1
						expect(options.UseCache).toBe(false)
						return ds:GetAsync(key, options)
					end,
					UpdateAsync = function()
						error("a read must not write")
					end,
				}
			end,
		}
		local a = SharedStore.new({
			backend = SharedStore.dataStore(wrapped, "sample", {
				getOptions = function()
					return {}
				end,
			}),
		}).forModule("M")
		local b = SharedStore.new({
			backend = SharedStore.dataStore(wrapped, "sample", {
				getOptions = function()
					return {}
				end,
			}),
		}).forModule("M")
		service:GetDataStore("sample"):SetAsync("M/k", { n = 1 })
		expect(select(2, a.get("k")).n).toBe(1)
		service:GetDataStore("sample"):SetAsync("M/k", { n = 2 })
		expect(select(2, b.get("k")).n).toBe(2)
		expect(reads).toBe(2)
	end)
	it(
		"retries only reads, distinguishes failures, refuses older backends and invalid namespace keys",
		function()
			local calls, waits = 0, {}
			local s = SharedStore.new({
				backend = {
					get = function()
						calls += 1
						error("offline")
					end,
				},
				wait = function(n)
					table.insert(waits, n)
				end,
			}).forModule("M")
			local ok, value = s.get("k")
			expect(ok).toBe(false)
			expect(value).toBeNil()
			expect(calls).toBe(4)
			expect(waits).toEqual({ 1, 2, 4 })
			local old = SharedStore.new({
				backend = {
					update = function()
						error("must not update")
					end,
				},
			}).forModule("M")
			expect(old.get("k")).toBe(false)
			for _, key in { "", string.rep("k", 49) } do
				expect(pcall(s.get, key)).toBe(false)
			end
			local guarded = SharedStore.new({ backend = SharedStore.memory() }).forModule("M", function()
				error("unusable")
			end)
			expect(pcall(guarded.get, "k")).toBe(false)
		end
	)
	it("shares Studio read fallback with writes and rejects transaction/transform/init reads", function()
		local backend = SharedStore.dataStore({
			GetDataStore = function()
				error("403 Studio access")
			end,
		}, "sample", { isStudio = true })
		local s = SharedStore.new({ backend = backend }).forModule("M")
		expect(s.get("k")).toBe(true)
		expect(s.update("k", function()
			return 7
		end)).toBe(true)
		expect(select(2, s.get("k"))).toBe(7)
		local inside
		s.update("k", function(old)
			inside = pcall(s.get, "k")
			return old
		end)
		expect(inside).toBe(false)
		local c, initOK
		local ref = StudWork.defineModule({
			name = "ReadProbe",
			version = "1.0.0",
			framework = "^1.3.0",
			data = { key = "p", version = 1, default = {} },
		})
		local h = Harness.new({
			modules = { ref },
			servers = {
				ReadProbe = {
					init = function(ctx)
						c = ctx
						initOK = pcall(ctx.data.shared.get, "k")
					end,
				},
			},
		})
		expect(initOK).toBe(false)
		local p = h:addPlayer({ userId = 1 })
		local txOK = pcall(c.tx, p, function()
			c.data.shared.get("k")
		end)
		expect(txOK).toBe(false)
	end)
end)
