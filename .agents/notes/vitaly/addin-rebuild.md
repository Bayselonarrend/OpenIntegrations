# Сборка add-in: пустой лог release.bat

Если комментарий сборки содержит только `release.bat завершился с кодом 1`, а в консоли перед этим `The system cannot find the path specified`, компилятора не было.

`ci/alpaca/rebuild-changed.lua` делает `pushd` в `src/addins/<name>` и перенаправляет вывод в относительный `ci/alpaca/out/release-<name>.log`. Cmd открывает файл уже из каталога компоненты, пути там нет, `release.bat` не стартует, лог пустой.

Чинить скрипт Никите: абсолютный путь лога через `A.abspath` до `pushd`. Код компоненты из-за этого сообщения не менять. Сообщение `fatal: ambiguous argument 'origin/addins-alpaca-<номер>'` до строки `Rebuilding` значит только то, что ветки компонент ещё нет; само по себе оно сборку не останавливает.
