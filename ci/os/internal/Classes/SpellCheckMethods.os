#Использовать "./internal"

#Область СлужебныйПрограммныйИнтерфейс

Процедура ПриСозданииОбъекта(Знач ДанныеПроекта_ = Неопределено)

	Если ДанныеПроекта_ = Неопределено Тогда
		ДанныеПроекта = Новый ProjectData;
	Иначе
		ДанныеПроекта = ДанныеПроекта_;
	КонецЕсли;

	CommonTools.СообщитьПроцесс("Spell check");

	Команда = "cspell ";
	Если ПолучитьПеременнуюСреды("OPI_CSPELL_READY") <> "true" Тогда
		CommonTools.ЗапуститьПриложениеВКонсоли("npm install -g -D cspell", , Истина);
		CommonTools.ЗапуститьПриложениеВКонсоли("npm install -g -D @cspell/dict-ru_ru", , Истина);
		Команда = "npx cspell ";
	КонецЕсли;
	CommonTools.ЗапуститьПриложениеВКонсоли(Команда + "lint ""./src/ru/BSL/OpenIntegrations/**/*.bsl"" --config ./service/cspell.json --locale ""en,ru"" -u", , Истина);
	CommonTools.ЗапуститьПриложениеВКонсоли(Команда + "lint ""./docs/**/md/Instructions/*.md"" --config ./service/cspell.json --locale ""en,ru"" -u", , Истина);
	CommonTools.ЗапуститьПриложениеВКонсоли(Команда + "lint ""./docs/**/md/Start/*.md"" --config ./service/cspell.json --locale ""en,ru"" -u", , Истина);

КонецПроцедуры

#КонецОбласти
