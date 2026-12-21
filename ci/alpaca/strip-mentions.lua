local dir = (arg[0] or ""):gsub("\\", "/"):match("^(.*)/[^/]+$") or "."
local A = dofile(dir .. "/lib/alpaca.lua")

local path = A.out .. (arg[2]=="--answer" and "/answer.md" or "/comment.md")
local text = A.read(path)
if not text then A.die("comment.md is missing") end
local reply = text == A.read(A.out .. "/issue-reply.md")
local quiet = false
local only = {}
for i = 1, #arg do
    if arg[i] == "quiet" then
        quiet = true
    elseif arg[i]~="--answer" then
        only[#only + 1] = arg[i]
    end
end
for _, agent in ipairs(A.agents()) do
    local login = tostring(agent.login)
    local skip = false
    if #only > 0 then
        skip = true
        for i = 1, #only do
            if A.ieq(only[i], login) then skip = false end
        end
    end
    if not skip then
        local low = text:lower()
        local needle = "@" .. login:lower()
        local out = {}
        local from = 1
        while true do
            local at = low:find(needle, from, true)
            if not at then
                out[#out + 1] = text:sub(from)
                break
            end
            out[#out + 1] = text:sub(from, at - 1)
            out[#out + 1] = text:sub(at + 1, at + #login)
            from = at + 1 + #login
        end
        text = table.concat(out)
    end
end
if not quiet then
    text = text .. "\r\n\r\nПока шло это задание, появилось новое обращение. Сначала разбирается оно.\r\n"
end
if reply then A.write(A.out .. "/issue-reply.md", text) end
A.write(path, text)
os.exit(0)
