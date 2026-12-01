-- api-module-test.lua — unit test of the WebUI API module (usr/lib/lua/api/services/gsmgw.lua), run by
-- the "unit" stage of ci/run-local.sh with Lua 5.1 and LuaJIT: base64 decoding of the page arguments
-- (the API refuses ` ; , " and spaces in a text value, so the page sends its JSON arguments in base64).
-- Usage: lua tests/api-module-test.lua <path of gsmgw.lua>
-- stubs of the WebUI framework, then the real module
package.preload["api/FunctionService"] = function()
  local FS = {}
  function FS:new() local o = setmetatable({}, {__index = self}); return o end
  function FS:action() local a = {}; function a:option() return {} end; return a end
  return FS
end
package.preload["ubus"] = function() return {} end
package.preload["luci.jsonc"] = function() return {} end
local m = dofile(assert(arg[1], "path of gsmgw.lua"))
local cases = {
  {"e30=", "{}"},
  {"eyJ3aGljaCI6ImxvY2FsIn0=", '{"which":"local"}'},
  {"Zg==", "f"}, {"Zm8=", "fo"}, {"Zm9v", "foo"}, {"Zm9vYg", "foob"},
  {"2KfZhNix2LXZitivIDsgLCBgIGEgYg==", "\216\167\217\132\216\177\216\181\217\138\216\175 ; , ` a b"},
}
local ok = 0
for _, c in ipairs(cases) do
  local r = m.b64decode(c[1])
  if r == c[2] then ok = ok + 1 else print("FAIL", c[1], r) end
end
assert(m.b64decode("ab;c") == nil and m.b64decode("abcde") == nil, "invalid input accepted")
if ok ~= #cases then os.exit(1) end
print("Result: OK (" .. ok .. "/" .. #cases .. " decodings, invalid input refused)")
