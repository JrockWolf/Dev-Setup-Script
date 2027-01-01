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
        # Not sudo or doas: unless they were told otherwise, they refuse even root
        elif have su; then exec su -s /bin/sh -c "exec $(quoted env -i "${vars[@]}" "$@")" "$USER_NAME"
        else exec chroot --userspec="$USER_NAME" --skip-chdir / env -i "${vars[@]}" "$@"     # tiny containers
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
# Keeps or drops the blocks between "# [tag]" and "# [/tag]" lines. What
# machine_tags says always applies. In a [scaled] block all numbers grow with
# the scale of the screen.
render() {
    local file="$1" terminal scale
    shift
    scale="$(x11_scale)"
    case "$file" in
        */sway/* | */hyprland/*) terminal="$(terminal wayland)" ;;
        */alacritty/*) terminal=alacritty ;;
        *) terminal="$(terminal x11)" ;;
    esac
    awk -v tags="scaled $(machine_tags | tr '\n' ' ') $*" -v scale="$scale" '
        function larger(line,   done) {
            while (match(line, /[0-9]+/)) {
                done = done substr(line, 1, RSTART - 1) int(substr(line, RSTART, RLENGTH) * scale / 100 + 0.5)
                line = substr(line, RSTART + RLENGTH)
            }
            return done line
        }
        BEGIN { n = split(tags, list, " "); for (i = 1; i <= n; i++) on[list[i]] = 1 }
        /^[ \t]*(#|\/\/|--|;|!|\/\*)[ \t]*\[\/?[a-z0-9-]+\][ \t]*(\*\/)?[ \t]*$/ {
            tag = $0; sub(/^[^[]*\[/, "", tag); sub(/\].*$/, "", tag)
            if (tag == "scaled") scaled = 1
            if (tag == "/scaled") scaled = 0
            if (substr(tag, 1, 1) == "/") { if (off > 0) off-- }
            else if (off > 0 || !(tag in on)) off++
            next
        }
        !off { print scaled && scale != 100 ? larger($0) : $0 }' "$file" | sed "s/alacritty/$terminal/g"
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
runit_dir() { if [ -d /etc/runit/sv ]; then echo /etc/runit/sv; else echo /etc/sv; fi; }    # Artix, Void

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
        runit) [ -d "$(runit_dir)/$1" ] ;;
        dinit) [ -e "/etc/dinit.d/$1" ] || [ -e "/usr/lib/dinit.d/$1" ] || [ -e "/lib/dinit.d/$1" ] ;;
        s6) [ -d "/etc/s6/sv/$1" ] || [ -d "/etc/s6/sv/$1-srv" ] || [ -d "/etc/s6/adminsv/$1" ] ;;
        *) return 1 ;;
    esac
}

# service_enable NAME...    from the next boot on; service_start is for now.
# The names are what different distros call the same service.
service_enable() {
    local name
    if [ "$(init_system)" != systemd ]; then
        for name; do service_enabled "$name" && return 0; done
    fi
    for name; do
        service_file "$name" || continue
        case "$(init_system)" in
            systemd) systemctl enable "$name.service" ;;
            openrc) rc-update add "$name" default ;;
            sysv) if have update-rc.d; then update-rc.d "$name" defaults; else chkconfig "$name" on; fi ;;
            dinit) dinitctl -o enable "$name" || dinitctl enable "$name" ;;     # without -o it starts at once
            runit) runit_enable "$name" ;;
            s6) s6_change enable "$name" ;;
        esac
        return
    done
    echo "no service called $*"
    return 1
}

# Leaves it running until the next boot, so that the network stays up
service_disable() {
    service_file "$1" || return 0
    case "$(init_system)" in
        systemd) systemctl disable "$1.service" ;;
        openrc) rc-update --all del "$1" || true ;;      # it isn't in every runlevel
        sysv) if have update-rc.d; then update-rc.d "$1" remove; else chkconfig "$1" off; fi ;;
        dinit) dinitctl -o disable "$1" || dinitctl disable "$1" ;;
        runit) : >"$(runit_dir)/$1/down" ;;
        s6) s6_change disable "$1" ;;
    esac
}

service_enabled() {
    case "$(init_system)" in
        systemd) systemctl is-enabled --quiet "$1.service" 2>/dev/null ;;
        openrc) ls /etc/runlevels/*/"$1" >/dev/null 2>&1 ;;
        sysv) ls /etc/rc[2345].d/S[0-9][0-9]"$1" >/dev/null 2>&1 ;;
        dinit) [ -e "/etc/dinit.d/boot.d/$1" ] || [ -e "/usr/lib/dinit.d/boot.d/$1" ] ;;
        runit) [ -e "/etc/runit/runsvdir/default/$1" ] && [ ! -e "$(runit_dir)/$1/down" ] ;;
        s6)
            if have s6-rc-set-commit; then s6 set status "$1" 2>/dev/null | grep -qE '/(active|always)$'
            else [ -e "/etc/s6/adminsv/default/contents.d/$1" ]
            fi
            ;;
        *) return 1 ;;
    esac
}

# runit starts whatever is linked here within five seconds, which would bring
# up the login screen in the middle of everything. A file called "down" stops
# that, and is no longer needed once runit knows the service.
runit_enable() {
    local dir try link="/etc/runit/runsvdir/default/$1"
    dir="$(runit_dir)/$1"
    if [ ! -e "$link" ]; then
        : >"$dir/down"
        ln -sfn "$dir" "$link" || return 1
        for try in 1 2 3 4 5 6 7 8 9 10; do
            if ! pgrep -x runsvdir >/dev/null || sv status "$link" >/dev/null 2>&1; then break; fi
            sleep 1
        done
    fi
    rm -f "${dir:?}/down"
}

# s6_change enable|disable NAME
s6_change() {
    if have s6-rc-set-commit; then
        if [ "$1" = enable ]; then s6 set enable --pull-dependencies "$2"; else s6 set disable "$2"; fi &&
            s6 set commit &&
            if [ -d /run/s6-rc ]; then s6 live install; else s6 live install --init; fi
    elif [ "$1" = enable ]; then    # Artix before it had the "s6" command
        mkdir -p /etc/s6/adminsv/default/contents.d &&
            : >"/etc/s6/adminsv/default/contents.d/$2" && s6-db-reload
    else
        rm -f "/etc/s6/adminsv/default/contents.d/$2" && s6-db-reload
    fi
}

# Debian and Ubuntu start a service the moment it is unpacked. These would
# take the network or the screen away from whoever is watching, so they have
# to wait for the next boot. The mask itself is gone after a restart, too.
hold_services() {
    local name policy=/usr/sbin/policy-rc.d
    [ "$PM" = apt ] || return 0
    if [ ! -d /run/systemd/system ]; then       # Devuan, antiX
        [ -e "$policy" ] && return
        printf '%s\n' '#!/bin/sh' '# From Dev-Setup-Script, which removes this file at the end' \
            'case "$1" in network-manager | gdm3 | lightdm | sddm) exit 101 ;; esac' >"$policy"
        chmod 755 "$policy"
        return
    fi
    for name in NetworkManager gdm3 lightdm sddm; do
        service_file "$name" && continue
        systemctl mask --runtime "$name.service" && echo "$name" >>"$STATE/held"
    done
}

release_services() {
    local name
    if grep -qs 'From Dev-Setup-Script' /usr/sbin/policy-rc.d; then rm -f /usr/sbin/policy-rc.d; fi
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
        dinit) timeout 60 dinitctl start "$1" ;;
        runit) sv up "/etc/runit/runsvdir/default/$1" ;;
        s6) timeout 60 s6-rc -u change "$1" ;;
    esac
    return 0
}
