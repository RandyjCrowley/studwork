--!nocheck
local RS = game:GetService("ReplicatedStorage")
local StudWork = require(RS.Framework)
local F = StudWork.test.sim
local function server(w)
	return F.server(w, { services = { UserService = StudWork.test.fakes.userService() } })
end
describe("earliest all-time empty-server recovery integration", function()
	it("only a fresh reader restores a hidden canonical leader after writer death before index", function()
		local w = F.world({
			config = {
				modules = { "Leaderboards" },
				storeBudgets = { memoryUnits = { base = 100000, perPlayer = 0 } },
				config = {
					Leaderboards = {
						refreshSeconds = 1,
						writeSeconds = 1,
						boards = { score = { tieBreak = "earliest", topN = 1 } },
					},
				},
			},
		})
		local a = server(w)
		local p = a:join(9)
		assert(
			w:advanceUntil(function()
				return a:isLoaded(p)
			end, 30),
			"loaded"
		)
		local restores = {}
		for _, name in { "SW/Leaderboards/score", "SW/Leaderboards/score_Studio" } do
			local raw = w.memoryStores.ordered(name)
			local set = raw.set
			raw.set = function(...)
				w.scheduler:wait(1000) -- actual numeric backend boundary, after durable canonical acknowledgement
				return set(...)
			end
			table.insert(restores, function()
				raw.set = set
			end)
		end
		expect(a:use("Leaderboards").submit(p, "score", 99)).toBe(true)
		expect(w:advanceUntil(function()
			local raw = w:peek("StudWorkShared_sim", "Leaderboards/t/9")
			return raw ~= nil and raw.boards.score.v == 99
		end, 30)).toBe(true)
		a:crash()
		for _, restore in restores do
			restore()
		end
		local b = server(w) -- deliberately NO player join and NO submit
		expect(w:advanceUntil(function()
			local rows = b:use("Leaderboards").top("score").rows
			return #rows == 1 and rows[1].userId == 9 and rows[1].value == 99
		end, 180)).toBe(true)
		expect(#w:errors()).toBe(0)
	end)
end)
