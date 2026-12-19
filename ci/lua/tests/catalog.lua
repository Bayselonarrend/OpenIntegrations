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
        for _,kind in ipairs({"os","cli","os_deb","os_rpm","cli_deb","cli_rpm"}) do
            local path="ci/pipelines/tests_split/"..lib.."/"..kind.."_test_"..lang..".jenkinsfile"
            local file=O.read(path):gsub("\r","")
            local section=assert(file:match("_"..lib.."%.os', %[(.-)%]"),path)
            local i=0
            for name in section:gmatch("'([^']+)',") do
                i=i+1
                assert(methods[i]==name,path.." method "..i)
            end
            assert(i==#methods,path)
            n=n+1
        end
    end
end
assert(not pcall(catalog.select,"en","HTTPClient"))
assert(not pcall(catalog.select,"ru","../Core"))
print("Jenkins parity checks: "..n)
