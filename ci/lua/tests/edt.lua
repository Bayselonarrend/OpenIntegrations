-- Execute the actual export retry loop with a fake EDT command and a temporary result.
local O=dofile("ci/lib/os.lua")
local source=O.read("ci/os/internal/Classes/IBUpdater.os")
local loop=assert(source:match("(ФайлКонфигурации = Новый Файл.-)КонецПроцедуры"))
loop=loop:gsub("CommonTools%.",""):gsub('ОбъединитьПути%(КаталогСборки, "Configuration.xml"%)',"КаталогСборки")
local file=O.temp("edt")
local script=file..".os"
local test=[[
Перем Счетчик, Сбоев, МассивПризнаковИсключения;

Функция ЗапуститьВнешнееПриложение(Команда)
    Счетчик = Счетчик + 1;
    Если Счетчик <= Сбоев Тогда
        Если Счетчик = 1 Тогда
            ВызватьИсключение "Process failed";
        КонецЕсли;
        Возврат "ERROR: Exception";
    КонецЕсли;
    Возврат "Success";
КонецФункции

Процедура СообщитьПроцесс(Текст)
КонецПроцедуры

Процедура Экспортировать(КаталогСборки)
    ИмяПроекта = "Mock";
    КомандаЭкспорта = "mock";
]]..loop..[[
КонецПроцедуры

Процедура Проверить(Путь, Ошибок, Вызовов, Успех)
    Счетчик = 0;
    Сбоев = Ошибок;
    Результат = Истина;
    Попытка
        Экспортировать(Путь);
    Исключение
        Если Успех Тогда Сообщить(ОписаниеОшибки()); КонецЕсли;
        Результат = Ложь;
    КонецПопытки;
    Если Счетчик <> Вызовов Или Успех <> Результат Тогда
        ВызватьИсключение СтрШаблон("Unexpected EDT calls: %1, expected %2", Счетчик, Вызовов);
    КонецЕсли;
КонецПроцедуры

МассивПризнаковИсключения = СтрРазделить("error,exception,failed", ",");
Файл = АргументыКоманднойСтроки[0];
Проверить(Файл, 0, 1, Истина);
Проверить(Файл, 2, 3, Истина);
Проверить(Файл, 4, 5, Истина);
Проверить(Файл, 5, 5, Ложь);
Проверить(Файл + ".absent", 0, 5, Ложь);
]]
O.write(file,"<Configuration/>")
O.write(script,test)
local code=O.run({"oscript",script,file})
os.remove(file)
os.remove(script)
assert(code==0,"EDT retry checks failed")
print("EDT retry checks passed")
