#Использовать "./internal"
#Использовать "./internal/Classes/internal"
#Использовать "../../src/ru/OInt/tools/http"
#Использовать "../../src/ru/OInt/tools/main"

ДанныеПроекта = Новый ProjectData;
ПолеТокена = ДанныеПроекта.ПолучитьЗначениеНастройки("github.tokenField");
Токен = ДанныеПроекта.ПолучитьЗначениеСекретныхДанных(ПолеТокена);
Запрос = OPI_ЗапросыHTTP.НовыйЗапрос()
    .Инициализировать("https://api.github.com/repos/Bayselonarrend/OpenIntegrations/releases/latest")
    .ДобавитьBearerАвторизацию(Токен)
    .ОбработатьЗапрос("GET");

Если Запрос.ВернутьОтвет().КодСостояния <> 200 Тогда
    ВызватьИсключение "Cannot resolve latest release";
КонецЕсли;
Релиз = Запрос.ВернутьОтветКакJSONКоллекцию();
Если Релиз["draft"] Или Релиз["prerelease"] Тогда
    ВызватьИсключение "Expected a published stable release";
КонецЕсли;
Сообщить("stable-version=" + Релиз["tag_name"]);
