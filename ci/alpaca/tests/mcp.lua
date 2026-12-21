-- Exercise the real stdio dispatcher and method files with in-memory sessions.
local A = dofile("ci/alpaca/lib/alpaca.lua")
local json = A.json
local other = dofile(A.lib .. "/json.lua")
assert(json.encode(other.decode("[[],{},null]")) == "[[],{},null]")

local cases = {
    {"polina", "translate-dict", "dictionary_apply"},
    {"polina", "confirm", "test_job"},
    {"vitaly", "edit", "commit_message"},
    {"vitaly", "pick-tests", "test_job"},
    {"vitaly", "explain-build", "say"},
    {"polina", "judge-tests", "say"},
    {"nikita", "pipelines", "open_pr"},
    {"ksenia", "analyze", "say"},
    {"ksenia", "release", "approve"},
    {"ruslan", "review", "approve"},
}
local file = "ci/alpaca/mcp/server.lua"
local server = assert(loadfile(file))
local current, index = "", 0
local read = A.read
A.read = function(path)
    if path == A.out .. "/session.env" then return current end
    return read(path)
end
A.write=function(path,text)
    assert(path:match("/fixture/native%-list.txt$") and tonumber(text)>0)
end
local input, output = {}, {}
function input:read()
    index = index + 1
    local case = cases[index]
    if not case and index > #cases + 1 then return nil end
    current = case and ("ALPACA_AGENT=" .. case[1] .. "\nALPACA_MODE=" .. case[2] .. "\nALPACA_RUN=fixture")
        or "ALPACA_AGENT=polina\nALPACA_MODE=confirm\nALPACA_RUN=stale"
    return json.encode({jsonrpc="2.0", id=index, method="tools/list"})
end
setfenv(server, setmetatable({
    arg = {[0]=file, "fixture"},
    dofile = function(path)
        if path:match("/lib/alpaca%.lua$") then return A end
        return dofile(path)
    end,
    io = { stdin=input, stderr=io.stderr, flush=io.flush,
        write=function(text) output[#output+1] = text end },
}, {__index=_G}))
server()
assert(#output == #cases + 1)
for i, case in ipairs(cases) do
    local reply, names = json.decode(output[i]), {}
    assert(reply.id == i and not reply.error)
    for _, tool in ipairs(reply.result.tools) do
        local schema = tool.inputSchema
        names[tool.name] = true
        assert(json.encode(schema.properties):sub(1,1) == "{", tool.name)
        if schema.required then
            assert(json.encode(schema.required):sub(1,1) == "[", tool.name)
            for _, key in ipairs(schema.required) do assert(schema.properties[key], key) end
        end
        if tool.name == "notes_read" then
            assert(schema.properties.page.type == "string" and schema.properties.part.type == "integer")
        end
    end
    assert((names.request_yaxunit == true) == (case[2] == "edit" or case[2] == "confirm"))
    local primary={edit=true,confirm=true,review=true,analyze=true,pipelines=true}
    assert(names.wait_for_human==primary[case[2]])
    assert((names.compare_failures==true)==(case[1]=="polina" and case[2]=="confirm"))
    assert((names.probe_http_echo==true)==(case[1]=="polina" and case[2]=="confirm"))
    assert(names[case[3]], case[2])
end
assert(json.encode(json.decode(output[#output]).result.tools) == "[]")
local talk=assert(loadfile("ci/alpaca/mcp/methods/talk.lua"))
local recorded
setfenv(talk,setmetatable({dofile=function(path)
    if path:match("/lib/alpaca%.lua$") then return A end
    if path:match("/results%.lua$") then return function()
        return {record=function(name,text)
            assert(name=="wait_for_human")
            recorded=text
        end}
    end end
    error(path)
end},{__index=_G}))
A.redact=function(text)return text:gsub("token","***") end
local wait
for _,tool in ipairs(talk()) do if tool.name=="wait_for_human" then wait=tool.call end end
assert(not wait({text="  "}) and not wait({text="@PolinaTheAlpaca"}) and not recorded)
assert(wait({text=" QR token "}) and recorded=="QR ***")
print("Alpaca MCP profiles passed: " .. #cases)
