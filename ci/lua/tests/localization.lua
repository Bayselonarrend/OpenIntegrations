-- Run the production generator with an isolated source tree and dictionary.
local O = dofile("ci/lib/os.lua")
local script = O.temp("localization-" .. os.time()) .. ".os"
local license = "BSL/OpenIntegrations/src/CommonTemplates/OPI_Text_LicenseRU/Template.txt"
local resource = "\239\187\191С  СОГЛАСИЕ\r\n\000\255"
local files = {
    ["en.json"] = [[{"OPI_Test":"OPI_Renamed","С":"Since","с":"with","на":"on","Элемент.Значение":"Element.Value","ТекущийЭлемент":"CurrentElement","Значение":"Value","Панель":"Panel","Сумма(руб.)":"USD $&"}]],
    ["ru/" .. license] = assert(O.read("src/ru/" .. license)),
    ["ru/assets/indexed-data.bin"] = resource,
    ["ru/CommonTemplates/OPI_Text_Future/Template.txt"] = resource,
    ["ru/CommonTemplates/OPI_Text_PanelShell/Template.txt"] = "Панель",
    ["ru/OInt/sample.os"] = "С с ТекущийЭлемент.Значение",
    ["ru/fixtures/test.bsl"] = "С СОГЛАСИЕ ЁС Сё на цена AС С1 ЭлементXЗначение Сумма(руб.)",
    ["ru/fixtures/test.mdo"] = "<name>Панель</name>",
}
O.write(script, [=[
Перем Корень;
Функция ПолучитьЗначениеНастройки(Ключ) Экспорт
    Если Ключ = "paths.root" Или Ключ = "paths.dictionariesSrc" Тогда Возврат Корень; КонецЕсли;
    Если Ключ = "localization.langs" Тогда Возврат СтрРазделить("ru,en", ","); КонецЕсли;
    Если Ключ = "localization.mainLang" Тогда Возврат "ru"; КонецЕсли;
    ВызватьИсключение Ключ;
КонецФункции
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
    ПодключитьСценарий("ci/os/internal/Classes/LocalizationMethods.os", "LocalizationMethods");
    Генератор = Новый LocalizationMethods(ЭтотОбъект);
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
translated("fixtures/test.bsl", "Since СОГЛАСИЕ ЁС Сё on цена AС С1 ЭлементXValue USD $&")
translated("fixtures/test.mdo", "<name>Panel</name>")
print("Localization boundaries OK")
