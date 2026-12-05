--[[
nitmod_link.lua 2.2 - eGmod / ET:Legacy server module: N!tmod players -> legacy_eg

What it does
  * One-time import: reads the N!tmod databases named in nml_import (NITMOD_DB.sqlite of
    2.3.5 or nitmod_custom) into the bridge database: users with their XP, level, last IP,
    and the bans and mutes that are still running. Each file is imported once, in one
    transaction; the bridge remembers it (table import_log) and is copied to
    <bridge>.bak-<time> before an import changes it. `nml_importnow force` in the server
    console reads them again, `nml_importnow dry` shows what an import would do.
  * On every first connect of a player:
      - links the N!tmod accounts behind the player's nm_link (SHA-1 hashes that the
        set_nmlink helper puts in the userinfo; never the n_guid itself) to the player's
        cl_guid. The link is approved at once when the IP matches N!tmod's last IP
        (nml_autoApprove ip), else it waits for an admin. A waiting claim does not lock the
        account: a later claim that auto-approves replaces it, and after nml_pendingDays any
        later claim does.
      - writes the N!tmod XP of approved links into etl.db (xpsave_users), once per link.
        ET:Legacy runs et_ClientConnect before G_XPSave_Load, so the XP is there on that
        very connect.
      - N!tmod bans and mutes of a linked player are moved into WolfAdmin's database, where
        !unban and !unmute work on them; the player is refused at once when banned.
        A player whose IP has a running N!tmod ban of another account (nml_ipBans), or who is not
        linked and presents the nm_link of a banned account, is refused by this module. A player
        presenting the nm_link of a muted account linked to someone else gets that mute in WolfAdmin
        too.
      - optional (nml_levels): the player's N!tmod admin level is mapped to a WolfAdmin
        level, once per link, and only ever raises the WolfAdmin level. A link that was
        approved automatically (by IP) carries the XP at once, but the level waits for an
        admin (nml_approvelevel) unless nml_autoLevels is 1.
  * A linked player who still sends nm_link is told they can remove it: every server they join
    sees it, and the hash is not a strong secret (docs/METHODOLOGY.md, nkey).
  * The game log never holds an n_guid: accounts are shown as #<number> (their number in
    the bridge), which every console command accepts in place of the n_guid.

Install (legacy_eg = the mod folder)
  legacy_eg/luascripts/nitmod_link/nitmod_link.lua
  set lua_modules "luascripts/nitmod_link/nitmod_link.lua luascripts/wolfadmin/main.lua"
  (nitmod_link first, so a ban or level it writes is seen by WolfAdmin on the same connect)
  Needs db_mode 2 (etl.db on disk) and Lua 5.3 or newer for the import (eGmod has 5.4).

Cvars (all optional)
  nml_import       N!tmod databases to import once, separated by ';' (absolute, or relative
                   to fs_homepath), e.g. "/srv/et/server1/nitmod/NITMOD_DB.sqlite"
  nml_bridge       bridge database in the mod folder (nitmod_import.sqlite)
  nml_autoApprove  ip (default) | always | never
  nml_merge        max (default) | add | replace | skip  - when etl.db already has XP
  nml_wolfadmin    WolfAdmin database in the mod folder (wolfadmin.db); "" = no WolfAdmin
  nml_bans         1 (default): carry bans and mutes over; 0: ignore them
  nml_ipBans       1 (default): refuse players whose IP has a running N!tmod ban of another account or of none
  nml_levels       N!tmod level -> WolfAdmin level, e.g. "1:1,2:2,3:3,4:4,5:5"; "" (default) = off
  nml_autoLevels   0 (default): a link approved by IP waits for an admin before its level is given;
                   1: it gets the level at once too
  nml_pendingDays  days after which a waiting claim can be replaced by any later claim (7; 0 = never)

Server console (<account> = n_guid or #number)
  nml_status | nml_pending | nml_approve <account> | nml_reject <account>
  nml_link <account> <cl_guid> | nml_approvelevel <cl_guid> | nml_rejectlevel <cl_guid>
  nml_banlist | nml_lift <account|ip> | nml_importnow [force] [dry]
]]

local MODNAME = "nitmod_link"
local VERSION = "2.2.0"
local NSKILLS = 7
local LINK_SALT = "eGmod-nitmod-link:"
local FOREVER = 2147483647          -- WolfAdmin has no permanent ban: expire at the end of int32 time
local MUTE_ALL = 3                  -- WolfAdmin MUTE_CHAT | MUTE_VOICE

local luasql_ok, luasql = pcall(require, "luasql.sqlite3")
local notice = {}                   -- clientNum -> message shown at ClientBegin
local paths = nil
local initialized = false

-- the bridge schema; nitmod_link.py uses the same text
local SCHEMA = {
	[[CREATE TABLE IF NOT EXISTS nitmod_users (
    n_guid    TEXT PRIMARY KEY NOT NULL,
    link_hash TEXT NOT NULL UNIQUE,
    name      TEXT,
    ip        TEXT,
    mac       TEXT,
    level     INT,
    xp0 INT NOT NULL DEFAULT 0, xp1 INT NOT NULL DEFAULT 0,
    xp2 INT NOT NULL DEFAULT 0, xp3 INT NOT NULL DEFAULT 0,
    xp4 INT NOT NULL DEFAULT 0, xp5 INT NOT NULL DEFAULT 0,
    xp6 INT NOT NULL DEFAULT 0,
    last_seen INT,
    sources   TEXT
)]],
	[[CREATE TABLE IF NOT EXISTS guid_link (
    n_guid  TEXT PRIMARY KEY NOT NULL,
    cl_guid TEXT NOT NULL,
    method  TEXT NOT NULL,
    status  TEXT NOT NULL CHECK (status IN ('pending','approved','applied','rejected')),
    created TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
    applied TEXT,
    note    TEXT
)]],
	[[CREATE INDEX IF NOT EXISTS guid_link_cl_guid ON guid_link (cl_guid)]],
	[[CREATE TABLE IF NOT EXISTS nitmod_bans (
    kind    TEXT NOT NULL CHECK (kind IN ('ban','mute')),
    n_guid  TEXT NOT NULL DEFAULT '',
    ip      TEXT NOT NULL DEFAULT '',
    made    TEXT NOT NULL DEFAULT '',
    name    TEXT,
    reason  TEXT,
    expires INT NOT NULL DEFAULT 0,
    issuer  TEXT,
    source  TEXT,
    state   TEXT NOT NULL DEFAULT 'active' CHECK (state IN ('active','transferred','lifted')),
    cl_guid TEXT,
    PRIMARY KEY (kind, n_guid, ip, made)
)]],
	[[CREATE TABLE IF NOT EXISTS import_log (
    path     TEXT PRIMARY KEY NOT NULL,
    imported TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
    users    INT,
    bans     INT,
    mutes    INT
)]],
	[[CREATE TABLE IF NOT EXISTS level_grant (
    cl_guid TEXT PRIMARY KEY NOT NULL,
    level   INT NOT NULL,
    status  TEXT NOT NULL CHECK (status IN ('pending','approved','applied','rejected')),
    created TEXT NOT NULL DEFAULT CURRENT_TIMESTAMP,
    decided TEXT
)]],
}

-- --------------------------------------------------------------------------
-- small helpers
-- --------------------------------------------------------------------------

local function log(msg)
	et.G_LogPrint(string.format("%s: %s\n", MODNAME, msg))
end

local function say(msg)
	et.G_Print(msg .. "\n")
end

local function cvar(name, default)
	local v = et.trap_Cvar_Get(name)
	if v == nil or v == "" then
		return default
	end
	return v
end

local function join(a, b)
	if b:sub(1, 1) == "/" or b:match("^%a:[/\\]") then
		return b                    -- already absolute
	end
	local last = a:sub(-1)
	if last == "/" or last == "\\" then
		return a .. b
	end
	return a .. "/" .. b
end

local function file_exists(path)
	local fh = io.open(path, "rb")
	if fh then
		fh:close()
		return true
	end
	return false
end

-- every value put into SQL has passed one of these checks or sql_str first
local function is_hex(s, len)
	return type(s) == "string" and #s == len and s:match("^[0-9A-F]+$") ~= nil
end

local function is_nguid(s)
	return type(s) == "string" and #s == 32 and s:match("^[0-9A-Za-z]+$") ~= nil
end

local function is_ip(s)
	return type(s) == "string" and #s > 0 and #s <= 45 and s:match("^[0-9A-Fa-f%.:]+$") ~= nil
end

-- N!tmod's own test of an n_guid: 32 letters/digits whose byte sum divides by 100
local function nguid_valid(s)
	if not is_nguid(s) then
		return false
	end
	local sum = 0
	for i = 1, #s do
		sum = sum + s:byte(i)
	end
	return sum % 100 == 0
end

local function sql_str(s)
	if s == nil then
		return "NULL"
	end
	s = tostring(s):gsub("%z", "")
	return "'" .. s:gsub("'", "''") .. "'"
end

local function int(v, default)
	v = tonumber(v)
	if v == nil or v ~= v then
		return default or 0
	end
	return math.floor(v)
end

local function strip_port(ip)
	ip = ip or ""
	if ip:sub(1, 1) == "[" then
		return (ip:match("^%[([^%]]*)%]") or "")
	end
	if select(2, ip:gsub(":", "")) == 1 then
		return (ip:gsub(":%d*$", ""))
	end
	return ip
end

-- --------------------------------------------------------------------------
-- SHA-1 (link_hash) and base64 (N!tmod XP field); SHA-1 needs Lua 5.3+ integers
-- --------------------------------------------------------------------------

local sha1_hex = (loadstring or load)([[
	return function(msg)
		local function rol(x, n) return ((x << n) | (x >> (32 - n))) & 0xffffffff end
		local h0, h1, h2, h3, h4 = 0x67452301, 0xEFCDAB89, 0x98BADCFE, 0x10325476, 0xC3D2E1F0
		local len = #msg
		msg = msg .. "\128" .. string.rep("\0", (55 - len) % 64) .. string.pack(">I8", len * 8)
		local w = {}
		for chunk = 1, #msg, 64 do
			for i = 0, 15 do
				w[i] = string.unpack(">I4", msg, chunk + i * 4)
			end
			for i = 16, 79 do
				w[i] = rol(w[i - 3] ~ w[i - 8] ~ w[i - 14] ~ w[i - 16], 1)
			end
			local a, b, c, d, e = h0, h1, h2, h3, h4
			for i = 0, 79 do
				local f, k
				if i < 20 then
					f, k = (b & c) | ((~b) & d), 0x5A827999
				elseif i < 40 then
					f, k = b ~ c ~ d, 0x6ED9EBA1
				elseif i < 60 then
					f, k = (b & c) | (b & d) | (c & d), 0x8F1BBCDC
				else
					f, k = b ~ c ~ d, 0xCA62C1D6
				end
				local t = (rol(a, 5) + (f & 0xffffffff) + e + k + w[i]) & 0xffffffff
				a, b, c, d, e = t, a, rol(b, 30), c, d
			end
			h0 = (h0 + a) & 0xffffffff
			h1 = (h1 + b) & 0xffffffff
			h2 = (h2 + c) & 0xffffffff
			h3 = (h3 + d) & 0xffffffff
			h4 = (h4 + e) & 0xffffffff
		end
		return string.format("%08X%08X%08X%08X%08X", h0, h1, h2, h3, h4)
	end
]])
if sha1_hex then
	local ok, fn = pcall(sha1_hex)
	sha1_hex = ok and fn or nil
end

local function link_hash(n_guid)
	return sha1_hex and sha1_hex(LINK_SALT .. n_guid) or nil
end

local B64 = {}
do
	local alphabet = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
	for i = 1, 64 do
		B64[alphabet:byte(i)] = i - 1
	end
end

local function b64decode(s)
	local out, acc, nbits = {}, 0, 0
	for i = 1, #s do
		local v = B64[s:byte(i)]
		if v then
			acc = acc * 64 + v
			nbits = nbits + 6
			if nbits >= 8 then
				nbits = nbits - 8
				local p = math.floor(2 ^ nbits)
				out[#out + 1] = string.char(math.floor(acc / p) % 256)
				acc = acc % p
			end
		end
	end
	return table.concat(out)
end

-- users.xp is base64 of "S0\<xp>\S1\<xp>\..."; returns 7 ints
local function parse_xp(field)
	local xp = {}
	for i = 1, NSKILLS do
		xp[i] = 0
	end
	if type(field) ~= "string" or field == "" then
		return xp
	end
	local text = b64decode(field)
	text = text:gsub("^\\+", "")
	text = text:gsub("\\+$", "")
	local parts = {}
	for p in (text .. "\\"):gmatch("([^\\]*)\\") do
		parts[#parts + 1] = p
	end
	for i = 1, #parts - 1, 2 do
		local n = parts[i]:match("^S(%d)$")
		if n and tonumber(n) < NSKILLS then
			xp[tonumber(n) + 1] = math.max(0, math.min(int(parts[i + 1], 0), 2147483647))
		end
	end
	return xp
end

-- int32 <-> little-endian hex for the xpsave blobs
local function int_to_hex(v)
	v = math.floor(v)
	if v < 0 then
		v = 0
	elseif v > 2147483647 then
		v = 2147483647
	end
	local out = {}
	for _ = 1, 4 do
		out[#out + 1] = string.format("%02X", v % 256)
		v = math.floor(v / 256)
	end
	return table.concat(out)
end

local function hex_to_ints(hex)
	local t = {}
	for i = 0, NSKILLS - 1 do
		local chunk = hex and hex:sub(i * 8 + 1, i * 8 + 8) or ""
		local v = 0
		if #chunk == 8 then
			for b = 4, 1, -1 do
				v = v * 256 + tonumber(chunk:sub(b * 2 - 1, b * 2), 16)
			end
			if v >= 2147483648 then
				v = v - 4294967296
			end
		end
		t[i + 1] = v
	end
	return t
end

local function ints_to_blob(t)
	local hex = {}
	for i = 1, NSKILLS do
		hex[i] = int_to_hex(t[i] or 0)
	end
	return "X'" .. table.concat(hex) .. "'"
end

local function merge(old, new, how)
	local out = {}
	for i = 1, NSKILLS do
		local a, b = old[i] or 0, new[i] or 0
		if how == "replace" then
			out[i] = b
		elseif how == "skip" then
			out[i] = a
		elseif how == "add" then
			out[i] = math.min(a + b, 2147483647)
		else
			out[i] = math.max(a, b)
		end
	end
	return out
end

-- --------------------------------------------------------------------------
-- database access
-- --------------------------------------------------------------------------

-- Newer luasql builds (eGmod's qagame) step the first row in execute() and return one
-- row of NULLs for a query without result. Every query here selects a NOT NULL value
-- first, so a row only counts when its first column is set.
local function rows(con, sql)
	local cur = assert(con:execute(sql))
	local list = {}
	if type(cur) == "number" then
		return list
	end
	local row = cur:fetch({}, "an")
	while row do
		if type(row) == "table" and row[1] ~= nil then
			list[#list + 1] = row
		end
		row = cur:fetch({}, "an")
	end
	cur:close()
	return list
end

local function exec(con, sql)
	local cur, err = con:execute(sql)
	if not cur then
		error(err or ("failed: " .. sql), 2)
	end
	if type(cur) ~= "number" then
		cur:close()                 -- an open cursor makes con:close() fail
	end
	return cur
end

local function open_db(env, path)
	local con = assert(env:connect(path))
	exec(con, "PRAGMA busy_timeout = 3000")
	return con
end

-- run fn(env) with a fresh luasql environment, closing it whatever happens
local function with_env(fn)
	local env = assert(luasql.sqlite3())
	local ok, result = pcall(fn, env)
	env:close()
	if not ok then
		error(result, 0)
	end
	return result
end

-- run fn(con) on the database at path, closing it whatever happens
local function with_db(env, path, fn)
	local con = open_db(env, path)
	local ok, result = pcall(fn, con)
	con:close()
	if not ok then
		error(result, 0)
	end
	return result
end

local function ensure_schema(bridge)
	for _, sql in ipairs(SCHEMA) do
		exec(bridge, sql)
	end
end

local function has_table(con, name)
	return #rows(con, "SELECT name FROM sqlite_master WHERE type = 'table' AND name = " .. sql_str(name)) > 0
end

-- How an account shows in the log and in console replies: #<its row number in the bridge>.
-- The n_guid is a bearer credential on N!tmod servers, so it is never printed.
local function acct(bridge, n_guid)
	if n_guid == nil or n_guid == "" then
		return "-"
	end
	local r = is_nguid(n_guid) and rows(bridge, "SELECT rowid AS id FROM nitmod_users WHERE n_guid = "
		.. sql_str(n_guid))[1]
	return r and ("#" .. int(r.id)) or "#?"
end

-- an account typed on the console: an n_guid or #number; returns the n_guid or nil
local function account_arg(bridge, s)
	local id = (s or ""):match("^#(%d+)$")
	if id then
		local r = rows(bridge, "SELECT n_guid FROM nitmod_users WHERE rowid = " .. int(id))[1]
		return r and r.n_guid or nil
	end
	return is_nguid(s) and s or nil
end

-- --------------------------------------------------------------------------
-- one-time import of N!tmod databases
-- --------------------------------------------------------------------------

local function upsert_user(bridge, u, tag)
	local old = rows(bridge, "SELECT n_guid, sources FROM nitmod_users WHERE n_guid = " .. sql_str(u.guid))[1]
	local xp = parse_xp(u.xp)
	local stamp = int(u.timestamp, 0)
	if not old then
		local hash = link_hash(u.guid)
		exec(bridge, string.format("INSERT INTO nitmod_users (n_guid, link_hash, name, ip, mac, level, "
			.. "xp0, xp1, xp2, xp3, xp4, xp5, xp6, last_seen, sources) VALUES (%s, %s, %s, %s, %s, %d, "
			.. "%d, %d, %d, %d, %d, %d, %d, %d, %s)", sql_str(u.guid), sql_str(hash), sql_str(u.name),
			sql_str(strip_port(u.ip)), sql_str(u.mac), int(u.level, 0), xp[1], xp[2], xp[3], xp[4], xp[5],
			xp[6], xp[7], stamp, sql_str(tag)))
		return
	end
	local set, seen = {}, {}
	for s in ((old.sources or "") .. "," .. tag):gmatch("[^,]+") do
		if not seen[s] then
			seen[s] = true
			set[#set + 1] = s
		end
	end
	table.sort(set)
	-- SQLite computes every SET expression from the row as it was before the UPDATE
	local newer = string.format("%d >= coalesce(last_seen, 0)", stamp)
	exec(bridge, string.format("UPDATE nitmod_users SET xp0 = max(xp0, %d), xp1 = max(xp1, %d), "
		.. "xp2 = max(xp2, %d), xp3 = max(xp3, %d), xp4 = max(xp4, %d), xp5 = max(xp5, %d), "
		.. "xp6 = max(xp6, %d), sources = %s, last_seen = max(coalesce(last_seen, 0), %d), "
		.. "name = CASE WHEN %s THEN %s ELSE name END, ip = CASE WHEN %s THEN %s ELSE ip END, "
		.. "mac = CASE WHEN %s THEN %s ELSE mac END, level = max(coalesce(level, 0), %d) WHERE n_guid = %s",
		xp[1], xp[2], xp[3], xp[4], xp[5], xp[6], xp[7], sql_str(table.concat(set, ",")), stamp,
		newer, sql_str(u.name), newer, sql_str(strip_port(u.ip)), newer, sql_str(u.mac), int(u.level, 0),
		sql_str(u.guid)))
end

local function import_bans(bridge, src, kind, tag, now)
	local tbl = kind == "ban" and "bans" or "mutes"
	local by = kind == "ban" and "banner" or "muter"
	if not has_table(src, tbl) then
		return 0
	end
	local count = 0
	for _, b in ipairs(rows(src, "SELECT coalesce(guid, '') AS guid, ip, made, name, reason, expires, "
			.. by .. " AS issuer FROM " .. tbl)) do
		local n_guid = (b.guid or ""):match("^%s*(.-)%s*$")
		local ip = strip_port(b.ip)
		local expires = int(b.expires, 0)
		if not nguid_valid(n_guid) then
			n_guid = ""
		end
		if not is_ip(ip) then
			ip = ""
		end
		if (n_guid ~= "" or ip ~= "") and (expires == 0 or expires > now) then
			exec(bridge, string.format("INSERT OR IGNORE INTO nitmod_bans (kind, n_guid, ip, made, name, "
				.. "reason, expires, issuer, source) VALUES (%s, %s, %s, %s, %s, %s, %d, %s, %s)",
				sql_str(kind), sql_str(n_guid), sql_str(ip), sql_str(b.made or ""), sql_str(b.name),
				sql_str(b.reason), expires, sql_str(b.issuer), sql_str(tag)))
			count = count + 1
		end
	end
	return count
end

local function import_file(env, bridge, path, dry)
	local tag = path:match("([^/\\]+[/\\][^/\\]+)[/\\][^/\\]+$") or path
	return with_db(env, path, function(src)
		if not has_table(src, "users") then
			error("no users table: not an N!tmod database")
		end
		local users, skipped = 0, 0
		exec(bridge, "BEGIN")
		local ok, err = pcall(function()
			for _, u in ipairs(rows(src, "SELECT coalesce(guid, '') AS guid, name, ip, mac, level, xp, "
					.. "timestamp FROM users")) do
				u.guid = u.guid:match("^%s*(.-)%s*$")
				if nguid_valid(u.guid) then
					upsert_user(bridge, u, tag)
					users = users + 1
				else
					skipped = skipped + 1   -- bots and broken rows; N!tmod drops them too
				end
			end
		end)
		local bans, mutes = 0, 0
		if ok and cvar("nml_bans", "1") ~= "0" then
			ok, err = pcall(function()
				bans = import_bans(bridge, src, "ban", tag, os.time())
				mutes = import_bans(bridge, src, "mute", tag, os.time())
			end)
		end
		if not ok then
			exec(bridge, "ROLLBACK")
			error(err, 0)
		end
		local text = string.format("%d users (%d skipped), %d running bans, %d running mutes", users, skipped, bans, mutes)
		if dry then
			exec(bridge, "ROLLBACK")    -- a dry run changes nothing
			return "dry run, nothing written: would read " .. text
		end
		exec(bridge, string.format("INSERT OR REPLACE INTO import_log (path, imported, users, bans, mutes) "
			.. "VALUES (%s, CURRENT_TIMESTAMP, %d, %d, %d)", sql_str(path), users, bans, mutes))
		exec(bridge, "COMMIT")
		return text
	end)
end

-- copy the bridge file before an import changes it; returns the copy's path, or nil and an error
local function backup_bridge()
	local src = io.open(paths.bridge, "rb")
	if not src then
		return nil, "cannot read " .. paths.bridge
	end
	local data = src:read("a")
	src:close()
	local base = paths.bridge .. ".bak-" .. os.date("%Y%m%d-%H%M%S")
	local dest, n = base, 1
	while file_exists(dest) do
		dest = base .. "-" .. n
		n = n + 1
	end
	local out = io.open(dest, "wb")
	if not out then
		return nil, "cannot write " .. dest
	end
	local ok = out:write(data)
	out:close()
	if not ok then
		return nil, "cannot write " .. dest
	end
	return dest
end

-- { files = the files of nml_import that an import would read, data = whether the bridge holds anything yet }
local function import_todo(env, list, force)
	local home = cvar("fs_homepath", ".")
	return with_db(env, paths.bridge, function(bridge)
		ensure_schema(bridge)
		local todo = {}
		for item in list:gmatch("[^;]+") do
			local path = join(home, item:match("^%s*(.-)%s*$"))
			local seen = rows(bridge, "SELECT path FROM import_log WHERE path = " .. sql_str(path))[1]
			if seen and not force then
				-- imported before: nothing to do
			elseif not file_exists(path) then
				log("import: no such file " .. path)      -- luasql would create an empty one
			else
				todo[#todo + 1] = path
			end
		end
		local data = rows(bridge, "SELECT 'x' AS x WHERE EXISTS (SELECT 1 FROM nitmod_users) "
			.. "OR EXISTS (SELECT 1 FROM guid_link) OR EXISTS (SELECT 1 FROM nitmod_bans)")[1] ~= nil
		return { files = todo, data = data }      -- with_db passes one value on
	end)
end

local function import_all(force, dry)
	local list = cvar("nml_import", "")
	if list == "" then
		return 0
	end
	if not sha1_hex then
		log("import needs Lua 5.3 or newer: skipped")
		return 0
	end
	local done = 0
	with_env(function(env)
		local todo = import_todo(env, list, force)
		if #todo.files == 0 then
			return
		end
		if todo.data and not dry then
			local copy, err = backup_bridge()
			if not copy then
				log("import: no backup of the bridge (" .. tostring(err) .. "): nothing imported")
				return
			end
			log("import: bridge backed up to " .. copy)
		end
		with_db(env, paths.bridge, function(bridge)
			for _, path in ipairs(todo.files) do
				local ok, msg = pcall(import_file, env, bridge, path, dry)
				log(string.format("import %s: %s", path, ok and msg or ("failed: " .. tostring(msg))))
				done = done + (ok and 1 or 0)
			end
		end)
	end)
	return done
end

-- --------------------------------------------------------------------------
-- WolfAdmin side (bans, mutes, levels)
-- --------------------------------------------------------------------------

local function open_wolfadmin(env)
	if not paths.wolfadmin or not file_exists(paths.wolfadmin) then
		return nil
	end
	local con = open_db(env, paths.wolfadmin)
	if not has_table(con, "player") or not has_table(con, "ban") then
		con:close()
		return nil
	end
	return con
end

local function wa_player(wa, cl_guid, ip)
	local p = rows(wa, "SELECT id, level_id FROM player WHERE guid = " .. sql_str(cl_guid))[1]
	if p then
		return int(p.id), int(p.level_id)
	end
	exec(wa, string.format("INSERT INTO player (guid, ip, level_id, lastseen, seen) VALUES (%s, %s, 0, %d, 0)",
		sql_str(cl_guid), sql_str(is_ip(ip) and ip or "0.0.0.0"), os.time()))
	p = rows(wa, "SELECT id, level_id FROM player WHERE guid = " .. sql_str(cl_guid))[1]
	return int(p.id), int(p.level_id)
end

local function wa_invoker(wa, fallback)
	-- the WolfAdmin console player (id 1) issues imported bans when it exists
	return #rows(wa, "SELECT id FROM player WHERE id = 1") > 0 and 1 or fallback
end

local function ban_text(b)
	local text = "N!tmod: " .. ((b.reason and b.reason ~= "") and b.reason or "no reason given")
	if b.issuer and b.issuer ~= "" then
		text = text .. " (by " .. b.issuer:gsub("%^.", "") .. ")"
	end
	return text
end

local function refuse_text(b)
	local expires = int(b.expires, 0)
	return "\n\nYou are banned (N!tmod ban carried over).\nReason: "
		.. ((b.reason and b.reason ~= "") and b.reason or "none given")
		.. "\nExpires: " .. (expires == 0 and "never" or os.date("%Y-%m-%d %H:%M", expires))
end

-- put one bridge ban or mute into WolfAdmin; returns true when written
local function transfer(wa, b, cl_guid, ip)
	local now = os.time()
	local expires = int(b.expires, 0)
	if expires == 0 then
		expires = FOREVER
	end
	local pid = wa_player(wa, cl_guid, ip)
	local inv = wa_invoker(wa, pid)
	if b.kind == "ban" then
		exec(wa, string.format("INSERT INTO ban (victim_id, invoker_id, issued, expires, duration, reason) "
			.. "VALUES (%d, %d, %d, %d, %d, %s)", pid, inv, now, expires, expires - now, sql_str(ban_text(b))))
	else
		exec(wa, string.format("INSERT INTO mute (victim_id, invoker_id, type, issued, expires, duration, reason) "
			.. "VALUES (%d, %d, %d, %d, %d, %d, %s)", pid, inv, MUTE_ALL, now, expires, expires - now,
			sql_str(ban_text(b))))
	end
	return true
end

local function level_map()
	local map = {}
	for from, to in cvar("nml_levels", ""):gmatch("(%-?%d+)%s*:%s*(%-?%d+)") do
		map[tonumber(from)] = tonumber(to)
	end
	return next(map) and map or nil
end

-- the highest WolfAdmin level the level map gives these n_guids, or nil
local function mapped_level(bridge, map, n_guids)
	local best
	for _, g in ipairs(n_guids) do
		local u = rows(bridge, "SELECT n_guid, level FROM nitmod_users WHERE n_guid = " .. sql_str(g))[1]
		local to = u and map[int(u.level, 0)]
		if to and (not best or to > best) then
			best = to
		end
	end
	return best
end

-- raise the player's WolfAdmin level to `level` when that level exists and is higher; returns true when raised
local function raise_level(wa, cl_guid, ip, level, why)
	if not level or #rows(wa, string.format("SELECT id FROM level WHERE id = %d", level)) == 0 then
		return false
	end
	local pid, cur = wa_player(wa, cl_guid, ip)
	if cur >= level then
		return false
	end
	exec(wa, string.format("UPDATE player SET level_id = %d WHERE id = %d", level, pid))
	log(string.format("%s WolfAdmin level %d -> %d (%s)", cl_guid, cur, level, why))
	return true
end

-- does WolfAdmin know this level, and is it above the player's current one?
local function would_raise(wa, cl_guid, level)
	if not level or #rows(wa, string.format("SELECT id FROM level WHERE id = %d", level)) == 0 then
		return false
	end
	local p = rows(wa, "SELECT id, level_id FROM player WHERE guid = " .. sql_str(cl_guid))[1]
	return not p or int(p.level_id) < level
end

-- Levels from the links just applied. A link an admin made or approved (trusted) raises the level at
-- once. A link approved automatically by IP only records the level in level_grant, where it waits for
-- nml_approvelevel (unless nml_autoLevels is 1). Returns "raised", "waiting" or nil.
local function apply_level(wa, bridge, cl_guid, ip, done)
	local map = level_map()
	if not map or #done.n_guids == 0 then
		return nil
	end
	local auto_ok = cvar("nml_autoLevels", "0") == "1"
	local trusted = auto_ok and done.n_guids or done.trusted
	local result = raise_level(wa, cl_guid, ip, mapped_level(bridge, map, trusted), "N!tmod level map") and "raised" or nil
	local best = mapped_level(bridge, map, done.n_guids)
	if not auto_ok and would_raise(wa, cl_guid, best) then
		local old = rows(bridge, "SELECT status, level FROM level_grant WHERE cl_guid = " .. sql_str(cl_guid))[1]
		-- an admin's rejection stands; a higher level than one waiting or given before waits anew
		if not old or ((old.status == "pending" or old.status == "applied") and int(old.level) < best) then
			exec(bridge, string.format("INSERT OR REPLACE INTO level_grant (cl_guid, level, status) VALUES (%s, %d, "
				.. "'pending')", sql_str(cl_guid), best))
			log(string.format("%s WolfAdmin level %d waits for an admin (link approved by IP): nml_approvelevel %s",
				cl_guid, best, cl_guid))
			result = result or "waiting"
		elseif old.status == "pending" then
			result = result or "waiting"
		end
	end
	return result
end

-- levels an admin approved with nml_approvelevel: given on the player's next connect
local function apply_level_grant(wa, bridge, cl_guid, ip)
	local g = rows(bridge, "SELECT status, level FROM level_grant WHERE cl_guid = " .. sql_str(cl_guid)
		.. " AND status = 'approved'")[1]
	if not g then
		return false
	end
	local raised = raise_level(wa, cl_guid, ip, int(g.level), "N!tmod level, approved by an admin")
	exec(bridge, "UPDATE level_grant SET status = 'applied', decided = coalesce(decided, CURRENT_TIMESTAMP) "
		.. "WHERE cl_guid = " .. sql_str(cl_guid))
	return raised
end

-- --------------------------------------------------------------------------
-- per-connect work
-- --------------------------------------------------------------------------

-- the n_guids behind the player's nm_link hashes: { {n_guid=, ip=}, ... }
local function resolve_hashes(bridge, hashes)
	local found = {}
	for hash in hashes:gmatch("[^,]+") do
		if is_hex(hash, 40) then
			local u = rows(bridge, "SELECT n_guid, ip FROM nitmod_users WHERE link_hash = " .. sql_str(hash))[1]
			if u and is_nguid(u.n_guid) then
				found[#found + 1] = u
			end
		end
	end
	return found
end

-- A claim from the player's own userinfo. method 'userinfo:<policy>' marks a link approved automatically
-- (its level waits for an admin); 'userinfo' a claim that waited for an admin.
local function claim(bridge, cl_guid, users, ip, policy, notes)
	local days = int(cvar("nml_pendingDays", "7"), 7)
	for _, user in ipairs(users) do
		local link = rows(bridge, string.format("SELECT cl_guid, status, CASE WHEN %d > 0 AND created < "
			.. "datetime('now', '-%d days') THEN 1 ELSE 0 END AS old FROM guid_link WHERE n_guid = %s",
			days, days, sql_str(user.n_guid)))[1]
		local auto = policy == "always" or (policy == "ip" and user.ip ~= nil and user.ip == ip)
		local status = auto and "approved" or "pending"
		local method = auto and ("userinfo:" .. policy) or "userinfo"
		local who = acct(bridge, user.n_guid)
		-- a claim waiting for an admin does not lock the account: one that auto-approves replaces it,
		-- and so does any claim once it has waited nml_pendingDays
		local stale = link and link.cl_guid ~= cl_guid and link.status == "pending" and (auto or int(link.old) == 1)
		if not link or stale then
			exec(bridge, string.format("INSERT OR REPLACE INTO guid_link (n_guid, cl_guid, method, status) "
				.. "VALUES (%s, %s, %s, %s)", sql_str(user.n_guid), sql_str(cl_guid), sql_str(method), sql_str(status)))
			log(string.format("%s claims N!tmod account %s (%s)%s", cl_guid, who, status,
				stale and (", replaces the waiting claim of " .. link.cl_guid) or ""))
			if status == "pending" then
				notes[#notes + 1] = "your N!tmod XP waits for an admin to approve the link"
			end
		elseif link.cl_guid == cl_guid and link.status == "pending" and auto then
			exec(bridge, string.format("UPDATE guid_link SET status = 'approved', method = %s WHERE n_guid = %s",
				sql_str(method), sql_str(user.n_guid)))
			log(string.format("%s claims N!tmod account %s again, now from its IP (approved)", cl_guid, who))
		elseif link.cl_guid ~= cl_guid then
			log(string.format("%s claims N!tmod account %s, already %s by %s: ignored", cl_guid, who,
				link.status == "pending" and "claimed" or "linked", link.cl_guid))
			notes[#notes + 1] = link.status == "pending"
				and "that N!tmod account has a claim waiting for an admin; ask an admin"
				or "that N!tmod account is linked to another player; ask an admin"
		end
	end
end

-- write the XP of all approved links of this cl_guid into etl.db; returns { xp =, n_guids =, trusted = } or nil
-- (trusted: the n_guids whose link an admin made or approved, not approved automatically)
local function apply_xp(bridge, etl, cl_guid, how)
	local found = rows(bridge, "SELECT u.n_guid, u.xp0, u.xp1, u.xp2, u.xp3, u.xp4, u.xp5, u.xp6, l.method FROM guid_link l "
		.. "JOIN nitmod_users u USING (n_guid) WHERE l.cl_guid = " .. sql_str(cl_guid) .. " AND l.status = 'approved'")
	if #found == 0 then
		return nil
	end
	local nitmod, any, n_guids, trusted = {}, false, {}, {}
	for _, r in ipairs(found) do
		n_guids[#n_guids + 1] = r.n_guid
		if not tostring(r.method or ""):match("^userinfo:") then
			trusted[#trusted + 1] = r.n_guid
		end
	end
	for i = 1, NSKILLS do
		nitmod[i] = 0
		for _, r in ipairs(found) do
			nitmod[i] = math.max(nitmod[i], int(r["xp" .. (i - 1)], 0))
		end
		any = any or nitmod[i] > 0
	end
	local old = rows(etl, "SELECT hex(skills) AS s FROM xpsave_users WHERE guid = " .. sql_str(cl_guid))[1]
	if old then
		exec(etl, "UPDATE xpsave_users SET skills = " .. ints_to_blob(merge(hex_to_ints(old.s), nitmod, how))
			.. ", updated = CURRENT_TIMESTAMP WHERE guid = " .. sql_str(cl_guid))
	elseif any then
		exec(etl, "INSERT INTO xpsave_users (guid, skills, medals, created, updated) VALUES ("
			.. sql_str(cl_guid) .. ", " .. ints_to_blob(nitmod) .. ", " .. ints_to_blob({})
			.. ", CURRENT_TIMESTAMP, CURRENT_TIMESTAMP)")
	end
	exec(bridge, "UPDATE guid_link SET status = 'applied', applied = CURRENT_TIMESTAMP WHERE cl_guid = "
		.. sql_str(cl_guid) .. " AND status = 'approved'")
	log(string.format("%s gets N!tmod XP %s (merge %s)", cl_guid, table.concat(nitmod, ","), how))
	return { xp = nitmod, n_guids = n_guids, trusted = trusted }
end

local function in_list(list)
	local q = {}
	for _, v in ipairs(list) do
		q[#q + 1] = sql_str(v)
	end
	return "(" .. table.concat(q, ", ") .. ")"
end

-- running bridge bans/mutes for these n_guids (and this IP for bans of unlinked players)
local function running(bridge, n_guids, ip, kind, state)
	local where = {}
	if #n_guids > 0 then
		where[#where + 1] = "n_guid IN " .. in_list(n_guids)
	end
	if ip and kind == "ban" and cvar("nml_ipBans", "1") ~= "0" and is_ip(ip) then
		where[#where + 1] = "ip = " .. sql_str(ip)
	end
	if #where == 0 then
		return {}
	end
	return rows(bridge, string.format("SELECT kind, n_guid, ip, made, reason, expires, issuer, cl_guid "
		.. "FROM nitmod_bans WHERE kind = %s AND state = %s AND (expires = 0 OR expires > %d) AND (%s)",
		sql_str(kind), sql_str(state or "active"), os.time(), table.concat(where, " OR ")))
end

local function mark(bridge, b, state, cl_guid)
	exec(bridge, string.format("UPDATE nitmod_bans SET state = %s, cl_guid = %s WHERE kind = %s AND n_guid = %s "
		.. "AND ip = %s AND made = %s", sql_str(state), sql_str(cl_guid), sql_str(b.kind), sql_str(b.n_guid),
		sql_str(b.ip), sql_str(b.made)))
end

-- does WolfAdmin already hold a running mute for this cl_guid?
local function wa_muted(wa, cl_guid)
	return #rows(wa, string.format("SELECT m.id AS id FROM mute m JOIN player p ON p.id = m.victim_id "
		.. "WHERE p.guid = %s AND m.expires > %d", sql_str(cl_guid), os.time())) > 0
end

-- mute evasion: a player presenting the nkey of a muted account that is not linked to them (a new etkey)
-- gets the mute too. The bridge row stays as it is, so the account's own player still gets it as well.
local function copy_mute(bridge, wa, cl_guid, ip, claimed, is_linked)
	local others = {}
	for _, u in ipairs(claimed) do
		if not is_linked[u.n_guid] then
			others[#others + 1] = u.n_guid
		end
	end
	if #others == 0 or wa_muted(wa, cl_guid) then
		return
	end
	for _, state in ipairs({ "active", "transferred" }) do
		for _, b in ipairs(running(bridge, others, nil, "mute", state)) do
			transfer(wa, b, cl_guid, ip)
			log(string.format("%s: holds the nkey of N!tmod account %s, muted on N!tmod: mute copied to WolfAdmin", cl_guid,
					acct(bridge, b.n_guid)))
			return
		end
	end
end

-- bans and mutes: returns a refusal text when the player must not join
local function sanctions(bridge, wa, cl_guid, ip, claimed)
	if cvar("nml_bans", "1") == "0" then
		return nil
	end
	local linked = {}
	for _, r in ipairs(rows(bridge, "SELECT n_guid FROM guid_link WHERE cl_guid = " .. sql_str(cl_guid)
			.. " AND status IN ('approved', 'applied')")) do
		linked[#linked + 1] = r.n_guid
	end
	local all = {}
	for _, g in ipairs(linked) do
		all[#all + 1] = g
	end
	for _, u in ipairs(claimed) do
		all[#all + 1] = u.n_guid      -- the player holds that nkey, linked or not
	end
	local is_linked = {}
	for _, g in ipairs(linked) do
		is_linked[g] = true
	end
	local refuse
	for _, b in ipairs(running(bridge, all, ip, "ban")) do
		if wa and is_linked[b.n_guid] then
			transfer(wa, b, cl_guid, ip)
			mark(bridge, b, "transferred", cl_guid)
			log(string.format("%s: N!tmod ban of account %s moved to WolfAdmin", cl_guid, acct(bridge, b.n_guid)))
		else
			log(string.format("%s refused: N!tmod ban (account %s, ip %s)", cl_guid, acct(bridge, b.n_guid),
				b.ip ~= "" and b.ip or "-"))
		end
		refuse = refuse or refuse_text(b)
	end
	-- a ban already in WolfAdmin belongs to one cl_guid; WolfAdmin enforces (and lifts) it there.
	-- Anyone else who presents that banned nkey is refused here.
	local held = {}
	for _, u in ipairs(claimed) do
		held[#held + 1] = u.n_guid
	end
	for _, b in ipairs(running(bridge, held, nil, "ban", "transferred")) do
		if b.cl_guid ~= cl_guid then
			log(string.format("%s refused: holds the nkey of N!tmod account %s, banned on %s", cl_guid,
					acct(bridge, b.n_guid), tostring(b.cl_guid)))
			refuse = refuse or refuse_text(b)
		end
	end
	for _, b in ipairs(running(bridge, linked, nil, "mute")) do
		if wa then
			transfer(wa, b, cl_guid, ip)
			mark(bridge, b, "transferred", cl_guid)
			log(string.format("%s: N!tmod mute of account %s moved to WolfAdmin", cl_guid, acct(bridge, b.n_guid)))
		end
	end
	if wa then
		copy_mute(bridge, wa, cl_guid, ip, claimed, is_linked)
	end
	return refuse
end

-- true when the player sent nm_link and every account behind it is applied to this cl_guid: the hash has done
-- its job here, and keeping it in the userinfo only shows it to every other server (see METHODOLOGY.md, nkey)
local function done_linking(bridge, cl_guid, claimed)
	if #claimed == 0 then
		return false
	end
	for _, u in ipairs(claimed) do
		local link = rows(bridge, "SELECT cl_guid, status FROM guid_link WHERE n_guid = " .. sql_str(u.n_guid))[1]
		if not link or link.cl_guid ~= cl_guid or link.status ~= "applied" then
			return false
		end
	end
	return true
end

local function on_connect(clientNum)
	local ui = et.trap_GetUserinfo(clientNum)
	local cl_guid = string.upper(et.Info_ValueForKey(ui, "cl_guid") or "")
	if not is_hex(cl_guid, 32) then
		return nil
	end
	local hashes = string.upper(et.Info_ValueForKey(ui, "nm_link") or ""):sub(1, 200)
	local ip = strip_port(et.Info_ValueForKey(ui, "ip"))
	local notes, refuse = {}, nil

	with_env(function(env)
		with_db(env, paths.bridge, function(bridge)
			local claimed = resolve_hashes(bridge, hashes)
			claim(bridge, cl_guid, claimed, ip, cvar("nml_autoApprove", "ip"), notes)
			local wa = open_wolfadmin(env)
			local ok, err = pcall(function()
				refuse = sanctions(bridge, wa, cl_guid, ip, claimed)
				if refuse then
					return              -- XP stays approved and is applied once the ban is gone
				end
				local done = with_db(env, paths.etl, function(etl)
					return apply_xp(bridge, etl, cl_guid, cvar("nml_merge", "max"))
				end)
				local level
				if done then
					notes[#notes + 1] = "your N!tmod XP has been carried over"
					level = wa and apply_level(wa, bridge, cl_guid, ip, done)
				end
				if wa and apply_level_grant(wa, bridge, cl_guid, ip) then
					level = "raised"
				end
				if level == "raised" then
					notes[#notes + 1] = "your N!tmod admin level has been carried over"
				elseif level == "waiting" then
					notes[#notes + 1] = "your N!tmod admin level waits for an admin"
				end
				if done_linking(bridge, cl_guid, claimed) then
					notes[#notes + 1] = "you are linked and no longer need nm_link: run set_nmlink with -Remove "
						.. "(or --remove), as every server you join sees it"
				end
			end)
			if wa then
				wa:close()
			end
			if not ok then
				error(err, 0)
			end
		end)
	end)
	if #notes > 0 then
		notice[clientNum] = table.concat(notes, "; ")
	end
	return refuse
end

-- --------------------------------------------------------------------------
-- server console commands
-- --------------------------------------------------------------------------

local function bridge_do(fn)
	return with_env(function(env)
		return with_db(env, paths.bridge, function(bridge)
			ensure_schema(bridge)
			return fn(bridge, env)
		end)
	end)
end

local function set_status(arg, status)
	bridge_do(function(bridge)
		local n_guid = account_arg(bridge, arg)
		if not n_guid then
			say("usage: nml_" .. (status == "approved" and "approve" or "reject") .. " <n_guid|#number>")
			return
		end
		local who = acct(bridge, n_guid)
		local link = rows(bridge, "SELECT cl_guid, status FROM guid_link WHERE n_guid = " .. sql_str(n_guid))[1]
		if not link then
			say("no link for N!tmod account " .. who)
		elseif link.status == "applied" then
			say("N!tmod account " .. who .. " is already applied to " .. link.cl_guid)
		else
			-- approved by an admin: no longer counts as approved automatically (its level is given at once)
			exec(bridge, string.format("UPDATE guid_link SET status = %s, method = CASE WHEN %s = 'approved' AND method "
				.. "LIKE 'userinfo:%%' THEN 'userinfo' ELSE method END WHERE n_guid = %s", sql_str(status),
				sql_str(status), sql_str(n_guid)))
			say(string.format("N!tmod account %s -> %s: %s%s", who, link.cl_guid, status, status == "approved"
				and " (XP is written on the player's next connect)" or " (nml_link can link it to another cl_guid)"))
		end
	end)
end

local function set_level_status(cl_guid, status)
	cl_guid = string.upper(cl_guid or "")
	if not is_hex(cl_guid, 32) then
		say("usage: nml_" .. (status == "approved" and "approvelevel" or "rejectlevel") .. " <cl_guid>")
		return
	end
	bridge_do(function(bridge)
		local g = rows(bridge, "SELECT status, level FROM level_grant WHERE cl_guid = " .. sql_str(cl_guid))[1]
		if not g then
			say("no level waits for " .. cl_guid)
		elseif g.status == "applied" then
			say(string.format("%s already has WolfAdmin level %d from N!tmod", cl_guid, int(g.level)))
		else
			exec(bridge, string.format("UPDATE level_grant SET status = %s, decided = CURRENT_TIMESTAMP WHERE cl_guid = %s",
				sql_str(status), sql_str(cl_guid)))
			say(string.format("%s WolfAdmin level %d: %s%s", cl_guid, int(g.level), status,
				status == "approved" and " (given on the player's next connect)" or ""))
		end
	end)
end

local commands = {}

function commands.nml_status()
	bridge_do(function(bridge)
		local function count(sql)
			local r = rows(bridge, sql)[1]
			return r and int(r[1] or r.c, 0) or 0
		end
		say(string.format("%s %s: bridge %s", MODNAME, VERSION, paths.bridge))
		say(string.format("  N!tmod users %d, links %d (pending %d, approved %d, applied %d, rejected %d)",
			count("SELECT count(*) AS c FROM nitmod_users"), count("SELECT count(*) AS c FROM guid_link"),
			count("SELECT count(*) AS c FROM guid_link WHERE status = 'pending'"),
			count("SELECT count(*) AS c FROM guid_link WHERE status = 'approved'"),
			count("SELECT count(*) AS c FROM guid_link WHERE status = 'applied'"),
			count("SELECT count(*) AS c FROM guid_link WHERE status = 'rejected'")))
		say(string.format("  bans/mutes running %d, moved to WolfAdmin %d, lifted %d",
			count(string.format("SELECT count(*) AS c FROM nitmod_bans WHERE state = 'active' AND (expires = 0 OR expires > %d)", os.time())),
			count("SELECT count(*) AS c FROM nitmod_bans WHERE state = 'transferred'"),
			count("SELECT count(*) AS c FROM nitmod_bans WHERE state = 'lifted'")))
		for _, r in ipairs(rows(bridge, "SELECT path, imported, users, bans, mutes FROM import_log ORDER BY imported, path")) do
			say(string.format("  imported %s at %s: %s users, %s bans, %s mutes", r.path, r.imported,
				tostring(r.users), tostring(r.bans), tostring(r.mutes)))
		end
		say("  WolfAdmin db " .. (paths.wolfadmin and file_exists(paths.wolfadmin) and paths.wolfadmin or "not used"))
	end)
end

function commands.nml_pending()
	bridge_do(function(bridge)
		local list = rows(bridge, "SELECT l.n_guid, l.cl_guid, l.created, u.name, u.ip FROM guid_link l "
			.. "LEFT JOIN nitmod_users u USING (n_guid) WHERE l.status = 'pending' ORDER BY l.created")
		for _, r in ipairs(list) do
			say(string.format("  link  %s -> %s  %s  last N!tmod ip %s  (%s)", acct(bridge, r.n_guid), r.cl_guid,
				tostring(r.name or "?"), tostring(r.ip or "?"), r.created))
		end
		local levels = rows(bridge, "SELECT cl_guid, level, created FROM level_grant WHERE status = 'pending' ORDER BY created")
		for _, r in ipairs(levels) do
			say(string.format("  level %s -> WolfAdmin level %d  (link approved by IP, %s)", r.cl_guid, int(r.level),
				r.created))
		end
		say(string.format("%d link(s) pending: nml_approve or nml_reject <#number|n_guid>; %d level(s) pending: "
			.. "nml_approvelevel or nml_rejectlevel <cl_guid>", #list, #levels))
	end)
end

function commands.nml_approve(a)
	set_status(a[1], "approved")
end

function commands.nml_reject(a)
	set_status(a[1], "rejected")
end

function commands.nml_approvelevel(a)
	set_level_status(a[1], "approved")
end

function commands.nml_rejectlevel(a)
	set_level_status(a[1], "rejected")
end

function commands.nml_link(a)
	local cl_guid = string.upper(a[2] or "")
	bridge_do(function(bridge)
		local n_guid = account_arg(bridge, a[1])
		if not n_guid or not is_hex(cl_guid, 32) then
			say("usage: nml_link <n_guid|#number> <cl_guid>")
			return
		end
		local who = acct(bridge, n_guid)
		local link = rows(bridge, "SELECT cl_guid, status FROM guid_link WHERE n_guid = " .. sql_str(n_guid))[1]
		if link and link.status ~= "rejected" then
			say(string.format("N!tmod account %s is already linked to %s (%s); nml_reject it first", who, link.cl_guid,
				link.status))
			return
		end
		if who == "#?" then
			say("warning: that n_guid is not in the bridge (no XP to carry over yet)")
		end
		-- a rejected link is replaced
		exec(bridge, string.format("INSERT OR REPLACE INTO guid_link (n_guid, cl_guid, method, status) VALUES (%s, %s, "
			.. "'console', 'approved')", sql_str(n_guid), sql_str(cl_guid)))
		say(string.format("N!tmod account %s -> %s approved (XP is written on the player's next connect)", who, cl_guid))
	end)
end

function commands.nml_banlist()
	bridge_do(function(bridge)
		local list = rows(bridge, string.format("SELECT kind, n_guid, ip, name, reason, expires, state, cl_guid "
			.. "FROM nitmod_bans WHERE state != 'lifted' AND (expires = 0 OR expires > %d) ORDER BY kind, name", os.time()))
		for _, r in ipairs(list) do
			say(string.format("  %-4s %-11s %s  %s  ip %s  expires %s  %s%s", r.kind, r.state,
				acct(bridge, r.n_guid), (tostring(r.name or "?"):gsub("%^.", "")), r.ip ~= "" and r.ip or "-",
				int(r.expires, 0) == 0 and "never" or os.date("%Y-%m-%d", int(r.expires)),
				tostring(r.reason or ""), r.cl_guid and (" -> " .. r.cl_guid) or ""))
		end
		say(string.format("%d running; nml_lift <#number|n_guid|ip> lifts one here", #list))
	end)
end

function commands.nml_lift(a)
	local key = a[1] or ""
	bridge_do(function(bridge)
		local n_guid = account_arg(bridge, key)
		if not n_guid and (key:sub(1, 1) == "#" or not is_ip(key)) then
			say("usage: nml_lift <#number|n_guid|ip>")
			return
		end
		exec(bridge, string.format("UPDATE nitmod_bans SET state = 'lifted' WHERE %s = %s AND state != 'lifted'",
			n_guid and "n_guid" or "ip", sql_str(n_guid or key)))
		say("lifted the N!tmod bans and mutes of " .. (n_guid and ("N!tmod account " .. acct(bridge, n_guid)) or key)
			.. " in the bridge (copies already in WolfAdmin: also use !unban / !unmute)")
	end)
end

function commands.nml_importnow(a)
	local opt = {}
	for _, v in ipairs(a) do
		opt[string.lower(v)] = true
	end
	local n = import_all(opt.force, opt.dry)
	if opt.dry then
		say(string.format("dry run: %d N!tmod database(s) read, nothing written (see the log)", n))
	else
		say(string.format("%d N!tmod database(s) imported (see the log); files imported before are skipped "
			.. "unless you use: nml_importnow force", n))
	end
end

-- --------------------------------------------------------------------------
-- ET:Legacy callbacks
-- --------------------------------------------------------------------------

local function init()
	initialized = true
	et.RegisterModname(MODNAME .. " " .. VERSION)
	paths = nil
	if not luasql_ok then
		log("luasql.sqlite3 is not available in this build: module idle")
		return
	end
	if tonumber(cvar("db_mode", "2")) ~= 2 then
		log("needs db_mode 2 (etl.db on disk): module idle")
		return
	end
	local home = cvar("fs_homepath", ".")
	local mod = join(home, cvar("fs_game", "legacy"))
	local wa = cvar("nml_wolfadmin", "wolfadmin.db")
	paths = {
		etl = join(home, cvar("db_uri", "etl.db")),
		bridge = join(mod, cvar("nml_bridge", "nitmod_import.sqlite")),
		wolfadmin = (wa ~= "" and wa ~= "0") and join(mod, wa) or nil,
	}
	log(string.format("%s: bridge %s, etl.db %s, WolfAdmin %s, autoApprove %s, merge %s, levels %s", VERSION,
		paths.bridge, paths.etl, paths.wolfadmin or "off", cvar("nml_autoApprove", "ip"), cvar("nml_merge", "max"),
		cvar("nml_levels", "") ~= "" and cvar("nml_levels", "") or "off"))
	if tonumber(cvar("g_xpSave", "0")) == 0 then
		log("note: g_xpSave is 0, imported XP is only loaded in campaign mode")
	end
	local ok, err = pcall(function()
		bridge_do(function() end)          -- creates the bridge and its tables when missing
		import_all(false)
	end)
	if not ok then
		log("init: " .. tostring(err))
	end
end

function et_InitGame(levelTime, randomSeed, restart)
	init()
end

function et_ClientConnect(clientNum, firstTime, isBot)
	notice[clientNum] = nil
	if not initialized then
		init()                      -- loaded by lua_restart, which does not call et_InitGame
	end
	if paths and firstTime == 1 and isBot ~= 1 then
		local ok, result = pcall(on_connect, clientNum)
		if not ok then
			log("error for client " .. clientNum .. ": " .. tostring(result))
		elseif result then
			return result
		end
	end
	return nil
end

function et_ClientBegin(clientNum)
	if notice[clientNum] then
		et.trap_SendServerCommand(clientNum, "chat \"^7N^1!^7tmod: ^3" .. notice[clientNum] .. "\"")
		notice[clientNum] = nil
	end
end

function et_ClientDisconnect(clientNum)
	notice[clientNum] = nil
end

function et_ConsoleCommand(command)
	local name = string.lower(et.trap_Argv(0) or "")
	local fn = commands[name]
	if not fn then
		return 0
	end
	if not initialized then
		init()
	end
	if not paths then
		say(MODNAME .. " is idle (see the log)")
		return 1
	end
	local args = {}
	for i = 1, et.trap_Argc() - 1 do
		args[i] = et.trap_Argv(i)
	end
	local ok, err = pcall(fn, args)
	if not ok then
		say(name .. " failed: " .. tostring(err))
	end
	return 1
end
