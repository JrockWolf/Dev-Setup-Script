# shellcheck shell=bash
# ================================================================
#  What there is to choose from, and what suits this computer
#
#    name | group | title | commands | MB | weight | where
#
#  commands   tell whether it is there already; ~/ is the user's home
#  MB         roughly what it takes, with everything that comes along
#  weight     heavy ones are off at first if there is very little memory,
#             basic ones are the last to go if the disk is too small
#  where      the processors it is made for, or a package manager
#
#  A function called get_NAME installs each of them.
# ================================================================

APP_TABLE='
firefox   |browsers|Firefox         |firefox,firefox-esr              | 300|basic|any
brave     |browsers|Brave           |brave-browser,brave              | 450|heavy|x86_64 aarch64
librewolf |browsers|LibreWolf       |librewolf                        | 400|heavy|x86_64 aarch64
neovim    |editors |Neovim          |nvim                             |  50|basic|any
helix     |editors |Helix           |hx,helix                         | 200|light|any
vscode    |editors |VS Code         |code,code-oss                    |1000|heavy|x86_64 aarch64 armv7l
discord   |chat    |Discord         |discord,Discord                  | 400|heavy|x86_64
telegram  |chat    |Telegram        |telegram-desktop,Telegram        | 300|light|any
obs       |media   |OBS Studio      |obs                              | 400|heavy|any
vlc       |media   |VLC             |vlc                              | 300|light|any
spotify   |media   |Spotify         |spotify,spotify-launcher         | 400|heavy|x86_64
dopamine  |media   |Dopamine        |dopamine                         | 350|heavy|x86_64
obsidian  |notes   |Obsidian        |obsidian                         | 400|heavy|x86_64 aarch64
tools     |dev     |Git, tmux, gcc  |git-lfs                          | 350|basic|any
python    |dev     |Python          |pip3,pip                         |  50|basic|any
node      |dev     |Node.js         |~/.nvm/versions/node/*/bin/node  | 300|light|any
rust      |dev     |Rust            |~/.cargo/bin/rustc               |1550|light|any
go        |dev     |Go              |go                               | 300|light|any
java      |dev     |Java            |~/.sdkman/candidates/java/current| 350|light|any
docker    |dev     |Docker          |docker                           | 450|heavy|any
psql      |dev     |psql            |psql                             |  50|light|any
opencode  |dev     |opencode        |opencode,~/.opencode/bin/opencode,~/.nvm/versions/node/*/bin/opencode|350|light|x86_64 aarch64
beekeeper |dev     |Beekeeper Studio|beekeeper-studio                 | 450|heavy|x86_64 aarch64
paru      |dev     |AUR helper      |paru,yay                         | 700|heavy|pacman
fastfetch |shell   |fastfetch       |fastfetch                        |  20|basic|any
'

APP_ALL=()
APP_GROUPS=(browsers editors chat media notes dev shell)
declare -A APP_GROUP=() APP_TITLE=() APP_COMMANDS=() APP_MB=() APP_WEIGHT=() APP_WHERE=()

load_apps() {
    local name group title commands mb weight where
    while IFS='|' read -r name group title commands mb weight where; do
        [ -n "$where" ] || continue
        name="${name// /}"
        APP_ALL+=("$name")
        APP_GROUP[$name]="${group// /}"
        APP_TITLE[$name]="${title%"${title##*[! ]}"}"
        APP_COMMANDS[$name]="${commands// /}"
        APP_MB[$name]="${mb// /}"
        APP_WEIGHT[$name]="${weight// /}"
        APP_WHERE[$name]="$where"
    done <<<"$APP_TABLE"
}
load_apps

APPS=()             # what gets installed
APPS_CHOSEN=no      # yes = by option, so don't ask
APPS_ASKED=()       # these, then
APPS_SKIPPED=()     # and never these
WHY_OFF=()          # why something isn't suggested

group_title() {
    case "$1" in
        browsers) echo Browsers ;;
        editors) echo Editors ;;
        chat) echo Chat ;;
        media) echo Media ;;
        notes) echo Notes ;;
        dev) echo Development ;;
        shell) echo Shell ;;
        system) echo System ;;
    esac
}

is_in() {       # WORD LIST...
    local word="$1"
    shift
    [[ " $* " == *" $word "* ]]
}

wants_app() { is_in "$1" "${APPS[@]}"; }

# The apps behind names, groups and "all", in the order of the table
app_names() {
    local name
    for name in "${APP_ALL[@]}"; do
        if is_in "$name" "$@" || is_in "${APP_GROUP[$name]}" "$@" || is_in all "$@"; then echo "$name"; fi
    done
}

# Those of the chosen ones that belong to a group
group_apps() {
    local name
    for name in "${APPS[@]}"; do if [ "${APP_GROUP[$name]}" = "$1" ]; then echo "$name"; fi; done
}

app_titles() {
    local name text=""
    for name; do text+="${text:+, }${APP_TITLE[$name]}"; done
    echo "${text:-none}"
}

app_possible() {
    # The AUR only works for normal users
    if [ "$1" = paru ] && [ "$USER_NAME" = root ]; then return 1; fi
    # shellcheck disable=SC2086  # a list of words
    is_in any ${APP_WHERE[$1]} || is_in "$ARCH" ${APP_WHERE[$1]} || is_in "$PM" ${APP_WHERE[$1]}
}

app_there() {
    local command file
    # shellcheck disable=SC2088  # in the table the ~ is just a letter
    for command in ${APP_COMMANDS[$1]//,/ }; do
        case "$command" in
            "~/"*) for file in "$USER_HOME"/${command#"~/"}; do [ ! -e "$file" ] || return 0; done ;;
            *) if have "$command" && ! only_a_stub "$command"; then return 0; fi ;;
        esac
    done
    return 1
}

# ── Disk space ───────────────────────────────────────────────────
FLATHUB_BASE=1500   # MB that the apps from Flathub share

# These usually come from there
from_flathub() { is_in "$1" librewolf discord telegram spotify obsidian beekeeper; }

# What the plan takes: NEED MB on the system's disk, and NEED_HOME in the
# user's home folder if that is on another one
count_space() {
    local name wm_tools=no flathub=no system
    NEED=0 NEED_HOME=0
    for name in "${APPS[@]}"; do
        if app_there "$name"; then continue; fi
        case "$name" in
            node | rust | java | opencode) NEED_HOME=$((NEED_HOME + ${APP_MB[$name]})) ;;
            *) NEED=$((NEED + ${APP_MB[$name]})) ;;
        esac
        if from_flathub "$name"; then flathub=yes; fi
    done
    if [ "$flathub" = yes ] && [ ! -d /var/lib/flatpak/runtime/org.freedesktop.Platform ]; then
        NEED=$((NEED + FLATHUB_BASE))
    fi
    for name in "${WMS[@]}"; do
        if wm_installed "$name"; then continue; fi
        case "$name" in
            kde) NEED=$((NEED + 2800)) ;;
            cinnamon) NEED=$((NEED + 3500)) ;;
            xfce) NEED=$((NEED + $(if [ "$PM" = zypper ]; then echo 2700; else echo 1200; fi))) ;;  # with an office suite
            *) NEED=$((NEED + 50)) wm_tools=yes ;;
        esac
    done
    if [ "$wm_tools" = yes ] && ! have rofi; then NEED=$((NEED + 1500)); fi
    if wants hardware && is_in nvidia "${WANT_GPUS[@]}" && ! have nvidia-smi; then NEED=$((NEED + 2200)); fi
    # These keep what they downloaded
    case "$PM" in pacman | xbps) NEED=$((NEED * 13 / 10)) ;; esac
    # Temporary files
    ((NEED + NEED_HOME == 0)) || NEED=$((NEED + 500))

    system="$(system_folder)"
    FREE="$(free_space "$system")" FREE_HOME="$(free_space "$USER_HOME")"
    FREE="${FREE:-999999}" FREE_HOME="${FREE_HOME:-999999}"
    if [ "$(disk_of "$system")" = "$(disk_of "$USER_HOME")" ]; then NEED=$((NEED + NEED_HOME)) NEED_HOME=0; fi
}

# With a little room to breathe
it_fits() {
    count_space
    ((NEED + 1000 <= FREE && (NEED_HOME == 0 || NEED_HOME + 500 <= FREE_HOME)))
}

show_space() {
    if it_fits; then
        ((NEED + NEED_HOME == 0)) ||
            say "  This takes about $(in_gb $((NEED + NEED_HOME))), and $(in_gb "$FREE") are free."
    elif ((NEED + 1000 > FREE)); then
        say "  ${YELLOW}This takes about $(in_gb "$NEED"), and only $(in_gb "$FREE") are free.${NC}"
    else
        say "  ${YELLOW}$USER_HOME needs about $(in_gb "$NEED_HOME"), and only $(in_gb "$FREE_HOME") are free there.${NC}"
    fi
}

# ── What to start with ───────────────────────────────────────────
without_app() {
    local name
    local -a left=()
    for name in "${APPS[@]}"; do [ "$name" = "$1" ] || left+=("$name"); done
    APPS=("${left[@]}")
}

# The one to leave out first if there is too little space: the biggest, each
# with its share of what Flathub needs, and the basics only at the very end
first_to_go() {
    local name mb flathub=0
    for name in "${APPS[@]}"; do if from_flathub "$name"; then flathub=$((flathub + 1)); fi; done
    for name in "${APPS[@]}"; do
        if app_there "$name"; then continue; fi
        mb="${APP_MB[$name]}"
        if from_flathub "$name"; then mb=$((mb + FLATHUB_BASE / flathub)); fi
        if [ "${APP_WEIGHT[$name]}" != basic ]; then mb=$((mb + 10000)); fi
        echo "$mb $name"
    done | sort -rn | head -n 1 | cut -d' ' -f2
}

# Everything that suits this computer
suggest_apps() {
    local name
    local -a heavy=() big=()
    APPS=()
    for name in "${APP_ALL[@]}"; do
        if ! app_possible "$name" || is_in "$name" "${APPS_SKIPPED[@]}"; then continue; fi
        if [ "${APP_WEIGHT[$name]}" = heavy ] && little_memory && ! app_there "$name"; then heavy+=("$name")
        else APPS+=("$name")
        fi
    done
    while ! it_fits; do
        name="$(first_to_go)"
        [ -n "$name" ] || break
        big+=("$name")
        without_app "$name"
    done
    [ "${#heavy[@]}" -eq 0 ] || WHY_OFF+=("$(memory_gb) GB of memory are not much for $(app_titles "${heavy[@]}")")
    if [ "${#big[@]}" -gt 0 ]; then
        mapfile -t big < <(app_names "${big[@]}")
        WHY_OFF+=("there is not enough disk space for $(app_titles "${big[@]}")")
    fi
}

# What was asked for, or chosen the last time, or what suits this computer
decide_apps() {
    local name
    local -a names=()
    WHY_OFF=()
    if [ "$APPS_CHOSEN" = yes ]; then names=("${APPS_ASKED[@]}")
    elif [ -n "$LAST_APPS" ]; then read -ra names <<<"$LAST_APPS"
    else
        suggest_apps
        return
    fi
    APPS=()
    for name in "${APP_ALL[@]}"; do
        if ! is_in "$name" "${names[@]}" || is_in "$name" "${APPS_SKIPPED[@]}"; then continue; fi
        if app_possible "$name"; then APPS+=("$name"); fi
    done
}

# What doesn't exist for this processor
impossible_apps() {
    local name
    local -a names=()
    for name in "${APP_ALL[@]}"; do
        if [ "${APP_WHERE[$name]}" != pacman ] && ! app_possible "$name"; then names+=("$name"); fi
    done
    if [ "${#names[@]}" -gt 0 ]; then app_titles "${names[@]}"; fi
}

# ── The checklist ────────────────────────────────────────────────
MENU=()             # what the numbers on it stand for

menu_names() {      # GROUP
    local name
    if [ "$1" = system ]; then
        # Arch only supports fully upgraded systems, so there is no choice
        if [ "$PACKAGES" = yes ] && [ "$PM" != pacman ]; then echo upgrade; fi
        if can_do_hardware; then echo hardware; fi
        return
    fi
    for name in $(app_names "$1"); do if app_possible "$name"; then echo "$name"; fi; done
}

menu_title() {
    case "$1" in
        upgrade) echo "System upgrade" ;;
        hardware) echo "Drivers, power" ;;
        *) echo "${APP_TITLE[$1]}" ;;
    esac
}

is_on() { wants_app "$1" || wants "$1"; }

# say_wrapped COLOR TEXT
say_wrapped() {
    local line
    while IFS= read -r line; do say "  $1${line% }${1:+$NC}"; done < <(fold -s -w 76 <<<"$2")
}

show_checklist() {
    local group name mark line cells there=no text
    MENU=()
    say ""
    say "${BOLD}What do you want to install?${NC}"
    say ""
    for group in "${APP_GROUPS[@]}" system; do
        line="$(printf '  %-12s' "$(group_title "$group")")" cells=0
        for name in $(menu_names "$group"); do
            MENU+=("$name")
            if ((cells == 3)); then
                say "${line%"${line##*[! ]}"}"
                line="              " cells=0
            fi
            mark="[ ]"
            if is_on "$name"; then
                mark="${GREEN}[x]${NC}"
                if [ "$group" != system ] && app_there "$name"; then mark="${GREEN}[*]${NC}" there=yes; fi
            fi
            line+="$(printf '%2d %s %-16s' "${#MENU[@]}" "$mark" "$(menu_title "$name")")"
            cells=$((cells + 1))
        done
        [ "$cells" -eq 0 ] || say "${line%"${line##*[! ]}"}"
    done
    say ""
    if [ "$there" = yes ]; then say "  [x] gets installed   [ ] doesn't   [*] is there already"
    else say "  [x] gets installed   [ ] doesn't"
    fi
    for text in "${WHY_OFF[@]}"; do say_wrapped "$YELLOW" "Off at first: $text."; done
    text="$(impossible_apps)"
    [ -z "$text" ] || say_wrapped "" "Not made for $ARCH processors: $text."
    show_space
}

# Switches these off if all of them are on, otherwise on
switch_apps() {
    local name all_on=yes
    for name; do is_on "$name" || all_on=no; done
    for name; do
        if is_in "$name" "${PARTS_ALL[@]}"; then
            without_part "$name"
            [ "$all_on" = yes ] || PARTS+=("$name")
        else
            without_app "$name"
            [ "$all_on" = yes ] || APPS+=("$name")
        fi
    done
    # Back into the order of the table
    mapfile -t APPS < <(app_names "${APPS[@]}")
}

# What one word of the answer stands for: a number, a range, a name, a group
chosen_names() {
    local i name
    if [[ "$1" =~ ^([0-9]{1,2})(-([0-9]{1,2}))?$ ]]; then
        for ((i = 10#${BASH_REMATCH[1]}; i <= 10#${BASH_REMATCH[3]:-${BASH_REMATCH[1]}}; i++)); do
            if ((i >= 1 && i <= ${#MENU[@]})); then echo "${MENU[i - 1]}"; fi
        done
    else
        for name in "${MENU[@]}"; do
            if [ "$name" = "$1" ] || [ "${APP_GROUP[$name]:-}" = "$1" ]; then echo "$name"; fi
        done
    fi
}

ask_apps() {
    local word name
    local -a words names unknown=()
    while :; do
        show_checklist
        for word in "${unknown[@]}"; do say "  ${YELLOW}$word is not on the list.${NC}"; done
        unknown=()
        say "  Numbers switch something on or off, for example 3,14-16. Also: all, none."
        ask "Your choice, or Enter to go on" ok
        [ "${REPLY,,}" != ok ] || return 0
        read -ra words <<<"${REPLY//,/ }"
        for word in "${words[@]}"; do
            word="${word,,}"
            case "$word" in
                none) APPS=() ;;
                all) APPS=(); for name in $(app_names all); do if app_possible "$name"; then APPS+=("$name"); fi; done ;;
                *)
                    mapfile -t names < <(chosen_names "$word")
                    if [ "${#names[@]}" -gt 0 ]; then switch_apps "${names[@]}"
                    else unknown+=("$word")
                    fi
                    ;;
            esac
        done
    done
}

choose_apps() {
    decide_apps
    if [ "$APPS_CHOSEN" = no ] && [ "$ASSUME_YES" = no ]; then
        ask_apps
        SAVE_CHOICES=yes
    fi
}

# Each one on its own, so that the next still gets its turn if one breaks
install_app() {
    rm -f "$STATE/got"
    ( "get_$1"; : >"$STATE/got" )
    [ -e "$STATE/got" ] || problem "${APP_TITLE[$1]}" "stopped halfway, see $LOG"
}

install_group() {
    local name
    for name in $(group_apps "$1"); do accounted_for "${APP_TITLE[$name]}" install_app "$name"; done
}

# ── The next time ────────────────────────────────────────────────
# Starting it again suggests what was chosen the last time. So if a download
# failed, pressing Enter a few times is enough to get what is missing.
LAST_MACHINE="" LAST_WMS="" LAST_APPS="" LAST_PARTS=""
SAVE_CHOICES=no

save_choices() {
    [ "$SAVE_CHOICES" = yes ] || return 0
    user_dir "$USER_HOME/$OURS"
    # shellcheck disable=SC2016  # expanded by the inner shell
    printf '%s\n' "# What you chose, suggested again the next time" "machine=$MACHINE" \
        "wm=${WMS[*]:-none}" "apps=${APPS[*]:-none}" "parts=${PARTS[*]:-none}" |
        as_user sh -c 'cat >"$1"' sh "$USER_HOME/$OURS/choices"
}

load_choices() {
    local key value
    while IFS='=' read -r key value; do
        value="${value//[!a-z0-9 ]/}"
        case "$key" in
            machine) LAST_MACHINE="$value" ;;
            wm) LAST_WMS="$value" ;;
            apps) LAST_APPS="$value" ;;
            parts) LAST_PARTS="$value" ;;
        esac
    done < <(cat "$USER_HOME/$OURS/choices" 2>/dev/null)
}
