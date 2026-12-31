-- Run the production generator with an isolated source tree and dictionary.
local O = dofile("ci/lib/os.lua")
local script = O.temp("localization-" .. os.time()) .. ".os"
local license = "BSL/OpenIntegrations/src/CommonTemplates/OPI_Text_LicenseRU/Template.txt"
local resource = "\239\187\191С  СОГЛАСИЕ\r\n\000\255"
local files = {
    ["en.json"] = [[{"Сервер":"Host","Если":"If","Тогда":"Then","Имя, Данные":"Name, Data","Имя":"Name","ДанныеJanx":"JanxData","Пример":"Example","OPI_Клиент":"OPI_Client","OPI_Test":"OPI_Renamed","С":"Since","с":"with","на":"on","Элемент.Значение":"Element.Value","ТекущийЭлемент":"CurrentElement","Значение":"Value","Панель":"Panel","Сумма(руб.)":"USD $&"}]],
    ["tool.bsl"] = "Function ValueOfTool() Export Return 42; EndFunction",
    ["client.bsl"] = "Function Probe() Export Return 7; EndFunction",
    ["consumer.bsl"] = '#Use "./tools/main"\nMessage(OPI_Пример.ValueOfTool());',
    ["ru/" .. license] = assert(O.read("src/ru/" .. license)),
    ["ru/assets/indexed-data.bin"] = resource,
    ["ru/CommonTemplates/OPI_Text_Future/Template.txt"] = resource,
    ["ru/CommonTemplates/OPI_Text_PanelShell/Template.txt"] = "Панель",
    ["ru/OInt/sample.os"] = "С с ТекущийЭлемент.Значение",
    ["ru/fixtures/test.bsl"] = "С СОГЛАСИЕ ЁС Сё на цена AС С1 ЭлементXЗначение Сумма(руб.) (Имя, ДанныеJanx)",
    ["ru/fixtures/context.bsl"] = "#Если (Сервер) Тогда // Сервер",
    ["ru/fixtures/test.mdo"] = "<name>Панель</name>",
}
O.write(script, [=[
Перем Корень;
Функция ПолучитьЗначениеНастройки(Ключ) Экспорт
    Если Ключ = "replacements.oscriptConvertation" Тогда Возврат Новый Соответствие; КонецЕсли;
    Если Ключ = "paths.packageSrc" Тогда Возврат Корень + "ru/OInt/"; КонецЕсли;
    Если Ключ = "paths.root" Или Ключ = "paths.dictionariesSrc" Тогда Возврат Корень; КонецЕсли;
    Если Ключ = "localization.langs" Тогда Возврат СтрРазделить("ru,en", ","); КонецЕсли;
    Если Ключ = "localization.mainLang" Тогда Возврат "ru"; КонецЕсли;
    ВызватьИсключение Ключ;
КонецФункции
Функция ПолучитьСопоставлениеФайлов() Экспорт
    Карта = Новый Соответствие;
    Пакет = Корень + "ru/OInt/";
    Карта.Вставить(Корень + "tool.bsl", Пакет + "tools/main/Modules/OPI_Пример.os");
    Карта.Вставить(Корень + "client.bsl", Пакет + "tools/main/Modules/internal/Classes/OPI_Клиент.os");
    Карта.Вставить(Корень + "consumer.bsl", Пакет + "consumer.os");
    Возврат Карта;
КонецФункции
Процедура ПроверитьПакет(Язык, Ожидание)
    Пакет = Корень + Язык + "/OInt/";
    Док = Новый ТекстовыйДокумент;
    Док.Прочитать(Пакет + "tools/main/lib.config", "UTF-8");
    Если Док.КоличествоСтрок() <> Ожидание
        Или СтрНайти(Док.ПолучитьТекст(), "<class name=""OPI_Client""") = 0
        Или СтрНайти(Док.ПолучитьТекст(), "<module name=""OPI_Example""") = 0 Тогда
        ВызватьИсключение Док.ПолучитьТекст();
    КонецЕсли;
    Док.Прочитать(Пакет + "consumer.os", "UTF-8");
    Вызов = ?(Язык = "ru", "OPI_Пример", "OPI_Example") + ".ValueOfTool()";
    Если СтрНайти(Док.ПолучитьТекст(), Вызов) = 0 Тогда ВызватьИсключение Вызов; КонецЕсли;
    Проверка = ЗагрузитьСценарий(Пакет + "consumer.os");
КонецПроцедуры
Корень = ПолучитьИмяВременногоФайла() + "-index-OPI_Test/";
СоздатьКаталог(Корень);
Попытка
    Для Н = 1 По АргументыКоманднойСтроки.ВГраница() Цикл
        Имя = АргументыКоманднойСтроки[Н];
        Назначение = Новый Файл(Корень + Имя);
        СоздатьКаталог(Назначение.Путь);
        КопироватьФайл(АргументыКоманднойСтроки[0] + Н, Назначение.ПолноеИмя);
    КонецЦикла;
    Для Каждого Каталог Из СтрРазделить("cli,BSL/Tests,BSL/OpenIntegrations", ",") Цикл
        СоздатьКаталог(Корень + "ru/" + Каталог);
    КонецЦикла;
    // The dictionary scanner must ignore licenses and unknown resources too.
    ПодключитьСценарий("ci/os/internal/Classes/DictionariesMethods.os", "DictionariesMethods");
    СоздатьКаталог(Корень + "fixtures");
    ПереместитьФайл(Корень + "ru/fixtures/test.bsl", Корень + "fixtures/test.bsl");
    ПереместитьФайл(Корень + "ru/OInt/sample.os", Корень + "fixtures/sample.os");
    Сканер = Новый DictionariesMethods(ЭтотОбъект);
    ПереместитьФайл(Корень + "fixtures/test.bsl", Корень + "ru/fixtures/test.bsl");
    ПереместитьФайл(Корень + "fixtures/sample.os", Корень + "ru/OInt/sample.os");
    ПодключитьСценарий("ci/os/internal/Classes/ConversionMethods.os", "ConversionMethods");
    Конвертер = Новый ConversionMethods(ЭтотОбъект);
    Конвертер = Новый ConversionMethods(ЭтотОбъект);
    ПроверитьПакет("ru", 6);
    ПодключитьСценарий("ci/os/internal/Classes/LocalizationMethods.os", "LocalizationMethods");
    Генератор = Новый LocalizationMethods(ЭтотОбъект);
    ПроверитьПакет("en", 4);
    Для Каждого ОшибкаСловаря Из СтрРазделить("missing,duplicate", ",") Цикл
        Запись = Новый ЗаписьТекста(Корень + "en.json", "UTF-8");
        Если ОшибкаСловаря = "duplicate" Тогда
            Запись.Записать("{""Пример"":""Example"",""Клиент"":""Example""}");
        Иначе
            Запись.Записать("{}");
        КонецЕсли;
        Запись.Закрыть();
        Попытка
            Конвертер = Новый ConversionMethods(ЭтотОбъект);
            ВызватьИсключение "Invalid manifest accepted";
        Исключение
            Маркер = ?(ОшибкаСловаря = "duplicate", "Duplicate OneScript tool", "Missing or invalid OneScript module translation");
            Если СтрНайти(ОписаниеОшибки(), Маркер) = 0 Тогда ВызватьИсключение; КонецЕсли;
        КонецПопытки;
    КонецЦикла;
    Для Н = 1 По АргументыКоманднойСтроки.ВГраница() Цикл
        Имя = АргументыКоманднойСтроки[Н];
        Если СтрНачинаетсяС(Имя, "ru/") Тогда
            КопироватьФайл(Корень + "en/" + Сред(Имя, 4), АргументыКоманднойСтроки[0] + Н + ".out");
        КонецЕсли;
    КонецЦикла;
Исключение
    УдалитьФайлы(Корень);
    ВызватьИсключение;
КонецПопытки;
УдалитьФайлы(Корень);
]=])
local args = {"oscript", script, script}
for name, body in pairs(files) do
    O.write(script .. (#args - 2), body)
    args[#args + 1] = name
end
local log, status = O.capture(args)
local result = {}
for n = 4, #args do
    local path = script .. (n - 3)
    result[args[n]] = O.read(path .. ".out")
    os.remove(path)
    os.remove(path .. ".out")
end
os.remove(script)
assert(status == 0, log)
for name, body in pairs(files) do
    if name:find("LicenseRU") or body == resource then assert(result[name] == body, name) end
end
local function translated(name, expected)
    local body = assert(result["ru/" .. name], name)
    assert(body:find(expected, 1, true), name .. ": " .. body)
end
translated("CommonTemplates/OPI_Text_PanelShell/Template.txt", "Panel")
translated("OInt/sample.os", "Since with CurrentElement.Value")
translated("fixtures/test.bsl", "Since СОГЛАСИЕ ЁС Сё on цена AС С1 ЭлементXValue USD $& (Name, JanxData)")
translated("fixtures/context.bsl", "#If (Server) Then // Host")
translated("fixtures/test.mdo", "<name>Panel</name>")
print("Localization boundaries OK")
