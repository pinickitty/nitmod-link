-- Mock of the ET:Legacy Lua API: just what nitmod_link.lua uses.
-- PHANTOM=1 also imitates eGmod's luasql, which returns one all-NULL row for a query without result.
local M = {}

M.cvars = {}
M.userinfo = {}
M.sent = {}
M.argv = {}

et = {}
function et.G_LogPrint(s) io.write("[log] " .. s) end
function et.G_Print(s) io.write("[con] " .. s) end
function et.RegisterModname(s) print("[modname] " .. s) end
function et.trap_Cvar_Get(n) return M.cvars[n] or "" end
function et.trap_GetUserinfo(c) return M.userinfo[c] or "" end
function et.trap_Argc() return #M.argv end
function et.trap_Argv(i) return M.argv[i + 1] or "" end
function et.Info_ValueForKey(ui, key)
	for k, v in ui:gmatch("\\([^\\]*)\\([^\\]*)") do
		if k == key then return v end
	end
	return ""
end
function et.trap_SendServerCommand(c, s) M.sent[#M.sent + 1] = c .. ": " .. s end

function M.install_phantom()
	local real = require("luasql.sqlite3")
	local function wrap_cursor(cur)
		local state = "fresh"
		return {
			fetch = function(_, t, mode)
				if state == "done" then return nil end
				local r = cur:fetch(t, mode)
				if r == nil then
					local phantom = state == "fresh"
					state = "done"
					if phantom then return t or {} end
				else
					state = "rows"
				end
				return r
			end,
			close = function() if state ~= "done" then return cur:close() end return false end,
		}
	end
	local function wrap_con(con)
		return {
			execute = function(_, sql)
				local cur, err = con:execute(sql)
				if type(cur) == "userdata" then return wrap_cursor(cur) end
				return cur, err
			end,
			close = function() return con:close() end,
			escape = function(_, s) return con:escape(s) end,
		}
	end
	package.loaded["luasql.sqlite3"] = { sqlite3 = function()
		local env = real.sqlite3()
		return {
			connect = function(_, path)
				local c, e = env:connect(path)
				if not c then return nil, e end
				return wrap_con(c)
			end,
			close = function() return env:close() end,
		}
	end }
	print("[mode] phantom NULL rows on empty results (eGmod luasql)")
end

function M.console(line)
	M.argv = {}
	for w in line:gmatch("%S+") do M.argv[#M.argv + 1] = w end
	print("== console: " .. line)
	assert(et_ConsoleCommand(line) == 1, "command not handled: " .. line)
end

-- returns the refusal text or nil
function M.connect(c, ui, first)
	M.userinfo[c] = ui
	local r = et_ClientConnect(c, first, 0)
	print(string.format("-- connect %d first=%d -> %s", c, first, r and ("REFUSED: " .. r:gsub("\n", " | ")) or "ok"))
	if not r then et_ClientBegin(c) end
	return r
end

function M.ui(guid, ip, link)
	return "\\name\\p\\cl_guid\\" .. guid .. "\\ip\\" .. ip .. ":27960" .. (link and ("\\nm_link\\" .. link) or "")
end

return M
