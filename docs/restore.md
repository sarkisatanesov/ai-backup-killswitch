# Восстановление из бэкапа

Копии лежат в двух местах (если не менял конфиг):

- iCloud Drive → `AI-Backup/<имя мака>/`
- Google Drive → `AI-Backup/<имя мака>/`

Внутри: `current/` — последняя копия, `history/<дата>/` — старые версии изменённых и удалённых файлов.

Ниже `B` — путь к папке `current`, например:

```bash
B="$HOME/Library/Mobile Documents/com~apple~CloudDocs/AI-Backup/MacBook-Air/current"
```

> Если в iCloud включена «Оптимизация хранилища», часть файлов может лежать только в облаке. rsync скачает их сам, просто первый раз будет дольше.

## Вернуть всё в Claude Code

Закрой все окна Claude Code, потом:

```bash
rsync -a "$B/.claude/" ~/.claude/
cp "$B/.claude.json" ~/.claude.json      # MCP-серверы и настройки проектов
claude                                   # войти в аккаунт, если просит
```

После входа сессии видны как раньше: `claude --resume` в папке проекта.

## Перенести сессии на новый аккаунт

Сессии Claude Code хранятся локально, в `~/.claude/projects/`, а не на сервере. Поэтому при входе в другой аккаунт на том же маке они никуда не деваются: `claude --resume` их показывает.

Если ставишь всё на новый мак, скопируй `~/.claude` из бэкапа, как выше. Сессии привязаны к пути проекта: папка `-Users-ivan-dev-app` — это сессии проекта `/Users/ivan/dev/app`. Если на новом маке другое имя пользователя или проект лежит в другом месте, переименуй папку под новый путь:

```bash
mv ~/.claude/projects/-Users-ivan-dev-app ~/.claude/projects/-Users-petr-dev-app
```

Скиллы (`~/.claude/skills`), агенты, команды и `CLAUDE.md` начинают работать сразу.

## Вернуть один файл или старую версию

Удалённые и перезаписанные файлы лежат в `history/` по дате прогона. Найти все версии файла:

```bash
H="$(dirname "$B")/history"
find "$H" -path "*dev/app/src/main.py" | sort
```

Скопируй нужную версию обратно.

## Claude Desktop

Конфиг MCP — `claude_desktop_config.json`. Закрой приложение и верни файл:

```bash
cp "$B/Library/Application Support/Claude/claude_desktop_config.json" ~/Library/Application\ Support/Claude/
```

Локальные сессии агентов лежат в `local-agent-mode-sessions`. Они привязаны к аккаунту, так что в новом аккаунте приложение может их не показать. Сами файлы и результаты работы в папках `outputs/` можно открыть руками.

## Codex

```bash
rsync -a "$B/.codex/" ~/.codex/
codex login     # токен входа в бэкап не попадает, войти нужно заново
```

## Чаты claude.ai

Их нет в автоматическом бэкапе. Они в архиве, который приходит на почту после **Settings → Privacy → Export data**. В архиве JSON с перепиской: его можно открыть, искать по нему или отдать Claude как контекст.
