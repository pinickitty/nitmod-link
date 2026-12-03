-- luasql_compat.lua - makes eGmod's luasql.sqlite3 answer like stock luasql, for WolfAdmin.
--
-- eGmod's qagame ships a newer luasql that steps the first row inside execute(). For a
-- query that finds nothing, the first fetch then returns one row of NULLs instead of nil.
-- In "a" mode that row is an empty table: WolfAdmin's getPlayer(), getBanByPlayer(),
-- getMuteByPlayer() and the like take it for a real row, so a new player is never added
-- and the ban check fails on a nil id. This wrapper turns such a row back into nil.
-- Every WolfAdmin table has a NOT NULL id, so no real row is ever empty.
--
-- Install: legacy_eg/luascripts/wolfadmin/db/luasql_compat.lua, and in db/sqlite3.lua replace
--     local luasql = require "luasql.sqlite3"
-- with
--     local luasql = wolfa_requireModule("db.luasql_compat")
-- On a stock ET:Legacy luasql the wrapper changes nothing.

local real = require "luasql.sqlite3"

local function forward(obj, wrapped)
	-- methods not wrapped below go to the real object
	return setmetatable(wrapped, {
		__index = function(_, key)
			local value = obj[key]
			if type(value) == "function" then
				return function(_, ...)
					return value(obj, ...)
				end
			end
			return value
		end,
	})
end

local function wrap_cursor(cur)
	return forward(cur, {
		fetch = function(_, tbl, mode)
			if tbl == nil then
				return cur:fetch()
			end
			local row = cur:fetch(tbl, mode)
			if type(row) == "table" and next(row) == nil then
				return nil          -- the all-NULL row of an empty result
			end
			return row
		end,
	})
end

local function wrap_connection(con)
	return forward(con, {
		execute = function(_, sql, ...)
			local cur, err = con:execute(sql, ...)
			if cur ~= nil and type(cur) ~= "number" then
				return wrap_cursor(cur)
			end
			return cur, err
		end,
	})
end

local function wrap_environment(env)
	return forward(env, {
		connect = function(_, ...)
			local con, err = env:connect(...)
			if not con then
				return nil, err
			end
			return wrap_connection(con)
		end,
	})
end

return {
	sqlite3 = function(...)
		local env, err = real.sqlite3(...)
		if not env then
			return nil, err
		end
		return wrap_environment(env)
	end,
}
