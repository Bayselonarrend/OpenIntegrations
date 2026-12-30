-- Exercise real child processes without loading the library or contacting a service.
local O=dofile("ci/lib/os.lua")
local source=assert(O.read("ci/os/internal/Classes/CLIOutputInspector.os"))
local workers=assert(source:match("(Функция НомерЧасти.-)Функция ПолучитьМаркерыСправки"))
local dispatch=assert(source:match("(Частей = 1;.-)Если ДанныеПроекта_ = Неопределено Тогда"))
local probe=[[
Процедура ПриСозданииОбъекта(Знач ДанныеПроекта_ = Неопределено)
@dispatch@
    Если Частей <> 4 Тогда
        ВызватьИсключение "expected four workers";
    КонецЕсли;
    Данные = Новый ЗаписьТекста(ТекущийСценарий().Источник + "." + Часть, КодировкаТекста.ANSI);
    Для Индекс = 1 По 100 Цикл
        Если НомерЧасти("команда " + Индекс, Частей) = Часть Тогда
            Данные.ЗаписатьСтроку(Строка(Индекс));
        КонецЕсли;
    КонецЦикла;
    Данные.Закрыть();
    Если Часть = @fail@ Тогда
        ВызватьИсключение "simulated failure";
    КонецЕсли;
КонецПроцедуры
]]
local path=O.temp("cli help-"..os.time())..".os"
for _,fail in ipairs({-1,2}) do
    local body=probe:gsub("@dispatch@",function()return dispatch end):gsub("@fail@",tostring(fail))
    O.write(path,body..workers)
    local output,status=O.capture({"oscript",path,"--parallel","4"})
    assert((status==0)==(fail==-1),output)
    local seen={}
    for part=0,3 do
        local name=path.."."..part
        local content=assert(O.read(name),output)
        assert(content:find("%d"),output)
        for key in content:gmatch("%d+") do
            assert(not seen[key],"duplicate "..key)
            seen[key]=true
        end
        assert(os.remove(name))
    end
    for i=1,100 do assert(seen[tostring(i)],"missing "..i) end
end
assert(os.remove(path))
print("CLI help partition and failure propagation passed")
