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
    assert(names.handoff==primary[case[2]])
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
-- Use real MCP result storage and export, with an in-memory filesystem.
local B=dofile("ci/alpaca/lib/alpaca.lua")
local profiles=B.agents()
assert(#profiles==5)
local files={}
B.read=function(path)return files[path] end
B.atomic=function(path,value)files[path]=value end
B.redact=A.redact
local vars={ALPACA_RUN="test",ALPACA_AGENT="nikita",ALPACA_MODE="pipelines",ALPACA_HEAD="abc"}
B.session=function(k)return vars[k] or "" end
local R=dofile(B.lib.."/results.lua")(B)
setfenv(talk,setmetatable({dofile=function(path)
    if path:match("/lib/alpaca%.lua$") then return B end
    return dofile(path)
end},{__index=_G}))
local actions={}
for _,tool in ipairs(talk()) do actions[tool.name]=tool.call end
local function route(id,text)return actions.handoff({next_agent=id,text=text or "Verify token"}) end
assert(not route("polina","@NikitaTheAlpaca"))
assert(not pcall(route,"nikita") and not pcall(route,"external"))
assert(route("polina") and route("polina"))
assert(not pcall(route,"vitaly"))
assert(not pcall(actions.say,{text="done",completed=true}))
assert(actions.say({text="Summary",audience="user"}))
local raw=R.read("test")
assert(#raw.messages==2 and raw.messages[1].next_agent=="polina" and not raw.messages[1].text:find("@"))
files[B.out.."/triage.txt"]="team"
assert(R.export("test","nikita","pipelines","abc",true))
local messages=json.decode(files[B.out.."/messages.json"])
assert(#messages==2 and messages[1].target=="internal" and messages[2].target=="internal")
assert(messages[1].text:find("Verify ***",1,true) and messages[1].text:find("@PolinaTheAlpaca",1,true))
assert(not messages[2].text:find("@"))
local peer=B.agent("polina")
local stamp={kind="job",id="i126_796",login=B.agent("nikita").login,body=messages[1].text,at="2026-12-21T19:59:21Z"}
for _,profile in ipairs(profiles) do
    local directive=B.latest_directive({stamp},profile)
    assert(B.wakes(profile,stamp,nil,directive)==(profile==peer))
end
assert(R.export("test","nikita","pipelines","abc",true))
assert(json.decode(files[B.out.."/messages.json"])[1].text==messages[1].text)
raw.messages[1].next_agent="external"
files[R.path("test").."/result.json"]=json.encode(raw)
assert(not pcall(R.export,"test","nikita","pipelines","abc",true))
assert(actions.wait_for_human({text="QR"}))
assert(not R.read("test").messages)
print("Alpaca MCP profiles passed: " .. #cases)
