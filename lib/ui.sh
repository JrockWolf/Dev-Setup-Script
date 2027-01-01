# shellcheck shell=bash
# ================================================================
#  Output, questions, steps and the final report
# ================================================================

LOG=""            # everything the commands print
STATE=""          # temporary folder for this run
VERBOSE=no        # yes = show command output instead of hiding it in the log
ASSUME_YES=no     # yes = never ask, take the default answers

shopt -s extglob  # for the pattern in say()

# fd 3 always reaches the person, also while a step writes to the log
exec 3>&1

LIVE=no           # yes = a terminal whose last line can be redrawn
RED="" GREEN="" PURPLE="" CYAN="" YELLOW="" BOLD="" NC=""
if [ -t 3 ] && [ "${TERM:-dumb}" != dumb ]; then
    LIVE=yes
    if [ -z "${NO_COLOR:-}" ]; then
        RED=$'\033[0;31m' GREEN=$'\033[0;32m' PURPLE=$'\033[0;35m'
        CYAN=$'\033[0;36m' YELLOW=$'\033[0;33m' BOLD=$'\033[1m' NC=$'\033[0m'
    fi
fi

have() { command -v "$1" >/dev/null 2>&1; }

# One line for the person, with a plain copy in the log.
say() {
    if [ "$LIVE" = yes ]; then printf '\r\033[K' >&3; fi
    printf '%s\n' "$*" >&3
    local plain="$*"
    if [ -n "$LOG" ]; then printf '%s\n' "${plain//$'\033['*([0-9;])m/}" >>"$LOG"; fi
}

header()  { say ""; say "${BOLD}${PURPLE}══ $* ══${NC}"; }
info()    { say "${CYAN}[INFO]${NC}  $*"; }
warn()    { say "${YELLOW}[WARN]${NC}  $*"; }
die()     { say "${RED}[FAIL]${NC}  $*"; exit 1; }

# ── What happened ────────────────────────────────────────────────
# Steps run in subshells, so results are kept in a file.
report()   { printf '%s\t%s\t%s\n' "$1" "$2" "${3:-}" >>"$STATE/report"; }
ok()       { report ok "$1" "${2:-}"; say "${GREEN}[ OK ]${NC}  $1${2:+  ${CYAN}($2)${NC}}"; }
skipped()  { report skip "$1" "$2"; say "${YELLOW}[SKIP]${NC}  $1: $2"; }
problem()  { report fail "$1" "$2"; say "${RED}[FAIL]${NC}  $1: $2"; }
remember() { report note "$1"; }      # only shown at the end

results() { awk -F'\t' -v kind="$1" '$1 == kind && !seen[$0]++' "$STATE/report" 2>/dev/null; }

# ── Questions ────────────────────────────────────────────────────
# ask QUESTION DEFAULT      the answer is in $REPLY
ask() {
    REPLY="$2"
    if [ "$ASSUME_YES" = yes ]; then return 0; fi
    printf '%s %s[%s]%s: ' "$1" "$BOLD" "$2" "$NC" >&3
    IFS= read -r REPLY || { echo >&3; die "The terminal was closed before the questions were answered."; }
    REPLY="${REPLY#"${REPLY%%[![:space:]]*}"}"      # spaces around the answer
    REPLY="${REPLY%"${REPLY##*[![:space:]]}"}"
    [ -n "$REPLY" ] || REPLY="$2"
}

# confirm QUESTION yes|no   succeeds if the answer is yes
confirm() {
    while :; do
        ask "$1" "$2"
        case "${REPLY,,}" in
            y | yes) return 0 ;;
            n | no) return 1 ;;
            *) say "  Please answer yes or no." ;;
        esac
    done
}

# ── Steps ────────────────────────────────────────────────────────
# A single line with the elapsed time and the newest line of the log
show_progress() {
    local start=$SECONDS frames='|/-\' i=0 width last passed
    trap 'exit 0' TERM
    while sleep 0.5; do
        width="$(stty size <&3 2>/dev/null)"
        width="${width#* }"
        ((${width:-0} > 20)) || width=80        # some terminals don't say
        last="$(tail -c 600 "$LOG" 2>/dev/null | tr '\r' '\n' | LC_ALL=C tr -cd '[:print:]\n' |
            grep -v '^ *$' | tail -n 1)"
        passed=$((SECONDS - start))
        printf '\r\033[K  %s %d:%02d  %s' "${frames:i++%4:1}" \
            $((passed / 60)) $((passed % 60)) "${last:0:width-14}" >&3
    done
}

# step TITLE FUNCTION [ARGUMENT...]
# Runs in a subshell: nothing that goes wrong in one step reaches the next.
step() {
    local title="$1" spinner="" finished="$STATE/finished"
    shift
    header "$title"
    rm -f "$finished"
    if [ "$VERBOSE" = yes ]; then
        ( "$@"; : >"$finished" ) 2>&1 </dev/null | tee -a "$LOG" >&3
    else
        if [ "$LIVE" = yes ]; then
            show_progress &
            spinner=$!
        fi
        ( "$@"; : >"$finished" ) >>"$LOG" 2>&1 </dev/null
        if [ -n "$spinner" ]; then
            kill "$spinner" 2>/dev/null
            wait "$spinner" 2>/dev/null
            printf '\r\033[K' >&3
        fi
    fi
    [ -e "$finished" ] || problem "$title" "stopped halfway, see $LOG"
}

outcomes() { grep -cE '^(ok|skip|fail)' "$STATE/report"; }

# accounted_for TITLE COMMAND...
# What was asked for by name has to show up in the report in any case, also if
# the command gives up without a word.
accounted_for() {
    local before
    before="$(outcomes)"
    "${@:2}"
    [ "$(outcomes)" -gt "$before" ] || problem "$1" "could not be set up, see $LOG"
}

print_report() {
    local kind name detail problems absent
    absent="$(results absent | cut -f 2 | paste -sd, - | sed 's/,/, /g')"
    [ -z "$absent" ] || remember "$DISTRO_NAME has no package for: $absent. Everything else works without."
    header "Result"
    while IFS=$'\t' read -r kind name detail; do
        say "${GREEN}[ OK ]${NC}  $name${detail:+  ${CYAN}($detail)${NC}}"
    done < <(results ok)
    while IFS=$'\t' read -r kind name detail; do
        say "${YELLOW}[SKIP]${NC}  $name: $detail"
    done < <(results skip)
    problems="$(results fail | wc -l)"
    if [ "$problems" -gt 0 ]; then
        say ""
        say "${BOLD}${RED}Not everything worked:${NC}"
        while IFS=$'\t' read -r kind name detail; do
            say "${RED}[FAIL]${NC}  $name: $detail"
        done < <(results fail)
        say "        Running the same command again retries only what is missing."
    fi
    if [ -n "$(results note)" ]; then
        say ""
        say "${BOLD}${PURPLE}Good to know:${NC}"
        while IFS=$'\t' read -r kind name detail; do
            say "  - $name"
        done < <(results note)
    fi
    say ""
    say "Full log: $LOG"
    [ "$problems" -eq 0 ]
}
