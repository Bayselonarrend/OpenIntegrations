# WSL перед пакетами релиза

Сборка deb вызывает `wsl -d Ubuntu`. Если экземпляр не создаётся, строка `Wsl/Service/CreateInstance/HCS_E_CONNECTION_TIMEOUT`, и `OpiRelease` падает до rpm и AppImage. Рядом при этом могут быть запущены `OracleLinux_9_5` и `docker-desktop`. `wsl --shutdown` снимает застревание: после него Ubuntu и Oracle Linux снова отвечают на `wsl -d <имя> -e true`.

Остановка WSL гасит и `docker-desktop`. Порты стенда после этого нужно проверить. Если закрыто четыре или больше, Docker поднимается заново, как в `ci/lua/ensure-stand.lua`.

После такого перезапуска опубликованный порт базы может отвечать чужим сервером. Конфигуратор ходит на `localhost` и пишет `Сеанс работы завершен администратором`, а в журнале платформы строка `database does not exist`. Контейнер информационных баз при этом жив и базы на месте: запуск сессии на его порту проходит без SCRAM и сразу отдаёт `application_name`. Чужой сервер на том же порту просит SCRAM. `docker restart postgres-plain` возвращает порт на контейнер информационных баз. `ci/lua/wsl-warmup.lua` делает эту проверку после старта дистрибутивов и после восстановления Docker.

`ReleaseFactory.os` берётся из ветки сборки и сам WSL не повторяет. Повтор живёт в `ci/lua/wsl-warmup.lua`. `release.jenkinsfile` читается с main и перед `oscript` забирает этот скрипт и `ci/lib/os.lua` с `origin/main`. Имена дистрибутивов скрипт читает из `ci/config_global.json` рабочего каталога, поле `wslDistro`.
