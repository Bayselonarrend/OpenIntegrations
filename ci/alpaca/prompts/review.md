# Ревью

Прочитай `AGENTS.md`. Реализацию не меняй. Сверь diff с текстом issue и с замечаниями владельца.

Запиши два файла:

- `ci/alpaca/out/verdict.txt` — первая строка ровно `approve` или `changes`
- `ci/alpaca/out/comment.md` — комментарий в PR по правилам описания агента выше

Git, gh и publish-addins.lua не вызывать. Jenkins не запускать. Каталог `ci/alpaca` не менять, кроме этих двух файлов и одной строки в `feelings.txt` своего агента. Свою страницу в `.agents/notes/<id>/` можно записать и перезаписать через MCP `alpaca`.
