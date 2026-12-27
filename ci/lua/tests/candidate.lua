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
