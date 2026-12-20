local O=dofile("ci/lib/os.lua")
local catalog=dofile("ci/lua/test-catalog.lua")
local n=0
for _,lang in ipairs({"ru","en"}) do
    local all=catalog.select(lang,"all")
    assert(all[1]=="Core")
    for _,lib in ipairs(all) do
        local selected=catalog.select(lang,lib)
        assert(selected[1]=="Core" and selected[#selected]==lib)
        local methods=catalog.methods(lang,lib)
        local seen={}
        for _,method in ipairs(methods) do
            assert(not seen[method],lang.."/"..lib.." duplicate method "..method)
            seen[method]=true
            n=n+1
        end
    end
end
assert(not pcall(catalog.select,"en","HTTPClient"))
assert(not pcall(catalog.select,"ru","../Core"))
print("GitLab test catalog methods checked: "..n)
