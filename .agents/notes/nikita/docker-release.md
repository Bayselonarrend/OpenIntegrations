# Docker перед пакетами релиза

`OpiRelease` больше не вызывает WSL. deb и AppImage собираются в `opi-pack-deb`, rpm — в `opi-pack-rpm`.

Перед `ReleaseFactory.os` скрипт `ci/lua/docker-warmup.lua` проверяет Docker, при отсутствии образа собирает его из `ci/docker/packaging` и запускает пробный контейнер. Если повторный запуск не удался, сборка останавливается.

Репозиторий монтируется в контейнер как `/work`, Linux-движок из `local.engineLinux` — как `/engine`. Прогрев не останавливает Docker и не трогает сервисы стенда.
