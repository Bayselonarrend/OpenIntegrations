# WSL перед пакетами релиза

Сборка deb вызывает `wsl -d Ubuntu`. Если экземпляр не создаётся, возникает `Wsl/Service/CreateInstance/HCS_E_CONNECTION_TIMEOUT`, и `OpiRelease` падает до rpm и AppImage. При этом `OracleLinux_9_5` и `docker-desktop` могут продолжать работать.

При таймауте прогрев через пять секунд повторяет запуск только того дистрибутива, который не ответил. Если повтор не помог, сборка останавливается. Остальные ошибки завершают прогрев сразу.

WSL и Docker Desktop общие для сборок и сервисов стенда. Прогрев не останавливает WSL, не перезапускает Docker и контейнеры и не проверяет PostgreSQL.

`ReleaseFactory.os` берётся из ветки сборки и сам WSL не повторяет. Повтор живёт в `ci/lua/wsl-warmup.lua`. `release.jenkinsfile` читается с main и перед `oscript` забирает этот скрипт и `ci/lib/os.lua` с `origin/main`. Имена дистрибутивов скрипт читает из `ci/config_global.json` рабочего каталога, поле `wslDistro`.
