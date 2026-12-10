# WSL перед пакетами релиза

Сборка deb вызывает `wsl -d Ubuntu`. Если экземпляр не создаётся, строка `Wsl/Service/CreateInstance/HCS_E_CONNECTION_TIMEOUT`, и `OpiRelease` падает до rpm и AppImage. Рядом при этом могут быть запущены `OracleLinux_9_5` и `docker-desktop`. `wsl --shutdown` снимает застревание: после него Ubuntu и Oracle Linux снова отвечают на `wsl -d <имя> -e true`.

Остановка WSL гасит и `docker-desktop`. Порты стенда после этого нужно проверить. Если закрыто четыре или больше, Docker поднимается заново, как в `ci/lua/ensure-stand.lua`.

`ReleaseFactory.os` берётся из ветки сборки и сам WSL не повторяет. Повтор живёт в `ci/lua/wsl-warmup.lua`. `release.jenkinsfile` читается с main и перед `oscript` забирает этот скрипт и `ci/lib/os.lua` с `origin/main`. Имена дистрибутивов скрипт читает из `ci/config_global.json` рабочего каталога, поле `wslDistro`.
