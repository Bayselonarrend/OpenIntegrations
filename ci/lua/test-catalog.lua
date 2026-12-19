local O=dofile("ci/lib/os.lua")
local json=dofile("ci/alpaca/lib/json.lua")
local M={}
function M.methods(lang,lib)
    assert(lang=="ru" or lang=="en")
    assert(lib:match("^[%w_]+$"))
    local data=json.decode(O.read("service/yaxunit_conf/"..lang.."/"..lib..".json"))
    local methods={}
    for _,test in ipairs(data.filter.tests) do
        local method=assert(test:match("^OPIt_"..lib.."%.([^%s]+)$"),test)
        assert(not method:find("[%%&|<>^\"'!]"))
        methods[#methods+1]=method
    end
    assert(#methods>0,lib)
    return methods
end
function M.select(lang,requested)
    local result={"Core"}
    local root="service/yaxunit_conf/"
    for _,file in ipairs(O.listfiles(root.."ru",false)) do
        local lib=file:match("^([%w_]+)%.json$")
        if lib and lib~="Core" and (requested=="all" or requested:lower()==lib:lower()) then
            assert(O.isfile(root.."en/"..file),file)
            result[#result+1]=lib
        end
    end
    assert(requested:lower()=="core" or #result>1,"Unknown library: "..requested)
    for _,lib in ipairs(result) do M.methods(lang,lib) end
    return result
end
return M
