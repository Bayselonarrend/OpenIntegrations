local dir = (arg[0] or ""):gsub("\\", "/"):match("^(.*)/[^/]+$") or "."
local A = dofile(dir .. "/lib/alpaca.lua")

local agent = A.agent(A.env("ALPACA_AGENT"))
local tester = tostring(agent.tester or "")
if tester == "" then os.exit(2) end

local failed = A.ieq(arg[1], "fail")
local pr = A.trim(A.read(A.out .. "/pr.txt") or "")
local target = pr:match("^%d+$") and "pr" or "issue"
local body = A.out .. "/comment.md"
local text = "<!-- alpaca -->\r\n\r\n@" .. tester .. " "
local tests = {}
for _, line in ipairs(A.lines(A.env("ALPACA_TEST_LINKS"))) do
    local name, status = line:match("^(OPITest/[%w_/]+) (%u+)")
    if name and status and #tests < 8 then tests[#tests+1] = name .. " " .. status end
end
local handoff = { source=dofile(A.lib .. "/verification.lua")(A).source(), issue=tonumber(A.issue()), build=tonumber(A.env("BUILD_NUMBER")),
    light=A.env("ALPACA_LIGHT")=="true", platform=A.env("ALPACA_PLATFORM"),
    outcome=failed and "fail" or "pass", tests=table.concat(tests,", ") }
if failed then
    text = text .. "разбор этого прогона уже в предыдущем комментарии. "
        .. "Не повторяй его и не запускай те же задания. "
        .. "Если править должен автор, позови его и одной фразой напиши правку. "
        .. "Если код менять не нужно, так и напиши. "
        .. "Ревьюера зови, только когда функционально всё в порядке.\r\n"
else
    text = text .. "прогон этого цикла уже разобран в предыдущем комментарии. "
        .. "Заново его не запускай и разбор не повторяй. "
        .. "Если функционально всё в порядке, позови ревьюера. "
        .. "Если нет, позови автора и ревьюера не упоминай.\r\n"
end
text = text .. "Сверь с просьбой владельца. Если остались правки тестов, внеси их и проверь изменённые сценарии до ревью.\r\n"
A.write(body, text .. "\n<!-- alpaca-handoff: " .. A.json.encode(handoff) .. " -->\n")
os.exit(A.run({ "lua", A.root .. "/comment-pr.lua", body, target }))
