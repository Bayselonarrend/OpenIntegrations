-- Run the updater's own control flow in two real oscript processes. Replace
-- EDT, Designer, configuration and Core with file markers, never a real IB.
local O=dofile("ci/lib/os.lua")
local source=assert(O.read("ci/os/internal/Classes/IBUpdater.os"))
local script=O.temp("ib test-"..os.time())..".os"
local dispatch=assert(source:match('(Режим = "".-)Процедура ПодготовитьВыгрузку'))
local load=assert(source:match("(Процедура ЗагрузитьРасширения.-)Процедура ПроверитьОбновление"))
local function mock(s)
    return s:gsub("ДанныеПроекта%.",""):gsub("CommonTools%.","")
end
local stub=[[
Перем ИмяСервера, ПутьИБ, Сбой;

Процедура ПриСозданииОбъекта()
    Языки = СтрРазделить("en,ru", ",");
    ИмяСервера = "test";
    ПутьИБ = "test/";
    Сбой = "@failure@";
]]..mock(dispatch)..[[
Процедура Метка(Имя)
    Текст = Новый ЗаписьТекста("@base@." + Имя);
    Текст.Записать("ok");
    Текст.Закрыть();
КонецПроцедуры

Процедура Ждать(Имя)
    Файл = Новый Файл("@base@." + Имя);
    Для Н = 1 По 150 Цикл
        Если Файл.Существует() Тогда Возврат; КонецЕсли;
        Приостановить(50);
    КонецЦикла;
    ВызватьИсключение "Barrier timeout " + Имя;
КонецПроцедуры

Функция ПолучитьЗначениеНастройкиЛокализации(Ключ, Язык)
    Возврат ?(Ключ = Сбой, "same", Ключ + Язык);
КонецФункции
Процедура РазместитьХешПоследнейСборки()
    ВызватьИсключение "duplicate hash";
КонецПроцедуры
Процедура СообщитьПроцесс(Строка)
КонецПроцедуры
Процедура ПодготовитьВыгрузку(Язык, Файл)
    Метка(Язык + ".export");
    Если Файл И Язык = "ru" Тогда
        Ждать("en.start");
        Если Сбой = "parent" Тогда ВызватьИсключение "parent"; КонецЕсли;
    КонецЕсли;
КонецПроцедуры
Процедура ОбновитьРасширение(Имя, Язык, Подключение)
    Если Язык = "en" И Имя = "OpenIntegrations" Тогда
        Метка("en.start");
        Ждать("ru.export");
        Если Сбой = "child" Тогда ВызватьИсключение "child"; КонецЕсли;
    КонецЕсли;
    Метка(Язык + "." + ?(СтрНачинаетсяС(Подключение,"File="),"file",Имя));
КонецПроцедуры
Процедура ПроверитьОбновление(Язык)
    Метка(Язык + ".core");
КонецПроцедуры
]]..mock(load)
local function check(mode,failure,expected)
    local file=script:gsub('%%','%%%%')
    local test=stub:gsub('@failure@',failure):gsub('@base@',file)
    test=test:gsub('%./ci/os/internal/Classes/IBUpdater%.os','""'..file..'""')
    O.write(script,test)
    local args={"oscript",script,mode}
    if mode=="server" then args[4]="ru" end
    local output,status=O.capture(args)
    os.remove(script)
    local actual={}
    for _,lang in ipairs({"en","ru"}) do
        for _,part in ipairs({"export","start","OpenIntegrations","Tests","file","core"}) do
            local name=lang.."."..part
            local path=script.."."..name
            if O.isfile(path) then actual[#actual+1]=name;assert(os.remove(path)) end
        end
    end
    local steps=table.concat(actual," ")
    assert((status==0)==(failure=="") and steps==expected,mode.." "..failure.." "..steps.." "..output)
end
local en="en.export en.start en.OpenIntegrations en.Tests en.file"
local ru="ru.export ru.OpenIntegrations ru.Tests ru.file"
check("parallel","",en.." en.core "..ru.." ru.core")
check("server","","ru.export ru.OpenIntegrations ru.Tests ru.core")
check("parallel","parent",en.." ru.export")
check("parallel","child","en.export en.start "..ru)
check("parallel","ib_name","")
check("parallel","edt_project","")
print("IB refresh checks passed")
