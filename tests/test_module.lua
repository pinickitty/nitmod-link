-- Scenario test of luascripts/nitmod_link/nitmod_link.lua against the fixture (tests/fixture.py).
-- usage: lua test_module.lua <tests dir> <module> <home> <phase 1|2>
local tests, module_path, home, phase = arg[1], arg[2], arg[3], arg[4] or "1"
package.path = tests .. "/?.lua;" .. package.path
local M = require("mock_et")
local P = dofile(home .. "/params.lua")

M.cvars = {
	fs_homepath = home, fs_game = "legacy_eg", db_uri = "legacy_eg/etl.db", db_mode = "2", g_xpSave = "1",
	nml_import = "srv1/nitmod/NITMOD_DB.sqlite; srv2/nitmod_custom/NITMOD_DB.sqlite;missing/NITMOD_DB.sqlite",
	nml_levels = "3:3, 5:4",
}
if os.getenv("PHANTOM") == "1" then
	M.install_phantom()
end

-- an rcon command named like a cvar never reaches et_ConsoleCommand: the engine sets the cvar instead
do
	local f = assert(io.open(module_path, "r"))
	local src = f:read("a")
	f:close()
	local cvars = {}
	for name in src:gmatch('cvar%("(nml_[%w_]+)"') do cvars[name:lower()] = true end
	for name in src:gmatch("function commands%.(nml_[%w_]+)") do
		assert(not cvars[name:lower()], "rcon command " .. name .. " has the name of a cvar")
	end
end

dofile(module_path)
local connect, ui, console = M.connect, M.ui, M.console

if phase == "1" then
	et_InitGame(0, 0, 0)
	-- Alpha, IP matches: linked at once, best XP of both servers, WolfAdmin level 3
	assert(connect(0, ui(P.clA, P.ipA, P.hA), 1) == nil)
	-- Bravo (lower-case hash), IP matches: linked, XP merged with eGmod XP, mute moved to WolfAdmin
	assert(connect(1, ui(P.clB, P.ipB, P.hB:lower()), 1) == nil)
	-- Charlie, banned: linked, ban moved to WolfAdmin, refused
	assert(connect(2, ui(P.clC, P.ipC, P.hC), 1) ~= nil)
	-- unlinked player on the IP of an IP ban: refused by the module, nothing moved
	assert(connect(3, ui(P.clIp, P.ipBan), 1) ~= nil)
	-- someone else presenting Charlie's banned nkey: not linked (taken), refused
	assert(connect(4, ui(P.clE, "203.0.113.50", P.hC), 1) ~= nil)
	-- a new etkey presenting Bravo's muted nkey: let in, the mute is copied to WolfAdmin; reconnecting adds no second copy
	assert(connect(8, ui(P.clM, "203.0.113.70", P.hB), 1) == nil)
	assert(connect(8, ui(P.clM, "203.0.113.70", P.hB), 1) == nil)
	-- Delta from another IP: link waits for an admin, no XP yet
	assert(connect(5, ui(P.clD, "203.0.113.60", P.hD), 1) == nil)
	-- injection attempts: ignored, no refusal, no error
	assert(connect(6, "\\name\\F\\cl_guid\\" .. P.clA .. "'--\\ip\\1.2.3.4:1\\nm_link\\'); DROP TABLE guid_link;--", 1) == nil)
	assert(connect(7, "\\name\\G\\cl_guid\\" .. ("BB"):rep(16) .. "\\ip\\1.2.3.4'--:1\\nm_link\\X'); DROP TABLE guid_link;--,AAAA", 1) == nil)
	-- map change (firstTime 0): nothing happens
	assert(connect(1, ui(P.clB, P.ipB, P.hB), 0) == nil)
	console("nml_status")
	console("nml_pending")
	console("nml_banlist")
	console("nml_importnow")
	console("nml_approve " .. P.D)
	console("nml_reject " .. P.D)
	console("nml_link " .. P.D .. " " .. P.clD)      -- replaces the rejected link, approved
	console("nml_link " .. P.C .. " " .. P.clA)      -- refused: already linked
	console("nml_link badguid x")                     -- usage
	console("nml_lift " .. P.ipBan)
	console("nml_approve ZZZZ")                       -- usage
else
	et_ClientConnect(0, 1, 0)                         -- lua_restart path: no et_InitGame first
	-- Charlie again: the ban lives in WolfAdmin now, which refuses him; the module lets it
	assert(connect(2, ui(P.clC, P.ipC, P.hC), 1) == nil)
	-- the IP ban was lifted
	assert(connect(3, ui(P.clIp, P.ipBan), 1) == nil)
	-- Delta was approved: XP now
	assert(connect(5, ui(P.clD, "203.0.113.60", P.hD), 1) == nil)
	-- Alpha again: XP was applied once, nothing new
	assert(connect(0, ui(P.clA, P.ipA, P.hA), 1) == nil)
	-- the mute evader again: still muted in WolfAdmin, no second copy
	assert(connect(8, ui(P.clM, "203.0.113.70", P.hB), 1) == nil)
	console("nml_importnow force")
	console("nml_status")
end
for _, s in ipairs(M.sent) do print("[sent] " .. s) end
print("PHASE " .. phase .. " DONE")
