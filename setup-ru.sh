#!/usr/bin/env bash
# setup-ru.sh - то же, что setup.sh, но на русском. Ставит мою панель на Android TV с этого Mac.
#   ./setup-ru.sh              всё целиком (сам найдёт ТВ в сети или спросит IP:порт)
#   ./setup-ru.sh --from ШАГ   продолжить с шага;  --to ШАГ  остановиться после шага
#   ./setup-ru.sh --undo       вернуть ТВ как было
SETUP_LANG=ru SETUP_SELF="$0" exec "$(dirname "$0")/setup.sh" "$@"
