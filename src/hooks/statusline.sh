#!/bin/bash
# Status line: current model, then the caveman badge when the plugin is active.

INPUT=$(cat)
MODEL=$(printf '%s' "$INPUT" | jq -r '.model.display_name // .model.id // empty' 2>/dev/null | tr -d '\000-\037')
[ -n "$MODEL" ] && printf '\033[36m[%s]\033[0m ' "$MODEL"

# Resolve the newest installed caveman version so plugin updates don't break this.
CAVEMAN=$(ls -t "$HOME"/.claude/plugins/cache/caveman/caveman/*/src/hooks/caveman-statusline.sh 2>/dev/null | head -1)
[ -n "$CAVEMAN" ] && bash "$CAVEMAN"
exit 0
