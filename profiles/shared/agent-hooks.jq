# Trägt den Schutz vor gefährlichen Shell-Befehlen in die Hook-Einstellungen ein.
# Aufruf: jq --arg art claude|cursor -f agent-hooks.jq <einstellungen>
# Fremde Einträge bleiben, ein zweiter Lauf ändert nichts.
def skript: "\"$HOME/.local/share/agent-hooks/block-dangerous-shell.py\"";
def eigen: (.command // "") | contains("block-dangerous-shell");

# Steht in den Einstellungen selbst, damit es auch auffällt, wenn der Skriptordner fehlt.
def pruefung($felder):
  "if [ -n \"${FM_ALLOW_DANGEROUS:-}\" ]; then M='FM_ALLOW_DANGEROUS ist dauerhaft gesetzt. Das wirkt nicht und gehört entfernt.'; "
  + "elif " + skript + " --pruefen >/dev/null 2>&1; then exit 0; "
  + "else M='SCHUTZ VOR GEFÄHRLICHEN SHELL-BEFEHLEN FEHLT ODER IST DEFEKT (~/.local/share/agent-hooks/block-dangerous-shell.py). Sofort melden. Hook-Eintrag nicht entfernen, sondern das Skript zurückholen.'; fi; "
  + "printf '" + $felder + "\\n' \"$M\" \"$M\"";

if $art == "claude" then
  .hooks.PreToolUse = [{matcher: "Bash", hooks: [{type: "command", command: skript, timeout: 10}]}]
    + [(.hooks.PreToolUse // [])[] | select(any(.hooks[]?; eigen) | not)]
  | .hooks.SessionStart = [(.hooks.SessionStart // [])[] | select(any(.hooks[]?; eigen) | not)]
    + [{hooks: [{type: "command", timeout: 10, command: pruefung("{\"systemMessage\":\"%s\",\"hookSpecificOutput\":{\"hookEventName\":\"SessionStart\",\"additionalContext\":\"%s\"}}")}]}]
elif $art == "cursor" then
  .version //= 1
  | .hooks.beforeShellExecution = [{command: skript, timeout: 10}] + [(.hooks.beforeShellExecution // [])[] | select(eigen | not)]
  | .hooks.sessionStart = [(.hooks.sessionStart // [])[] | select(eigen | not)]
    + [{timeout: 10, command: pruefung("{\"user_message\":\"%s\",\"additional_context\":\"%s\"}")}]
else error("art muss claude oder cursor sein") end
