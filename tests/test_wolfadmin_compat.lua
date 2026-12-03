-- Runs WolfAdmin's real db/sqlite3.lua on an eGmod-style luasql (empty result = one all-NULL row),
-- with or without luasql_compat.lua, and checks the result.
-- usage: lua test_wolfadmin_compat.lua <tests dir> <wolfadmin luascripts dir> <home> <0|1>
local tests, wa_dir, home, use_compat = arg[1], arg[2], arg[3], arg[4] == "1"
package.path = tests .. "/?.lua;" .. package.path
local M = require("mock_et")
M.install_phantom()

function outputDebug(s) print("[debug] " .. s) end
function wolfa_getHomePath() return home .. "/legacy_eg/" end
local stubs = {
	["players.players"] = {},
	["util.constants"] = {},
	["util.util"] = {},
	["util.settings"] = { get = function(k) if k == "db_file" then return "wolfadmin.db" end return 0 end },
	["util.tables"] = { copy = function(t) local c = {} for k, v in pairs(t) do c[k] = v end return c end },
}
function wolfa_requireModule(m)
	if stubs[m] then return stubs[m] end
	return dofile(wa_dir .. "/" .. m:gsub("%.", "/") .. ".lua")
end

local fh = assert(io.open(wa_dir .. "/db/sqlite3.lua"))
local src = fh:read("a")
fh:close()
if use_compat and not src:find('wolfa_requireModule("db.luasql_compat")', 1, true) then
	local n
	src, n = src:gsub('local luasql = require "luasql.sqlite3"', 'local luasql = wolfa_requireModule("db.luasql_compat")')
	assert(n == 1, "patch line not found")
end
local db = assert(load(src, "=db/sqlite3.lua"))()
assert(db.start(), "db.start failed")

-- what admin.onClientConnectAttempt + players.onClientConnect do for a brand-new player
local function new_player_connect(guid)
	local player = db.getPlayer(guid)
	if player then
		local ban = db.getBanByPlayer(player["id"])
		return ban and "banned" or "known"
	end
	db.addPlayer(guid, "192.0.2.1", os.time(), 1)
	return "added"
end

local ok, result = pcall(new_player_connect, ("E"):rep(32))
print("compat " .. tostring(use_compat) .. ": unknown player -> " .. tostring(db.getPlayer(("F"):rep(32)))
	.. ", new player connect -> " .. (ok and result or ("ERROR " .. tostring(result))))
if use_compat then
	assert(db.getPlayer(("F"):rep(32)) == nil, "unknown player must be nil")
	assert(db.getBanByPlayer(1) == nil and db.getMuteByPlayer(1) == nil)
	assert(db.getPlayer(("X"):rep(32)).id == 1, "console player must be found")
	assert(#db.getBans() == 0 and #db.getLevels() == 6)
	assert(ok and result == "added", "new player must be added")
	assert(db.getPlayer(("E"):rep(32)).id == 2)
	print("WOLFADMIN COMPAT OK")
else
	-- documents the bug the fix is for
	assert(not ok, "expected WolfAdmin to fail without the fix")
	print("WOLFADMIN FAILS WITHOUT FIX (expected)")
end
