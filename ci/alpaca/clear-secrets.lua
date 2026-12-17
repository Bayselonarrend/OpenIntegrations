-- Only called after Jenkins decrypted its own workspace copy.
local A = dofile("ci/alpaca/lib/alpaca.lua")
if A.env("BUILD_TAG") == "" then A.die("Not a Jenkins worker") end
for _, path in ipairs({ "data.sqlite", "data.sqlite-shm", "data.sqlite-wal", "data.sqlite-journal" }) do
    if A.isfile(path) then assert(os.remove(path)) end
end
