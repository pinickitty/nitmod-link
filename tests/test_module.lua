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

-- direct access to the bridge, for what an admin or time would do outside the module
local BRIDGE = home .. "/legacy_eg/nitmod_import.sqlite"
local function db(fn)
	local env = require("luasql.sqlite3").sqlite3()
	local con = assert(env:connect(BRIDGE))
	local ok, r = pcall(fn, con)
	con:close()
	env:close()
	assert(ok, r)
	return r
end
local function sql(q) return db(function(con) return assert(con:execute(q)) end) end
local function one(q)
	return db(function(con)
		local cur = assert(con:execute(q))
		local row = cur:fetch({}, "n")
		cur:close()
		return row and row[1]
	end)
end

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
	-- S6: E1 claims Echo from a wrong IP (waits); the owner E2 then claims from Echo's IP: replaces it, XP at once
	assert(connect(10, ui(P.clE1, "203.0.113.80", P.hE), 1) == nil)
	assert(connect(11, ui(P.clE2, P.ipE, P.hE), 1) == nil)
	assert(one("SELECT cl_guid FROM guid_link WHERE n_guid = '" .. P.E .. "'") == P.clE2)
	-- F1 claims Foxtrot from a wrong IP; F2 from another one: ignored while F1's claim is fresh
	assert(connect(12, ui(P.clF1, "203.0.113.81", P.hF), 1) == nil)
	assert(connect(13, ui(P.clF2, "203.0.113.82", P.hF), 1) == nil)
	assert(one("SELECT cl_guid FROM guid_link WHERE n_guid = '" .. P.F .. "'") == P.clF1)
	-- F1's claim gets older than nml_pendingDays (7): F2's next claim replaces it (still waiting)
	sql("UPDATE guid_link SET created = datetime('now', '-8 days') WHERE cl_guid = '" .. P.clF1 .. "'")
	assert(connect(13, ui(P.clF2, "203.0.113.82", P.hF), 1) == nil)
	assert(one("SELECT cl_guid || ':' || status FROM guid_link WHERE n_guid = '" .. P.F .. "'") == P.clF2 .. ":pending")
	-- F3 right after: F2's claim is fresh, F3 is ignored
	assert(connect(14, ui(P.clF3, "203.0.113.83", P.hF), 1) == nil)
	assert(one("SELECT cl_guid FROM guid_link WHERE n_guid = '" .. P.F .. "'") == P.clF2)
	-- S4: Alpha's link was approved by IP, so the WolfAdmin level waits for an admin
	assert(one("SELECT level || ':' || status FROM level_grant WHERE cl_guid = '" .. P.clA .. "'") == "3:pending")
	-- injection attempts: ignored, no refusal, no error
	assert(connect(6, "\\name\\F\\cl_guid\\" .. P.clA .. "'--\\ip\\1.2.3.4:1\\nm_link\\'); DROP TABLE guid_link;--", 1) == nil)
	assert(connect(7, "\\name\\G\\cl_guid\\" .. ("BB"):rep(16) .. "\\ip\\1.2.3.4'--:1\\nm_link\\X'); DROP TABLE guid_link;--,AAAA", 1) == nil)
	-- map change (firstTime 0): nothing happens
	assert(connect(1, ui(P.clB, P.ipB, P.hB), 0) == nil)
	console("nml_status")
	console("nml_pending")
	console("nml_banlist")
	console("nml_importnow")
	console("nml_approve #2")                         -- Delta by account number (S3)
	console("nml_reject " .. P.D)                     -- and by n_guid
	console("nml_link " .. P.D .. " " .. P.clD)      -- replaces the rejected link, approved
	console("nml_link " .. P.C .. " " .. P.clA)      -- refused: already linked
	console("nml_link badguid x")                     -- usage
	console("nml_lift " .. P.ipBan)
	console("nml_approve ZZZZ")                       -- usage
	console("nml_approve #999")                       -- no such account: usage
	console("nml_approvelevel " .. P.clA)             -- S4: Alpha's level, given on the next connect
	console("nml_approvelevel nonsense")              -- usage
	console("nml_rejectlevel " .. P.clB)              -- nothing waits for Bravo
	assert(one("SELECT status FROM level_grant WHERE cl_guid = '" .. P.clA .. "'") == "approved")
	console("nml_pending")
else
	et_ClientConnect(0, 1, 0)                         -- lua_restart path: no et_InitGame first
	-- Charlie again: the ban lives in WolfAdmin now, which refuses him; the module lets it
	assert(connect(2, ui(P.clC, P.ipC, P.hC), 1) == nil)
	-- the IP ban was lifted
	assert(connect(3, ui(P.clIp, P.ipBan), 1) == nil)
	-- Delta was approved: XP now
	assert(connect(5, ui(P.clD, "203.0.113.60", P.hD), 1) == nil)
	-- Alpha again: XP was applied once, nothing new; the level an admin approved is given now
	assert(connect(0, ui(P.clA, P.ipA, P.hA), 1) == nil)
	-- the mute evader again: still muted in WolfAdmin, no second copy
	assert(connect(8, ui(P.clM, "203.0.113.70", P.hB), 1) == nil)
	-- S6: F2 again, now from Foxtrot's IP: its waiting claim is approved and the XP applied
	assert(connect(13, ui(P.clF2, P.ipF, P.hF), 1) == nil)
	-- a third N!tmod file: the dry run reads it and writes nothing (no user, no import_log row, no backup)
	M.cvars.nml_import = M.cvars.nml_import .. ";srv3/nitmod/NITMOD_DB.sqlite"
	console("nml_importnow dry")
	assert(one("SELECT count(*) FROM nitmod_users WHERE n_guid = '" .. P.G .. "'") == 0)
	assert(one("SELECT count(*) FROM import_log WHERE path LIKE '%srv3%'") == 0)
	console("nml_importnow")                          -- now imported, the bridge backed up first
	assert(one("SELECT count(*) FROM nitmod_users WHERE n_guid = '" .. P.G .. "'") == 1)
	console("nml_importnow force")
	console("nml_status")
end
-- C (S1): a linked player who still sends nm_link is told to remove it; one whose claim waits is not
local function told(c)
	for _, s in ipairs(M.sent) do
		if s:find("^" .. c .. ": ") and s:find("no longer need nm_link", 1, true) then return true end
	end
	return false
end
if phase == "1" then
	assert(told(0) and told(11), "Alpha and Echo's owner not told to remove nm_link")
	assert(not told(5) and not told(10) and not told(8), "told a player who is not linked")
else
	assert(told(0) and told(5) and told(13), "linked players not told to remove nm_link")
end
for _, s in ipairs(M.sent) do print("[sent] " .. s) end
print("PHASE " .. phase .. " DONE")
