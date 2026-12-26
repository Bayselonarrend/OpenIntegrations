-- Copy the generated build hash next to data.sqlite paths visible to the 1C server.
local O = dofile("ci/lib/os.lua")
local src = "service/last_build_hash.txt"
assert(O.isfile(src), "Missing " .. src)
local expected = O.trim(O.read(src) or "")
assert(#expected == 64 and expected:match("^%x+$"), "Expected SHA-256 in " .. src)

local placed = false
local seen = {}
for _, db in ipairs({ "./data.sqlite", "D:/Important/data.sqlite" }) do
    if O.isfile(db) then
        local dir = db:gsub("\\", "/"):match("^(.*)/[^/]+$")
        local dst = (dir and dir ~= "" and dir ~= "." and (dir .. "/last_build_hash.txt")) or "last_build_hash.txt"
        if not seen[dst] then
            seen[dst] = true
            O.copy(src, dst)
            assert(O.trim(O.read(dst) or "") == expected, "Build hash copy failed")
            placed = true
            print("Placed last_build_hash.txt next to " .. db)
        end
    end
end
assert(placed, "data.sqlite not found to place last_build_hash.txt")
