-- A new scheduled pipeline replaces the previous ones, including failed runs.
local O = dofile("ci/lib/os.lua")
local env = O.env
if env("CI_PIPELINE_SOURCE") ~= "schedule" then return end
local token = env("OPI_PIPELINE_CLEANUP_TOKEN")
assert(token ~= "" and not token:find("[\r\n]"), "Missing OPI_PIPELINE_CLEANUP_TOKEN")
local current = env("CI_PIPELINE_ID")
assert(current:match("^%d+$"), "Invalid CI_PIPELINE_ID")
local root = env("CI_API_V4_URL") .. "/projects/" .. env("CI_PROJECT_ID")
local header = O.temp("cleanup-header")
O.write(header, "PRIVATE-TOKEN: " .. token .. "\n")
local function request(path, method)
    local out = O.temp("cleanup-body")
    local args = {"curl", "-sS", "--noproxy", "*", "--max-time", "60", "-H", "@" .. header,
        "-o", out, "-w", "%{http_code}", "-X", method or "GET", root .. path}
    local body, code = O.capture(args)
    local raw = O.read(out) or ""
    os.remove(out)
    assert(code == 0, "curl failed for " .. path)
    return tonumber(O.trim(body)) or 0, raw
end
local json = dofile("ci/alpaca/lib/json.lua")
local deleted = 0
for page = 1, 50 do
    local status, raw = request("/pipelines?source=schedule&per_page=100&page=" .. page)
    assert(status == 200, "Cannot list scheduled pipelines HTTP " .. tostring(status))
    local rows = json.decode(raw)
    assert(type(rows) == "table", "Bad pipeline list")
    for _, pipeline in ipairs(rows) do
        local id = tostring(pipeline.id)
        local state = pipeline.status
        if id ~= current and state ~= "running" and state ~= "pending" and state ~= "created"
            and state ~= "waiting_for_resource" and state ~= "preparing" then
            local deletedStatus = request("/pipelines/" .. id, "DELETE")
            assert(deletedStatus == 204 or deletedStatus == 404,
                "Cannot delete pipeline " .. id .. " HTTP " .. tostring(deletedStatus))
            deleted = deleted + 1
        end
    end
    if #rows < 100 then break end
end
os.remove(header)
print("Scheduled pipelines removed: " .. deleted)
