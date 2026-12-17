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
A.write(body, text)
os.exit(A.run({ "lua", A.root .. "/comment-pr.lua", body, target }))
