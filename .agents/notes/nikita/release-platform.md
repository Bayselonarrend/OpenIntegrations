# Версия клиента и кластера

Пакетный конфигуратор берёт `local.onecConfig` и `local.1cVersion` из `ci/config_global.json`. Кластер на этой машине — процесс `ragent` из установленной платформы. Эти версии должны совпадать.

Если клиент старше кластера, конфигуратор пишет `Различаются версии клиента и сервера` и без `/DisableStartupDialogs` ждёт окно. Стадия Release остаётся на `Start XML`, каталог выгрузки пустой, сборку снимают вручную. С `/DisableStartupDialogs` и `/DisableStartupMessages` тот же запуск завершается сразу, текст ошибки лежит в файле `/Out`.

`ЗапуститьКонфигуратор` в `ci/os/ReleaseFactory.os` добавляет эти ключи и печатает лог. Обновление базы в `IBUpdater.os` те же ключи ставит в командную строку. `release.jenkinsfile` и `edt_build.jenkinsfile` после checkout ветки кладут в рабочий каталог `ci/config_global.json` с `origin/main`: ветка issue иначе оставляет старый путь к клиенту. После смены платформы кластера править `local.onecConfig`, `local.onecClient`, `local.ibsrvPath` и `local.1cVersion`. `--platform-path` синтаксис-помощника `prepare-mcp.lua` берёт из каталога `local.onecConfig` на `origin/main`.
