local dir = (arg[0] or ""):gsub("\\", "/"):match("^(.*)/[^/]+$") or "."
local A = dofile(dir .. "/lib/alpaca.lua")

local verdict = A.read(A.out .. "/verdict.txt")
if not verdict then A.die("verdict.txt is missing") end
local line = nil
for _, row in ipairs(A.lines(verdict)) do
    if A.trim(row) ~= "" then
        line = row
        break
    end
end
local verdictWord = A.trim(line or ""):lower()
if verdictWord ~= "approve" and verdictWord ~= "accept" then os.exit(2) end

local pr = A.trim(A.read(A.out .. "/pr.txt") or "")
if not pr:match("^%d+$") then A.die("Bad PR number: " .. pr) end
local text = A.read(A.out .. "/comment.md")
if not text then A.die("comment.md is missing") end
text = A.trim(text)
local redacted
text, redacted = A.redact(text)
if redacted > 0 then print("Removed Jenkins MCP token from the GitHub review") end
if not text:find("<!-- alpaca -->", 1, true) then
    text = "<!-- alpaca -->\r\n\r\n" .. text
end
text = A.stamp_job(text)
text = A.brief(text)
if #text > 60000 then text = A.clip(text, 60000) end
local head, code = A.capture({ "git", "rev-parse", "HEAD" })
head = A.trim(head)
if code ~= 0 or #head ~= 40 then A.die("Missing review revision") end
local current = A.json_out({ "gh", "pr", "view", pr, "--repo", A.repo, "--json", "headRefOid,headRefName" }, "PR revision")
if current.headRefOid ~= head or current.headRefName ~= A.branch() then A.die("PR changed after review") end
local payload = A.out .. "/approve.json"
A.write(payload, A.json.encode({ body = text, event = "APPROVE", commit_id = head }))
os.exit(A.run({
    "gh", "api", "--method", "POST",
    "repos/" .. A.repo .. "/pulls/" .. pr .. "/reviews",
    "--input", payload,
}))
