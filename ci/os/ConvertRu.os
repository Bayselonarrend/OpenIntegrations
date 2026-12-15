#Использовать "./internal"
#Использовать "./internal/Classes/internal"

// Русская BSL в src/ru/OInt. Тот же ConversionMethods, что в основной сборке, без остальных шагов.

Процедура ПриСозданииОбъекта()

	ДанныеПроекта = Новый ProjectData;
	Обработчик = Новый ConversionMethods(ДанныеПроекта);

КонецПроцедуры
