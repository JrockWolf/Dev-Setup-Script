# shellcheck shell=bash
# ================================================================
#  Running things as the user, downloads, config files and services
# ================================================================

# ── Commands ─────────────────────────────────────────────────────
# Turns arguments into one string that a shell reads back unchanged.
quoted() {
    local arg out=""
    for arg; do out+="'${arg//\'/\'\\\'\'}' "; done
    printf '%s' "$out"
}

# as_user COMMAND [ARGUMENT...]
# Runs it as the person, in their home folder and with a clean environment.
as_user() {
    local name path=/usr/local/bin:/usr/bin:/bin:/usr/local/sbin:/usr/sbin:/sbin
    [ ! -d /run/current-system/sw/bin ] || path="/run/wrappers/bin:/run/current-system/sw/bin:$path"    # NixOS
    local -a vars=(
        "HOME=$USER_HOME" "USER=$USER_NAME" "LOGNAME=$USER_NAME" "SHELL=${USER_SHELL:-/bin/sh}" "PATH=$path"
        "LANG=${LANG:-C.UTF-8}" "TERM=dumb"
    )
    for name in http_proxy https_proxy all_proxy no_proxy HTTP_PROXY HTTPS_PROXY ALL_PROXY NO_PROXY \
        SSL_CERT_FILE CURL_CA_BUNDLE NODE_EXTRA_CA_CERTS PIP_CERT; do
        [ -z "${!name:-}" ] || vars+=("$name=${!name}")
    done
    [ ! -d "/run/user/$USER_ID" ] || vars+=("XDG_RUNTIME_DIR=/run/user/$USER_ID")
    (
        cd "$USER_HOME" || cd /
        if [ "$USER_NAME" = root ]; then exec env -i "${vars[@]}" "$@"
        elif have runuser; then exec runuser -u "$USER_NAME" -- env -i "${vars[@]}" "$@"
        elif have sudo; then exec sudo -n -u "$USER_NAME" -- env -i "${vars[@]}" "$@"
        elif have doas; then exec doas -u "$USER_NAME" env -i "${vars[@]}" "$@"
        else exec su -s /bin/sh -c "exec $(quoted env -i "${vars[@]}" "$@")" "$USER_NAME"
        fi
    )
}

# fetch URL [FILE]      to a file, or to stdout without one
fetch() {
    local file="${2:-$STATE/fetched}" try=1 rc
    while :; do
        if have curl; then
            curl -fsSL --retry 2 --retry-delay 2 --connect-timeout 20 --speed-limit 1000 --speed-time 60 \
                -o "$file" "$1"
        else
            wget -q --timeout=60 -O "$file" "$1"
        fi
        rc=$?
        # 22 (curl) and 8 (wget): the server said no, and will say it again.
        # Everything else can be a connection that broke off.
        case "$rc:$try" in 0:* | 22:* | 8:* | *:3) break ;; esac
        sleep 3
        try=$((try + 1))
    done
    if [ "$rc" -eq 0 ] && [ $# -lt 2 ]; then cat "$file"; fi
    return "$rc"
}

# For programs that download by themselves: the second time it mostly works
twice() { "$@" || { sleep 5; "$@"; }; }

# The newest release of a GitHub project, without using up the API limit
latest_release() {
    local url="https://github.com/$1/releases/latest"
    if have curl; then url="$(curl -fsSLI --retry 3 --connect-timeout 20 -o /dev/null -w '%{url_effective}' "$url")"
    else url="$(wget --server-response --spider "$url" 2>&1 | sed -n 's/^ *[Ll]ocation: *\([^ ]*\).*/\1/p' | tail -n 1)"
    fi
    case "$url" in */tag/*) echo "${url##*/tag/}" ;; *) return 1 ;; esac
}

# ── Config files ─────────────────────────────────────────────────
OURS='.config/dev-setup'      # below the user's home

user_dir() { as_user mkdir -p "$@"; }

# The terminal the configs should open. Alacritty is the one they are
# made for; some distros don't have it. foot only works on Wayland.
terminal() {
    local name
    for name in alacritty kitty $([ "$1" != wayland ] || echo foot) xterm; do
        if have "$name"; then echo "$name"; return; fi
    done
    echo alacritty
}

# render FILE TAG...
# Keeps or drops the blocks between "# [tag]" and "# [/tag]" lines. The
# machine type is always one of the tags.
render() {
    local file="$1" terminal
    shift
    case "$file" in
        */sway/* | */hyprland/*) terminal="$(terminal wayland)" ;;
        */alacritty/*) terminal=alacritty ;;
        *) terminal="$(terminal x11)" ;;
    esac
    awk -v tags="$MACHINE $*" '
        BEGIN { n = split(tags, list, " "); for (i = 1; i <= n; i++) on[list[i]] = 1 }
        /^[ \t]*(#|\/\/|--|;|!|\/\*)[ \t]*\[\/?[a-z0-9-]+\][ \t]*(\*\/)?[ \t]*$/ {
            tag = $0; sub(/^[^[]*\[/, "", tag); sub(/\].*$/, "", tag)
            if (substr(tag, 1, 1) == "/") { if (off > 0) off-- }
            else if (off > 0 || !(tag in on)) off++
            next
        }
        !off' "$file" | sed "s/alacritty/$terminal/g"
}

checksum() { sha256sum "$1" 2>/dev/null | cut -d' ' -f1; }

# A file that we didn't write, or that was edited since, is kept.
back_up() {
    local file="$1" list="$USER_HOME/$OURS/installed" copy
    [ -e "$file" ] || return 0
    grep -qsxF "$(checksum "$file")  $file" "$list" && return 0
    copy="$USER_HOME/$OURS/backup/$RUN_DATE/${file#"$USER_HOME"/}"
    user_dir "$(dirname "$copy")"
    as_user cp -pL "$file" "$copy" || return 1
    echo "kept $file as $copy"
    report note "Your previous config files are in ~/$OURS/backup/$RUN_DATE"
}

# put SOURCE DESTINATION [MODE] [TAG...]
# Renders configs/SOURCE into the user's home folder.
put() {
    local source="$SRC/configs/$1" file="$USER_HOME/$2" mode="${3:-644}" new="$STATE/rendered" list
    shift 2
    [ $# -eq 0 ] || shift
    render "$source" "$@" >"$new" || return 1
    user_dir "$(dirname "$file")"
    if ! cmp -s "$new" "$file"; then
        back_up "$file" || { problem "$file" "could not be backed up, so it was left alone"; return 1; }
    fi
    # Written by the user, so that the owner is right on every file system
    # shellcheck disable=SC2016  # expanded by the inner shell
    as_user sh -c 'cat >"$1.new" && chmod "$2" "$1.new" && mv -f "$1.new" "$1"' \
        sh "$file" "$mode" <"$new" || { problem "$file" "could not be written"; return 1; }
    list="$USER_HOME/$OURS/installed"
    user_dir "$USER_HOME/$OURS"
    # shellcheck disable=SC2016
    as_user sh -c '{ grep -vF "  $2" "$1" 2>/dev/null; printf "%s  %s\n" "$3" "$2"; } >"$1.new"; mv -f "$1.new" "$1"' \
        sh "$list" "$file" "$(checksum "$file")"
}

# ── Services ─────────────────────────────────────────────────────
service_file() {
    local dir
    case "$(init_system)" in
        systemd)
            for dir in /etc/systemd/system /run/systemd/system /usr/lib/systemd/system /lib/systemd/system; do
                [ -e "$dir/$1.service" ] && return 0
            done
            return 1
            ;;
        openrc | sysv) [ -x "/etc/init.d/$1" ] ;;
        runit) [ -d "/etc/sv/$1" ] || [ -d "/etc/runit/sv/$1" ] ;;
        dinit) [ -e "/etc/dinit.d/$1" ] || [ -e "/usr/lib/dinit.d/$1" ] || [ -e "/lib/dinit.d/$1" ] ;;
        s6) [ -d "/etc/s6/sv/$1" ] || [ -d "/etc/s6/adminsv/$1" ] ;;
        *) return 1 ;;
    esac
}

# service_enable NAME...    starts it at boot; the first name that exists counts
service_enable() {
    local name
    for name; do
        service_file "$name" || continue
        case "$(init_system)" in
            systemd) systemctl enable "$name.service" ;;
            openrc) rc-update add "$name" default ;;
            sysv) if have update-rc.d; then update-rc.d "$name" defaults; else chkconfig "$name" on; fi ;;
            dinit) dinitctl enable "$name" || dinitctl -o enable "$name" ;;
            s6) s6-rc-bundle-update add default "$name" ;;
            runit)
                if [ -d /etc/runit/sv ]; then       # Artix
                    ln -sfn "/etc/runit/sv/$name" "/etc/runit/runsvdir/default/$name"
                else                                # Void
                    ln -sfn "/etc/sv/$name" "/etc/runit/runsvdir/default/$name"
                fi
                ;;
        esac
        return
    done
    echo "no service called $*"
    return 1
}

service_disable() {
    service_file "$1" || return 0
    case "$(init_system)" in
        systemd) systemctl disable "$1.service" ;;
        openrc) rc-update del "$1" ;;
        sysv) if have update-rc.d; then update-rc.d "$1" remove; else chkconfig "$1" off; fi ;;
        dinit) dinitctl disable "$1" || dinitctl -o disable "$1" ;;
        s6) s6-rc-bundle-update delete default "$1" ;;
        runit) rm -f "/etc/runit/runsvdir/default/$1" ;;
    esac
}

service_enabled() {
    case "$(init_system)" in
        systemd) systemctl is-enabled --quiet "$1.service" 2>/dev/null ;;
        openrc) [ -e "/etc/runlevels/default/$1" ] || [ -e "/etc/runlevels/boot/$1" ] ;;
        sysv) ls /etc/rc[2345].d/S[0-9][0-9]"$1" >/dev/null 2>&1 ;;
        dinit) [ -e "/etc/dinit.d/boot.d/$1" ] ;;
        s6) [ -e "/etc/s6/adminsv/default/contents.d/$1" ] ;;
        runit) [ -e "/etc/runit/runsvdir/default/$1" ] ;;
        *) return 1 ;;
    esac
}

# Debian and Ubuntu start a service the moment it is unpacked. These would
# take the network or the screen away from whoever is watching, so they have
# to wait for the next boot. The mask itself is gone after a restart, too.
hold_services() {
    local name
    [ "$PM" = apt ] && [ -d /run/systemd/system ] || return 0
    for name in NetworkManager gdm3 lightdm sddm; do
        service_file "$name" && continue
        systemctl mask --runtime "$name.service" && echo "$name" >>"$STATE/held"
    done
}

release_services() {
    local name
    [ -f "$STATE/held" ] || return 0
    while read -r name; do systemctl unmask --runtime "$name.service" >/dev/null 2>&1; done <"$STATE/held"
    rm -f "$STATE/held"
}

# Starts a service right away. Fine if that fails: everything is enabled for
# the next boot, and a kernel update can make starting impossible until then.
service_start() {
    [ "$CONTAINER" = no ] || return 0
    service_file "$1" || return 0
    case "$(init_system)" in
        systemd) [ ! -d /run/systemd/system ] || timeout 60 systemctl start "$1.service" ;;
        openrc) rc-service "$1" start ;;
        sysv) service "$1" start ;;
        dinit) dinitctl start "$1" ;;
        *) ;;       # runit and s6 start what is enabled by themselves
    esac
    return 0
}
