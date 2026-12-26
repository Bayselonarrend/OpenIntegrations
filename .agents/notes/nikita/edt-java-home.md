# EDT и JAVA_HOME

`OpiBaseUpdate` и режим `edt` вызывают `1cedtcli`. `CommonTools.ЗапуститьВнешнееПриложение` передаёт процессу только machine PATH.

На стенде machine PATH начинается с Liberica JDK 25, а `JAVA_HOME` указывает на Axiom JDK 17. EDT 2025.1 пишет `Current Java version is not supported. One of 17.x versions is required`, затем экспорт падает на `Unsupported class file major version 69` и `XtextBuilder`. Повтор без смены Java снова берёт JDK 25.

Запуск внешнего процесса ставит `%JAVA_HOME%\bin` в начало PATH. Переставлять machine PATH из сеанса агента нельзя: нет прав администратора.
