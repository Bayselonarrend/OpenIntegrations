# FTPS и Range на стенде

FTPS — контейнер `delfer/alpine-ftp-server`. У этого образа нет переменных `CONF_`: `require_ssl_reuse` берётся из умолчания vsftpd и равен `YES`. Канал данных тогда отвечает `522 SSL connection failed: session reuse required`. `SIZE` по отсутствующему файлу отвечает `550 Could not get file size`. Файл появляется только после успешного канала данных. Если файл уже есть, `SIZE` отвечает `213`.

Образ читает `/etc/vsftpd/vsftpd.conf` из `/bin/start_vsftpd.sh`. Перед стартом в этот файл дописывается `require_ssl_reuse=NO`, если такой строки ещё нет. После этого список, загрузка, размер и скачивание проходят без повтора TLS-сессии.

Публичный `/range/100` стоит за IIS ARR. `system.webServer/diskCache/@byteRangeSegmentSize` был `256`: клиентский `Range: bytes=0-9` до httpbin доходил как `bytes=0-262143`, и тело в 100 байт отвечало `416`. Значение `0` оставляет исходный диапазон. Ответ `206`, `Content-Range: bytes 0-9/100`. Локальный httpbin на том же обработчике отдаёт `206` и при сегменте `256`. Кэш прокси и `minResponseBuffer` при этом остаются прежними.

Два задания тестов пушат коммит данных в одну ветку. Перед push задание делает `git fetch` и `git rebase --onto FETCH_HEAD HEAD~1`, затем повторяет push до пяти раз.
