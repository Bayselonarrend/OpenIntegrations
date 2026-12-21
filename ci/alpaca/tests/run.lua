-- Run from the repository root with Lua 5.1. No provider, GitLab CI or GitHub calls.
local A = dofile("ci/alpaca/lib/alpaca.lua")
local C = dofile(A.lib .. "/changes.lua")(A)
local R = dofile(A.lib .. "/results.lua")(A)
local P = dofile(A.lib .. "/release-policy.lua")(A)
local U = dofile(A.lib .. "/usage.lua")(A, "mock")
local n = 0
local function eq(actual, expected)
    n = n + 1
    assert(actual == expected, n .. ": " .. tostring(actual) .. " != " .. tostring(expected))
end

local files = {}
local read = A.read
A.read = function(path) return files[path] end
A.atomic = function(path, data) files[path] = data end
local V = dofile(A.lib .. "/verification.lua")(A)
local issue = {number=144, author={login="Bayselonarrend"}, body="OpiFullTest/job/Opi1cWinRu/1"}
eq(V.context(issue, {}).platform, "server")
issue.body = "Opi1cfWinEn"
eq(V.context(issue, {}).platform, "server")
issue.author.login = "guest"
eq(V.context(issue, {}).platform, "none")
eq(V.context(issue, {{role="owner",author="owner",body="YAxUnit"}}).platform, "server")
local marker = {author="VitalyTheAlpaca", at="01",
    body='<!-- alpaca-handoff: {"issue":144,"source":"abc","light":true,"platform":"server","outcome":"pass"} -->'}
V.source = function() return "abc" end
eq(V.context(issue, {marker}).previous.current, true)
eq(V.before_review(V.context(issue, {marker})), "finish")
eq(V.before_review({platform="server"}), "retest")
eq(V.before_review({platform="none"}), "none")
V.source = function() return "def" end
eq(V.context(issue, {marker}).previous.current, false)
eq(V.before_review(V.context(issue, {marker})), "retest")
eq(V.context({number=145}, {marker}).previous, nil)
marker.author = "guest"
eq(V.context(issue, {marker}).previous, nil)
local startup = {error="Cursor Agent SDK agent.create failed."}
for _, delay in ipairs({300,600,1200,2400,3600,3600}) do eq(U.update("cursor", startup),delay) end
U.update("cursor", {status="completed"})
eq(U.update("cursor", startup),300)
local owner = { id = "1", login = "bayselonarrend", at = "01", body = "@VitalyTheAlpaca" }
local outsider = { id = "2", login = "guest", at = "02", body = "@RuslanTheAlpaca" }
local agent = { login = "VitalyTheAlpaca", reactTo = { owner.login, "RuslanTheAlpaca" } }
A.agents = function() return {agent, {login = "RuslanTheAlpaca"}} end
local stamps = { owner, outsider }
eq(A.latest_directive(stamps, agent), owner)
eq(A.wakes(agent, owner, nil, owner), true)
eq(A.wakes(agent, outsider, nil, outsider), false)
for i = 1, 2 do
    stamps[#stamps + 1] = {login = "RuslanTheAlpaca", at = "03", body = "<!-- alpaca-job: review #4; agent: x -->"}
end
eq(A.hops(stamps), 1)
owner.at = "04"
eq(A.hops(stamps), 0)

local state = { version = "1.2.3", phase = "wait", replyTo = "KseniaTheAlpaca", waitFor = owner.login, askedAt = "03" }
local step = { id = "tests-confirm" }
local function reply(body, who, at)
    return P.reply(state, step, {{author={login=who or owner.login}, createdAt=at or "04", body=body}})
end
local approve = "@KseniaTheAlpaca /release approve 1.2.3 tests-confirm"
eq(reply(approve), true)
eq(reply(approve, "guest"), false)
eq(P.reply(state, step, {{author={login=owner.login}, createdAt="04", body=approve},
    {author={login=owner.login}, createdAt="05", body="@KseniaTheAlpaca why?"}}), false)
eq(reply(approve, nil, "02"), false)
eq(reply(approve .. "?"), false)
eq(reply("@KseniaTheAlpaca почему тесты упали?"), false)
eq(reply(P.command(state, step, "stop")), "stop")
state.phase = "blocked"
eq(reply(approve), false)
eq(reply(P.command(state, step, "retry")), true)

local rows = C.parse("2\t0\tdocs/ru/results/Тест.log\00020\t8\tsrc/ru/BSL/OpenIntegrations/src/CommonModules/OPI_MessagePack/Module.bsl\000")
local registry = 'Функция ПолучитьТаблицуТестов() MsgPack = "MessagePack"; МассивТестов ='
eq(#rows, 2)
eq(C.summary(rows):find("docs/", 1, true), nil)
eq(C.pick(rows, false, registry), "OPITest/OpiSplitTests/MessagePack/OpiOsWinRu")
eq(C.pick(rows, false, ""), nil)
eq(C.pick({}, false), "none")
eq(C.pick({}, true), C.full)
eq(C.pick(nil, false), C.full)
eq(C.pick({{path="src/addins/ftp/src/lib.rs"}}, false), nil)
rows[3] = {path="src/ru/BSL/Tests/src/CommonModules/OPIt_FTP/Module.bsl"}
eq(C.pick(rows, false, registry), C.full)
eq(C.valid_job("OPITest/OpiFullTest/../../Publish"), false)
eq(#C.log(string.rep("x", 150000)) < 1000, true)
eq(A.clip("Яблоко", 1), "")
eq(A.clip("Яблоко", 2), "Я")
eq(A.clip("Яблоко", 3), "Я")
eq(R.permits("", "edit", "run_os"), false)
eq(R.permits("ruslan", "review", "approve"), true)
eq(R.permits("vitaly", "pick-tests", "run_test"), false)
eq(R.permits("polina", "confirm", "approve"), false)
eq(R.permits("nikita", "release", "approve"), true)
eq(R.permits("vitaly", "translate-dict", "dictionary_apply"), true)
eq(R.permits("polina", "translate-dict", "say"), false)
eq(U.cooldown("You're out of usage."), 3600)
eq(U.cooldown("request limit for this turn"), nil)
eq(U.cooldown("Weekly credits. Your credits are expected to reset in 2 days and 2 hours."), 180000)
eq(U.cooldown("Cursor Agent SDK agent.create failed."), 300)

files.env = "ALPACA_RUN=yax\nALPACA_AGENT=polina\nALPACA_MODE=confirm\nALPACA_HEAD=abc\n"
A.load_session("env")
R.record("request_yaxunit", "server\n")
eq(R.complete("confirm", R.read("yax")),true)
R.export("yax","polina","confirm","abc",true)
eq(files[A.out .. "/yaxunit.txt"],"server\n")
R.record("request_yaxunit","file\n")
eq(pcall(R.export,"yax","polina","confirm","abc",true),false)
R.record("wait_for_human","QR")
eq(R.read("yax").actions.request_yaxunit,nil)
eq(R.complete("confirm",R.read("yax")),true)
eq(pcall(R.record,"say","continue"),false)
R.export("yax","polina","confirm","abc",false)
eq(files[A.out.."/wait-for-human.txt"],nil)
R.export("yax","polina","confirm","abc",true)
eq(files[A.out.."/wait-for-human.txt"],"QR")
files[A.out.."/wait-for-human.txt"]=nil
files.env = "ALPACA_RUN=r1\nALPACA_AGENT=ruslan\nALPACA_MODE=review\nALPACA_HEAD=abc\n"
A.load_session("env")
R.record("say", "needs work")
R.record("approve", "ready")
eq(R.read("r1").actions.say, nil)
eq(R.read("r2"), nil)
eq(pcall(R.export, "r1", "ruslan", "review", "different", true), false)
local removeFile, isFile = os.remove, A.isfile
A.isfile = function(path) return files[path] ~= nil end
os.remove = function(path) files[path] = nil return true end
files[A.out .. "/verdict.txt"] = "approve"
files[A.out .. "/run-tests.txt"] = "yes"
R.clear("review")
eq(files[A.out .. "/verdict.txt"], nil)
eq(files[A.out .. "/run-tests.txt"], "yes")
-- Exercise the actual publication script with an in-memory GitLab endpoint.
do
    local G=dofile(A.lib.."/gitlab.lua")(A)
    local oldArg,oldLoad,oldIssue=arg,dofile,A.issue
    A.issue=function() return "31" end
    local posted
    G.api=function(path,method,data)
        eq(method,"POST")
        posted={path=path,data=data}
    end
    dofile=function(path)
        if path:match("/lib/alpaca%.lua$") then return A end
        return oldLoad(path)
    end
    local function post(target,path,internal)
        arg={[0]=A.root.."/comment-pr.lua",A.out.."/comment.md",target}
        posted=nil
        oldLoad(arg[0])
        eq(posted.path,path)
        eq(posted.data.internal,internal)
        return posted.data.body
    end
    local issuePath,mrPath="/issues/31/notes","/merge_requests/42/notes"
    files.env="ALPACA_RUN=reply\nALPACA_AGENT=ksenia\nALPACA_MODE=analyze\nALPACA_HEAD=abc\n"
    A.load_session("env")
    local function queue(text,audience)
        R.clear("analyze")
        files[R.path("reply").."/result.json"]=nil
        R.record("say",text,audience)
        R.export("reply","ksenia","analyze","abc",true)
    end
    for _,ref in ipairs({"pending","42"}) do
        files[A.out.."/pr.txt"]=ref
        queue("User answer","user")
        eq(post("auto",issuePath):find("User answer",1,true)~=nil,true)
        post("issue",issuePath)
        local function technical()
            if ref=="pending" then post("auto",issuePath,true) else post("auto",mrPath) end
        end
        files[A.out.."/comment.md"]="GitLab CI diagnostics"
        technical()
        for _,outcome in ipairs({"passed","failed","blocked","build_failed","limit"}) do
            eq(post(outcome,issuePath):find("diagnostics",1,true),nil)
        end
        queue("Team answer","team")
        technical()
        queue("@VitalyTheAlpaca review")
        technical()
    end
    post("pr",mrPath)
    queue("@VitalyTheAlpaca fix","team")
    R.record("say","Summary","user",true)
    R.record("say","Summary","user")
    R.clear("analyze")
    R.export("reply","ksenia","analyze","abc",true)
    local messages=A.json.decode(files[A.out.."/messages.json"])
    eq(#messages,2)
    eq(messages[1].target,"discussion")
    eq(messages[2].target,"issue")
    eq(messages[2].completed,true)
    eq(files[A.out.."/issue-reply.md"],nil)
    eq(A.mentions_agent(files[A.out.."/comment.md"]),true)
    local env,profile=A.env,A.agent
    A.env=function()return "" end
    A.agent=function()return {login="KseniaTheAlpaca"} end
    local notes={}
    G.notes=function()return notes end
    arg={[0]=A.root.."/comment-pr.lua",A.out.."/comment.md","internal","i31_1","1"}
    files[A.out.."/attempt.txt"]="1"
    files[arg[1]]=messages[1].text
    oldLoad(arg[0])
    eq(posted.data.internal,true)
    notes[1]={author={login="KseniaTheAlpaca"},body=posted.data.body}
    posted=nil
    oldLoad(arg[0])
    eq(posted,nil)
    arg[4]="2"
    files[arg[1]]=messages[2].text
    oldLoad(arg[0])
    eq(posted.data.body:find("Summary",1,true)~=nil,true)
    A.env,A.agent=env,profile
    arg,dofile,A.issue=oldArg,oldLoad,oldIssue
    A.gitlab=nil
    R.clear("analyze")
end
os.remove, A.isfile = removeFile, isFile
R.export("r1", "ruslan", "review", "abc", false)
eq(files[A.out .. "/verdict.txt"], nil)
R.export("r1", "ruslan", "review", "abc", true)
eq(files[A.out .. "/verdict.txt"], "approve\n")
eq(files[A.out .. "/comment.md"], "ready")
A.load_session("missing")
eq(A.session("ALPACA_AGENT"), "")
eq(pcall(R.record, "say", "stale"), false)

for _, id in ipairs({"vitaly", "polina", "nikita", "ksenia", "ruslan"}) do
    local profile = A.json.decode(read(A.root .. "/agents/" .. id .. "/agent.json"))
    for _, level in ipairs({"hard","easy"}) do
        eq(#profile.models[level] > 0, true)
        for _, model in ipairs(profile.models[level]) do eq(#model.provider > 0, true) end
    end
    local servers = A.json.decode(read(A.root .. "/agents/" .. id .. "/mcp.json")).mcpServers
    eq(servers.alpaca.command, "lua")
end
eq(R.complete("review", nil), false)
eq(R.complete("pick-tests", {actions={test_job="none"}}), true)
eq(R.permits("nikita", "edit", "say"), false)
eq(R.permits("vitaly", "judge-tests", "test_failures"), true)
eq(R.permits("polina", "confirm", "test_failures"), false)
eq(R.permits("nikita", "pipelines", "run_os"), false)
eq(C.valid_job("OPITest/OpiSplitTests/VK/OpiOsWinRu"), true)
eq(not not C.generated("docs/ru/results/VK/СоздатьПост.log"), true)
eq(not not C.generated("src/ru/BSL/Tests/src/CommonModules/OPIt_GRPC/Module.bsl"), false)
eq(C.valid_job("OPITest/OpiSplitTests/VK/OpiOsWinEn"), false)
eq(C.valid_job("OPITest/OpiSplitTests//OpiOsWinRu"), false)
eq(C.valid_job("OPITest/OpiSplitTests/../OpiOsWinRu"), false)
eq(C.valid_job("OPITest/OpiSplitTests/VK/OpiOsWinRu\nnone"), false)
eq(C.pick({{path="src/ru/BSL/Tests/src/CommonModules/OPItc_VK/Module.bsl"}}, false), "none")
eq(C.pick({{path="src/ru/cli/data/Classes/index/lib.json"}}, false), nil)
local path = "src/ru/BSL/OpenIntegrations/src/CommonModules/OPI_MessagePack/Module.bsl"
files[path] = "Функция Первый()\n    Возврат 1;\nКонецФункции\nПроцедура Второй()\nКонецПроцедуры"
A.capture = function() return "diff\n@@ -2 +2 @@\n+    Возврат 1;\n", 0 end
eq(table.concat(C.methods({{path=path}}, "abc")), "OPI_MessagePack.Первый")
A.die = error
eq(pcall(P.verify, {}, "HEAD"), false)
A.run = function(args) if args[2] == "diff" then return 1 end return 0 end
eq(pcall(P.verify, {testedSha=string.rep("a", 40)}, "HEAD"), false)
A.run = function() return 0 end
eq(pcall(P.verify, {testedSha=string.rep("a", 40)}, "HEAD"), true)

-- Simulate switching one release project between agent profiles. No real
-- T3 settings, binaries, environment variables or credentials are involved.
local T = dofile(A.lib .. "/t3.lua")(A)
T.settings_file = function() return "mock-settings" end
files["mock-settings"] = '{"providerInstances":{"cursor":{},"second":{}}}'
eq(T.instance({"cursor","second"}, U.blocked), "second")
eq(T.instance({"cursor"}, U.blocked), "cursor")
files["mock-settings"] = '{"providerInstances":{"test":{"environment":[{"name":"PATH","value":"original"}]}}}'
local rename = os.rename
os.rename = function(from,to)
    assert(to == "mock-settings")
    files[to], files[from] = files[from], nil
    return true
end
A.windows = false
A.write = A.atomic
T.override("fixture", {alpaca={enabled=true, transport={args=A.json.array({"server.lua"})}}, docker={enabled=true}})
T.bind("fixture", "attempt1")
T.bind("fixture", "attempt2")
T.override("fixture", {docker=false, example={enabled=false}})
local mcp = A.json.decode(files["mock-settings"]).projectSettingsOverrides.fixture.mcpServers
eq(mcp.alpaca.transport.args[2], "attempt2")
eq(mcp.docker, nil)
eq(table.concat(T.project_servers("fixture")), "alpaca")
local remove = os.remove
os.remove = function(path)
    assert(path == A.out .. "/provider.json")
    files[path] = nil
    return true
end
T.prepare_environment("test", "temporary")
eq(A.json.decode(files["mock-settings"]).providerInstances.test.environment[1].value, "temporary")
T.restore_environment()
eq(A.json.decode(files["mock-settings"]).providerInstances.test.environment[1].value, "original")
os.rename, os.remove = rename, remove
for _, windows in ipairs({true, false}) do
    A.windows = windows
    local prompt = T.agent_prompt("Read task.md", "trial-1")
    eq(prompt:find("[\r\n]"), nil)
    eq(prompt:find("tool_search",1,true)<prompt:find("--call NAME",1,true),true)
    eq(prompt:find("Do not search T3 tools",1,true),nil)
    eq(prompt:find((windows and "lua.exe" or "lua") .. " ci/alpaca/mcp/server.lua trial-1 --call", 1, true) ~= nil, true)
    local ok, err = pcall(T.run, {prompt = "broken\ncommand"})
    eq(ok, false)
    eq(err:find("one line",1,true) ~= nil, true)
end
do
    local core=dofile("ci/alpaca/lib/alpaca.lua")
    local replay=dofile(core.lib.."/report-review.lua")(core)
    for _,time in ipairs({"12/21/2026 9:45:41 AM","12/21/2026 7:29:19 PM","12/21/2026 07:06:31"}) do
        local raw=time..[=[ | Method
-----
{
"requests":[{"state":"INVALID","errors":[{"code":"v2_order_invalid","message":"secret"}]}],
"code":"UNKNOWN_SECRET"
}
-----
 -> CDEK_Method (42), /OPIt_CDEK.os
]=]
        local sample=replay.sample(raw,{id=123,name="os_ru_CDEK"})
        eq(sample.expected.CDEK_Method:find("requests[0].errors[0].code=v2_order_invalid",1,true)~=nil,true)
        eq(sample.trace:find("secret"),nil)
        eq(sample.trace:find("UNKNOWN_SECRET"),nil)
        local answers=dofile(core.lib.."/trace-response.lua")(core)(raw,"Other")
        eq(answers.Method:find("v2_order_invalid",1,true),nil)
    end
end
print("Alpaca checks passed: " .. n)
