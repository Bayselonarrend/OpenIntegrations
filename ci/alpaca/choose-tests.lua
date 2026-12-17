local A = dofile("ci/alpaca/lib/alpaca.lua")
local C = dofile(A.lib .. "/changes.lua")(A)
local rows, base = C.read()
local requested = A.isfile(A.out .. "/run-tests.txt") or A.env("ALPACA_REASON") == "resume"
local job = C.pick(rows, requested)
if not job then os.exit(2) end
print("Test selection: " .. job .. " (" .. base .. ")")
A.atomic(A.out .. "/test-job.txt", job .. "\n")
