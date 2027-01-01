local M=dofile("ci/lua/candidate.lua")
local O=dofile("ci/lib/os.lua")
local catalog=dofile("ci/lua/test-catalog.lua")
local methods=catalog.methods("ru","MongoDB")
local id=string.rep("a",40)
for _,path in ipairs({"src/ru/OInt/tests/Modules/OPIt_MongoDB.os","src/ru/BSL/Tests/src/CommonModules/OPIt_MongoDB/Module.bsl"}) do
    local source=assert(O.read(path))
    local result=M.guard(source,methods,{"OPI_MongoDB"},id)
    local _,n=result:gsub("Stale native component OPI_MongoDB","")
    assert(n==#methods)
    assert(not pcall(M.guard,source,{"Missing"},{"OPI_MongoDB"},id))
    assert(not pcall(M.guard,source.."\n"..source,methods,{"OPI_MongoDB"},id))
end
print("Candidate guards OK")

local parse=dofile("ci/lua/onec-report.lua")
local rows=parse([=[ [{"НаборыТестов":[{"Тесты":[
  {"Метод":"Example","Режим":"Сервер","Статус":"Успешно"},
  {"Метод":"Example","Режим":"КлиентУправляемоеПриложение","Статус":"Сломан",
   "Ошибки":[{"Сообщение":"Stale native component OPI_Example private-data","Стек":"OPIt_Example.Модуль(53)"}]}
]}]}] ]=],{"Example","Absent"},"Example")
assert(#rows==3 and rows[1].ok and not rows[2].ok and not rows[3].ok)
assert(rows[2].name=="client.Example" and rows[2].reason=="Stale native component OPI_Example line 53")
assert(#parse(nil,{},"Example")==0)

-- Simulate a cache hit. The Windows consumer must verify both Lua variants
-- and every RU/EN copy, even if a shared candidate ref already exists.
local a,b=string.rep("a",40),string.rep("b",40)
local vars={CANDIDATE_COMPONENTS="lua",CANDIDATE_FUNCTIONAL="true",TEST_SUITE="os",
    TEST_LANGUAGE="ru",TEST_LIBRARY="Lua",OPI_MODE="build",BRANCH="alpaca/7",
    ADDINS_BRANCH="addins",REBUILD_ADDINS="false",UPLOAD_ARTIFACTS="false",
    CANDIDATE_REVISION=a,CI_COMMIT_SHA=b,CI_PIPELINE_ID="42"}
local badCopy=false
local checked=0
local fake={
    env=function(k) return vars[k] end,trim=O.trim,
    read=function(path)
        if path=="src/addins/lua/release.bat" then return "LIB_NAME=OPI_Lua54\nLIB_NAME=OPI_LuaJIT" end
        assert(path=="big-floppa-out/native/receipt")
        return table.concat({"42",a,b,"lua",a,b}," ")
    end,
    run=function(args) assert(args[2]=="fetch" or args[2]=="restore");return 0 end,
    capture=function(args)
        if args[2]~="hash-object" then return a,0 end
        local file=args[#args]
        if file:find("^src/") then checked=checked+1 end
        if badCopy and file:find("src/en/OInt/addins/OPI_LuaJIT.zip",1,true) then return a,0 end
        return file:find("OPI_LuaJIT",1,true) and b or a,0
    end,
}
local candidate=M.open(fake)
candidate.install(true)
assert(checked==8 and candidate.names[2]=="OPI_LuaJIT")
badCopy=true
assert(not pcall(candidate.install,true))
vars.CI_PIPELINE_ID="43"
badCopy=false
assert(not pcall(candidate.install,true))
