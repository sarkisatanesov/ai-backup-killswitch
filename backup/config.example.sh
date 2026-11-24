# shellcheck disable=SC2034  # файл подключается из скриптов бэкапа
# Настройки бэкапа. Установщик копирует этот файл в ~/.config/ai-backup/config.sh
# и сам подставляет пути к iCloud и Google Drive, если находит их.
# Файл читается bash'ем, поэтому синтаксис — как в shell-скрипте.

# ── Куда класть копии ──────────────────────────────────────────────
# Две независимые копии. Если одна папка недоступна (Google Drive не запущен,
# закончилось место в iCloud), вторая всё равно обновится.
# Пустое значение = эта копия выключена.
DEST_1="$HOME/Library/Mobile Documents/com~apple~CloudDocs/AI-Backup"
DEST_2=""   # например: "$HOME/Library/CloudStorage/GoogleDrive-you@gmail.com/My Drive/AI-Backup"

# ── Что бэкапить ──────────────────────────────────────────────────
# Пути, которых нет на диске, просто пропускаются.
SOURCES=(
  # Claude Code: сессии (projects/), история правок файлов (file-history/),
  # скиллы, агенты, команды, память (CLAUDE.md), настройки, планы, плагины
  "$HOME/.claude"
  # Глобальный конфиг Claude Code: MCP-серверы, настройки проектов
  "$HOME/.claude.json"
  # Claude Desktop: конфиг MCP и локальные сессии агентов
  "$HOME/Library/Application Support/Claude/claude_desktop_config.json"
  "$HOME/Library/Application Support/Claude/local-agent-mode-sessions"
  # Codex CLI: сессии, конфиг, AGENTS.md (auth.json исключён ниже)
  "$HOME/.codex"

  # Твои проекты. Раскомментируй и поправь:
  # "$HOME/dev"
  # "$HOME/Projects"
)

# ── Что не копировать ─────────────────────────────────────────────
# Шаблоны rsync. Сюда же попадают файлы с токенами входа:
# их всё равно нельзя перенести на другой мак, а светить в облаке незачем.
EXCLUDES=(
  ".credentials.json"
  "auth.json"
  "node_modules"
  ".venv"
  "venv"
  "__pycache__"
  ".next"
  ".turbo"
  ".cache"
  "DerivedData"
  "Pods"
  ".DS_Store"
  "*.tmp"
  ".claude/debug"
  ".claude/shell-snapshots"
  ".claude/statsig"
)

# ── История версий ────────────────────────────────────────────────
# При каждом прогоне изменённые и удалённые файлы не теряются, а переезжают
# в history/<дата>. Сколько дней их хранить:
KEEP_HISTORY_DAYS=30

# ── Проверка копий ────────────────────────────────────────────────
# Копия считается устаревшей, если последний успешный бэкап старше N часов.
MAX_AGE_HOURS=6
# Сколько случайных файлов сверять по контрольной сумме при ежедневной проверке
VERIFY_SAMPLE=25

# ── Напоминание про экспорт чатов ─────────────────────────────────
# Чаты claude.ai автоматически не выгружаются, только вручную через
# Settings → Privacy → Export data. Раз в N дней придёт напоминание.
EXPORT_REMIND_DAYS=14
# Что открыть по клику на напоминание
EXPORT_URL="https://claude.ai/settings"

# ── Уведомления ───────────────────────────────────────────────────
# 1 = показывать уведомления macOS об ошибках и напоминания, 0 = только лог
NOTIFY=1
