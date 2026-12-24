#!/usr/bin/env bash
# Claude Code status line: model|context|weekly limit left|time to weekly reset|extra usage credit|5-hour limit left|
# time to 5-hour reset|countdowns to fixed deadlines, right-aligned. All times are differences only, so the local time zone applies throughout.
# Limits come from the session JSON when Claude provides them (Pro/Max), otherwise from quota-axi (cached 60 s,
# refreshed in the background so the status line never waits on the network).
input=$(cat)
cache_dir="${XDG_CACHE_HOME:-$HOME/.cache}/claude-statusline"
cache="$cache_dir/quota.json"

# One jq call for all values, one per line in this order (runs every second in every session).
{
  IFS= read -r model; IFS= read -r sid; IFS= read -r ctx
  IFS= read -r week; IFS= read -r week_reset; IFS= read -r five; IFS= read -r five_reset
  IFS= read -r session_dir
} < <(jq -r '.model.display_name // "?", .session_id // "", .context_window.used_percentage // "",
  (.rate_limits | .seven_day, .five_hour | .used_percentage // "", .resets_at // ""),
  (.workspace.project_dir // .workspace.current_dir // .cwd // "")' <<<"$input")
cave=""
[[ "$sid" =~ ^[A-Za-z0-9_-]+$ ]] && [ -s "$HOME/.claude/state/caveman/$sid" ] && cave=$(<"$HOME/.claude/state/caveman/$sid")

if [ -z "$week" ] || [ -z "$five" ]; then
  mkdir -p "$cache_dir"
  age=999
  [ -f "$cache" ] && age=$(( $(date +%s) - $(stat -c %Y "$cache") ))
  if [ "$age" -ge 60 ] && mkdir "$cache_dir/lock" 2>/dev/null; then
    ( quota-axi --full --json 2>/dev/null > "$cache.tmp" && [ -s "$cache.tmp" ] && mv "$cache.tmp" "$cache"; rmdir "$cache_dir/lock" ) >/dev/null 2>&1 &
  fi
  if [ -f "$cache" ]; then
    {
      IFS= read -r q_week; IFS= read -r q_week_reset; IFS= read -r q_five; IFS= read -r q_five_reset
    } < <(jq -r '([.. | objects | select(.provider? == "claude")][0].windows // []) as $w
      | ("seven_day", "five_hour") as $id | [$w[] | select(.id == $id)][0]
      | .percentUsed // "", .resetsAt // ""' "$cache" 2>/dev/null)
    [ -z "$week" ] && week=$q_week
    [ -z "$week_reset" ] && [ -n "$q_week_reset" ] && week_reset=$(date -d "$q_week_reset" +%s)
    [ -z "$five" ] && five=$q_five
    [ -z "$five_reset" ] && [ -n "$q_five_reset" ] && five_reset=$(date -d "$q_five_reset" +%s)
  fi
fi

# Prepaid extra usage credit in EUR, from the endpoint Claude Code itself uses. Cached 5 min and refreshed in the
# background. The cache is empty (field hidden) without credit, on any error or for a currency other than EUR.
# The OAuth token is read at run time and reaches curl on stdin only.
credit_cache="$cache_dir/credit.txt"
mkdir -p "$cache_dir"
cage=999999
[ -f "$credit_cache" ] && cage=$(( $(date +%s) - $(stat -c %Y "$credit_cache") ))
[ -n "$(find "$cache_dir/credit.lock" -maxdepth 0 -mmin +1 2>/dev/null)" ] && rmdir "$cache_dir/credit.lock" 2>/dev/null
if [ "$cage" -ge 300 ] && mkdir "$cache_dir/credit.lock" 2>/dev/null; then
  (
    trap 'rmdir "$cache_dir/credit.lock" 2>/dev/null' EXIT
    token=$(jq -r '.claudeAiOauth.accessToken // empty' "${CLAUDE_CONFIG_DIR:-$HOME/.claude}/.credentials.json")
    org=$(jq -r '.oauthAccount.organizationUuid // empty' "${CLAUDE_CONFIG_DIR:-$HOME}/.claude.json")
    value=""
    if [ -n "$token" ] && [ -n "$org" ]; then
      value=$(printf 'header = "Authorization: Bearer %s"\nheader = "anthropic-beta: oauth-2025-04-20"\n' "$token" |
        curl -sf -m 10 -K - "https://api.anthropic.com/api/oauth/organizations/$org/prepaid/credits" |
        jq -r '.balance.money | select(.currency == "EUR" and .amount_minor > 0)
          | (.amount_minor / pow(10; .exponent) * 100 | round) as $c
          | "\($c / 100 | floor),\($c % 100 + 100 | tostring | .[1:])"')
    fi
    printf '%s' "$value" > "$credit_cache.tmp" && mv "$credit_cache.tmp" "$credit_cache"
  ) >/dev/null 2>&1 &
fi
# A value older than 15 min (first draw after a pause, stuck refresh) is not shown.
credit=""
[ "$cage" -lt 900 ] && [ -s "$credit_cache" ] && credit=$(<"$credit_cache")

now=$(date +%s)
# Remaining share of a limit; the sources report the used share.
left_pct() { local used; used=$(printf '%.0f' "$1"); [ "$used" -gt 100 ] && used=100; printf '%s' $((100 - used)); }

parts=("$model")
[ -n "$cave" ] && parts+=("Caveman $cave")
[ -n "$ctx" ] && parts+=("ctx $(printf '%.0f' "$ctx")%")
[ -n "$week" ] && parts+=("Woche $(left_pct "$week")% frei")
if [ -n "$week_reset" ]; then
  left=$(( week_reset - now )); [ "$left" -lt 0 ] && left=0
  parts+=("Reset $(printf '%02dd %02d:%02d:%02d' $((left/86400)) $((left%86400/3600)) $((left%3600/60)) $((left%60)))")
fi
[ -n "$credit" ] && parts+=("Extra ${credit} €")
if [ -n "$five" ]; then
  parts+=("5h $(left_pct "$five")% frei")
  # A non-epoch value (ISO 8601) is converted first; without an offset date reads it as local time.
  case "$five_reset" in '') ;; *[!0-9]*) five_reset=$(date -d "$five_reset" +%s 2>/dev/null);; esac
  if [ -n "$five_reset" ]; then
    left=$(( five_reset - now ))
    # Nothing is printed for a reset that already passed, rather than a clamped or negative countdown.
    [ "$left" -gt 0 ] && parts+=("$(printf '%02d:%02d:%02d' $((left/3600)) $((left%3600/60)) $((left%60)))")
  fi
fi

line=$(IFS='|'; printf '%s' "${parts[*]}")

# Sticky: das neueste noch offene Lavish-Board als URL im Klartext (Terminals machen sie anklickbar), ganz rechts.
# Cache wird alle 30 s im Hintergrund erneuert (fm-board-link), die Statuszeile wartet nie darauf.
board_cache="$cache_dir/board.txt"
mkdir -p "$cache_dir"
bage=999
[ -f "$board_cache" ] && bage=$(( $(date +%s) - $(stat -c %Y "$board_cache") ))
# Eine Sperre, die aelter als eine Minute ist, ist verwaist und wird ersetzt; die Sperre faellt immer wieder weg.
[ -n "$(find "$cache_dir/board.lock" -maxdepth 0 -mmin +1 2>/dev/null)" ] && rmdir "$cache_dir/board.lock" 2>/dev/null
if [ "$bage" -ge 30 ] && mkdir "$cache_dir/board.lock" 2>/dev/null; then
  ( trap 'rmdir "$cache_dir/board.lock" 2>/dev/null' EXIT; fm-board-link "$session_dir" ) >/dev/null 2>&1 &
fi
board_plain=""; board_show=""
if [ -s "$board_cache" ]; then
  IFS='|' read -r b_url b_n b_time < "$board_cache"
  if [ -n "$b_url" ]; then
    if [ "${b_n:-0}" -gt 0 ] 2>/dev/null; then label="Board: ${b_n} offen"; col='\033[1;33m'; else label="Board"; col='\033[0m'; fi
    board_plain="|${label} ➜ ${b_url}"
    board_show=$(printf '|%b%s ➜ %s\033[0m' "$col" "$label" "${b_url}")
  fi
fi

# Ganz rechts: CPU-Last und RAM-Belegung (nur Linux, /proc). CPU aus der Differenz zum Vorwert in der Cache-Datei
# (kein sleep), RAM aus MemTotal/MemAvailable. Ohne /proc (macOS) bleibt das Feld weg.
sys_plain=""
if [ -r /proc/stat ] && [ -r /proc/meminfo ]; then
  read -r _ c_user c_nice c_sys c_idle c_iow c_irq c_sirq c_steal _ < /proc/stat
  c_total=$(( c_user + c_nice + c_sys + c_idle + c_iow + c_irq + c_sirq + c_steal ))
  c_idle_all=$(( c_idle + c_iow ))
  cpu_cache="$cache_dir/cpu.txt"
  cpu_pct=""
  if [ -s "$cpu_cache" ]; then
    read -r p_total p_idle p_pct < "$cpu_cache"
    if [ "$(( c_total - ${p_total:-0} ))" -gt 0 ] 2>/dev/null; then
      cpu_pct=$(( 100 * ( (c_total - p_total) - (c_idle_all - p_idle) ) / (c_total - p_total) ))
    else
      cpu_pct=${p_pct:-}
    fi
  fi
  printf '%s %s %s\n' "$c_total" "$c_idle_all" "${cpu_pct:-0}" > "$cpu_cache.tmp" && mv "$cpu_cache.tmp" "$cpu_cache"
  ram=$(awk '/^MemTotal:/{t=$2} /^MemAvailable:/{a=$2} END{if(t>0&&a!="")printf "%.1f/%.1f GB",(t-a)/1048576,t/1048576}' /proc/meminfo | tr . ,)
  if [ -n "$cpu_pct" ] && [ -n "$ram" ]; then sys_plain="|CPU ${cpu_pct}% RAM ${ram}"; fi
fi

width=$(( ${COLUMNS:-0} - 4 ))
# Befristete Countdowns, feste Zeitpunkte als Epoch: Reset-Frist 2026-12-25 08:59 +01:00, Ende der 2x-Aktion
# 2027-01-04 01:00 +01:00. Nach Ablauf und bei zu wenig Breite entfallen sie (unbekannte Breite: sie bleiben).
for deadline in "Frist 1798185540" "2x 1799020800"; do
  left=$(( ${deadline##* } - now ))
  [ "$left" -gt 0 ] || continue
  printf -v field '|%s %dd %02d:%02d' "${deadline% *}" $((left/86400)) $((left%86400/3600)) $((left%3600/60))
  if [ "$width" -le 0 ] || [ "$width" -ge $(( ${#line} + ${#field} + ${#board_plain} )) ]; then line="${line}${field}"; fi
done

full_plain="${line}${board_plain}"
full_show="${line}${board_show}"
# Die neuen Felder fallen als erste weg, wenn die Breite nicht reicht (unbekannte Breite: sie bleiben).
if [ -n "$sys_plain" ] && { [ "$width" -le 0 ] || [ "$width" -ge $(( ${#full_plain} + ${#sys_plain} )) ]; }; then
  full_plain="${full_plain}${sys_plain}"
  full_show="${full_show}${sys_plain}"
fi
if [ "$width" -gt "${#full_plain}" ]; then
  printf '%*s%b' $(( width - ${#full_plain} )) '' "$full_show"
else
  printf '%b' "$full_show"
fi
