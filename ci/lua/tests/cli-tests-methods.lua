-- Exercise the real generator and CLI index without writing to either source tree.
local O = dofile("ci/lib/os.lua")
local script = O.temp("cli-tests-" .. os.time()) .. ".os"
local call = "OPI_MongoDB.ПолучитьНастройкиЛогирования(Истина)"
local source = [[
#Область АтомарныеТесты
#Область Вложенная
Процедура Проверка(Данные)
    Попытка // SKIP
        Если Истина Тогда
            А = @call@;
        ИначеЕсли Ложь Тогда
            Б = @call@;
        Иначе
            В = @call@;
        КонецЕсли;
    Исключение
        Г = @call@;
    КонецПопытки;
    Для Н = 1 По 2 Цикл
        Для Каждого Элемент Из Данные Цикл
            Д = @call@;
        КонецЦикла;
    КонецЦикла;
    Пока Ложь Цикл Е = @call@; Ж = @call@; Прервать; КонецЦикла;
    Соединение = OPI_MongoDB.ОткрытьСоединение("test");
КонецПроцедуры
#КонецОбласти
Процедура Вторая(Данные)
    Данные[0] = OPI_MongoDB.ПолучитьНастройкиЛогирования(
        Данные[1], , ПолучитьИмяВременногоФайла()); // END
КонецПроцедуры
#КонецОбласти
Процедура Служебная()
    Снаружи = @call@;
КонецПроцедуры
]]
O.write(script .. ".in", (source:gsub("@call@", call)))
O.write(script, [[
Перем Корень;
Функция ПолучитьЗначениеНастройки(Ключ) Экспорт
    Если Ключ = "paths.root" Тогда Возврат Корень; КонецЕсли;
    Если Ключ = "localization.langs" Тогда Возврат СтрРазделить("ru", ","); КонецЕсли;
    ВызватьИсключение Ключ;
КонецФункции

Корень = ПолучитьИмяВременногоФайла() + "/";
Модули = Корень + "ru/OInt/tests/Modules/";
Индекс = "ru/cli/data/Classes/";
СоздатьКаталог(Модули);
Попытка
    СоздатьКаталог(Корень + Индекс + "index");
    КопироватьФайл("src/" + Индекс + "LibraryComposition.os", Корень + Индекс + "LibraryComposition.os");
    Для Каждого Файл Из НайтиФайлы("src/" + Индекс + "index", "*.json") Цикл
        КопироватьФайл(Файл.ПолноеИмя, Корень + Индекс + "index/" + Файл.Имя);
    КонецЦикла;
    КопироватьФайл(АргументыКоманднойСтроки[0], Модули + "OPIt_Check.os");
    ПодключитьСценарий("ci/os/internal/Classes/CLITestsMethods.os", "CLITestsMethods");
    Генератор = Новый CLITestsMethods(ЭтотОбъект);
    ВыходнойМодуль = Новый Файл(Корень + "ru/BSL/Tests/src/CommonModules/OPItc_Check/Module.bsl");
    Если Не ВыходнойМодуль.Существует() Или ВыходнойМодуль.Размер() = 0 Тогда
        ВызватьИсключение "Missing generated CLI BSL module";
    КонецЕсли;
    КопироватьФайл(Модули + "OPItc_Check.os", АргументыКоманднойСтроки[1]);
Исключение
    УдалитьФайлы(Корень);
    ВызватьИсключение;
КонецПопытки;
УдалитьФайлы(Корень);
]])
local log, status = O.capture({"oscript", script, script .. ".in", script .. ".out"})
local result = O.read(script .. ".out")
os.remove(script)
os.remove(script .. ".in")
os.remove(script .. ".out")
assert(status == 0 and result, log)
local _, count = result:gsub("ВыполнитьТестCLI", "")
assert(count == 8, result)
for _, expected in ipairs({
    'Пока Ложь Цикл Опции', '; Прервать; КонецЦикла;',
    'Соединение = OPI_MongoDB.ОткрытьСоединение("test");',
    'Опции.Вставить("memory", Данные[1]);',
    'Опции.Вставить("path", ПолучитьИмяВременногоФайла());',
    'Данные[0] = OPI_ПолучениеДанныхТестов.ВыполнитьТестCLI',
    'Опции); // END', 'Снаружи = ' .. call
}) do
    assert(result:find(expected, 1, true), expected .. "\n" .. result)
end
print("CLI test generation OK")
