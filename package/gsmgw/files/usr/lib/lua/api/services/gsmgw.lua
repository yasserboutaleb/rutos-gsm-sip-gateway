-- WebUI REST API module of the gsmgw web page (RutOS 7.24, RUT951). Pattern: vuci-app-example-api
-- of the Teltonika RUT9M SDK (FunctionService). Route: usr/share/vuci/path.d/gsmgw.json;
-- permissions: usr/share/rpcd/acl.d/gsmgw.json (group services/gsmgw).
--
--   POST /api/gsmgw/actions/call   {"data": {"method": "<method>", "args": "<base64 of a JSON object>"}}
--
-- The arguments travel in base64: the API's default validation of a text value refuses
-- ` ; , " and spaces ("Value can not contain `;,\" or space."), so a JSON object cannot be sent as is
-- (RUT951, r150: every call with arguments was refused). base64 also carries UTF-8 text unchanged.
-- Runs as the user "uhttpd", after the API has checked the session (bearer token of /api/login)
-- and its permissions. Hands the call to the ubus object "gsmgw" (service gsmgw-api, run as root),
-- whose API script validates every argument. The reply of the method is returned as "data".
local FunctionService = require("api/FunctionService")
local ubus = require("ubus")
local jsonc = require("luci.jsonc")

local Gateway = FunctionService:new()

-- base64 decoding (standard alphabet, padding optional); nil if the text is not base64.
-- Plain Lua 5.1 / LuaJIT arithmetic, no library needed.
local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local B64V = {}
for i = 1, 64 do B64V[B64:sub(i, i)] = i - 1 end
local function b64decode(s)
	s = s:gsub("=+$", "")
	if s:find("[^%w%+/]") or #s % 4 == 1 then return nil end
	local out, acc, bits = {}, 0, 0
	for i = 1, #s do
		acc = acc * 64 + B64V[s:sub(i, i)]
		bits = bits + 6
		if bits >= 8 then
			bits = bits - 8
			local byte = math.floor(acc / 2 ^ bits)
			out[#out + 1] = string.char(byte)
			acc = acc - byte * 2 ^ bits
		end
	end
	return table.concat(out)
end
Gateway.b64decode = b64decode

function Gateway:CallAction()
	local a = self.arguments.data or {}
	local args = {}
	if type(a.args) == "string" and a.args ~= "" then
		local json = b64decode(a.args)
		args = json and jsonc.parse(json)
	end
	if type(args) ~= "table" then
		return self:ResponseOK({ ok = false, error = "invalid arguments (base64 of a JSON object expected)" })
	end
	-- self-test and USSD can take several seconds
	local conn = ubus.connect(nil, 60)
	if not conn then
		return self:ResponseOK({ ok = false, error = "ubus unavailable" })
	end
	local res, code = conn:call("gsmgw", a.method, args)
	conn:close()
	if type(res) ~= "table" then
		return self:ResponseOK({ ok = false, error = "gateway API unavailable (service gsmgw-api, ubus code " .. tostring(code) .. ")" })
	end
	return self:ResponseOK(res)
end

local call = Gateway:action("call", Gateway.CallAction)

	local method = call:option("method")
		method.require = true
		method.maxlength = 32
		function method:validate(value)
			if type(value) ~= "string" or not value:match("^[a-z_]+$") then
				return false, "invalid method name"
			end
			return true
		end

	local args = call:option("args")
		args.maxlength = 24576
		function args:validate(value)
			if type(value) ~= "string" or value:find("[^%w%+/=]") then
				return false, "args must be base64"
			end
			return true
		end

return Gateway
