# shellcheck shell=bash
# ================================================================
#  One interface for all package managers
#
#    needed KEY...   install these; whatever can't be had is a problem
#    extras KEY...   nice to have: failures only go to the log
#
#  Keys and the names behind them are in packages.list.
# ================================================================

declare -A NAMES=()

load_names() {
    local key rest word
    while read -r key rest; do
        case "$key" in "" | "#"*) continue ;; esac
        NAMES[$key]="$key"
        for word in $rest; do
            case "$word" in
                "$PM="*) NAMES[$key]="${word#*=}" ;;
                apt=* | dnf=* | pacman=* | zypper=* | xbps=* | apk=* | emerge=* | eopkg=*) ;;
                *) NAMES[$key]="$word" ;;
            esac
        done
    done <"$SRC/lib/packages.list"
    # This one is part of systemd, and Debian has relatives without it
    if [ "$(init_system)" != systemd ]; then NAMES[dbus]="${NAMES[dbus]#dbus-user-session|}"; fi
}

# ── Others at work ───────────────────────────────────────────────
# Prints the name of the program that is busy with the packages right now
busy_with_packages() {
    local pid="" file name
    if [ "$PM" = zypper ]; then
        pid="$(cat /run/zypp.pid 2>/dev/null)"
        grep -qs libzypp "/proc/$pid/maps" || pid=""        # may be an old number
    fi
    for file in /var/lib/dpkg/lock-frontend /var/lib/apt/lists/lock /var/cache/apt/archives/lock \
        /var/lib/pacman/db.lck; do
        if [ -z "$pid" ] && [ -e "$file" ]; then
            pid="$(find /proc/[0-9]*/fd -lname "$file" 2>/dev/null | head -n 1 | cut -d / -f 3)"
        fi
    done
    [ -n "$pid" ] && name="$(cat "/proc/$pid/comm" 2>/dev/null)" || return 1
    # Every program that uses libzypp goes by this name
    if [ "$name" = Zypp-main ]; then name="$(basename "$(readlink "/proc/$pid/exe")")"; fi
    echo "$name"
}

# The updater of a desktop sets to work right after the start of the computer,
# and most package managers give up at once when they meet it.
wait_for_others() {
    local name i
    for ((i = 0; i < 300; i++)); do
        name="$(busy_with_packages)" || return 0
        [ "$i" -gt 0 ] || info "Waiting for another program to finish with the packages ($name)."
        # On openSUSE this one holds on to them even with nothing to do
        if [ "$name" = packagekitd ] && have dbus-send; then
            dbus-send --system --dest=org.freedesktop.PackageKit --type=method_call \
                /org/freedesktop/PackageKit org.freedesktop.PackageKit.SuggestDaemonQuit
        fi
        sleep 2
    done
}

# After an update that was cut short, by a power failure for example, nothing
# can be installed until somebody has cleaned up.
repair_packages() {
    wait_for_others
    case "$PM" in
        apt)
            DEBIAN_FRONTEND=noninteractive dpkg --force-confdef --force-confold --configure -a
            apt-get -q check || apt_get --no-remove --fix-broken install ||
                problem "Packages" "some were left half installed earlier, try: sudo apt --fix-broken install"
            ;;
        pacman) busy_with_packages || rm -f /var/lib/pacman/db.lck ;;
        xbps) xbps-reconfigure -a ;;
        apk) apk fix ;;
    esac
}

# ── The package managers ─────────────────────────────────────────
apt_get() {
    wait_for_others
    DEBIAN_FRONTEND=noninteractive APT_LISTCHANGES_FRONTEND=none APT_LISTBUGS_FRONTEND=none \
        NEEDRESTART_MODE=l UCF_FORCE_CONFFOLD=1 \
        apt-get -y -q -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold \
        -o Dpkg::Use-Pty=0 -o DPkg::Lock::Timeout=600 -o Acquire::Retries=3 \
        -o APT::Keep-Downloaded-Packages=false "$@"
}

zypper_() {
    local rc=0
    wait_for_others
    ZYPP_LOCK_TIMEOUT=60 zypper --non-interactive --gpg-auto-import-keys "$@" || rc=$?
    # 100 to 103 and 106 mean "done, but reboot" and the like
    case "$rc" in 100 | 101 | 102 | 103 | 106) rc=0 ;; esac
    return "$rc"
}

emerge_() {
    # Takes ready-made packages where Gentoo has them and accepts the USE and
    # license changes a package asks for; otherwise every second one would stop
    CONFIG_PROTECT="-/etc/portage" emerge --ask=n --getbinpkg --quiet-build=y \
        --autounmask=y --autounmask-license=y --autounmask-continue=y "$@"
}

# What apt and dnf would like to add unasked: all of GNOME (for Ubuntu's network
# icon and lightdm) and a second sound server next to PipeWire (for the volume
# control and XFCE). "name-" means: not this one. It would also remove it, so
# only for what isn't installed.
unwanted() {
    local name
    local -a names=(gnome-shell gdm3)
    if [ "$PM" = dnf ]; then
        # EPEL's XFCE comes with GDM, and that with all of GNOME
        installed gdm || echo --exclude=gdm
        return
    fi
    if [ "$WANT_SOUND" = pipewire ] || [ "$(sound_server)" = pipewire ]; then names+=(pulseaudio); fi
    for name in "${names[@]}"; do
        if grep -qxF "$name" "$STATE/index" && ! installed "$name"; then echo "$name-"; fi
    done
}

pacman_() {
    wait_for_others
    pacman --noconfirm "$@"
}

# One archive that can't be reached must not block all the others. Fedora
# skips it by itself, RHEL and its relatives refuse to do anything at all.
dnf() { command dnf --setopt=skip_if_unavailable=1 "$@"; }

# And this tells whether an archive really answers
dnf_reaches() { command dnf -y --setopt="$1.skip_if_unavailable=0" makecache --repo="$1"; }

pm_install() {
    case "$PM" in
        apt)
            # shellcheck disable=SC2046  # a list of names
            apt_get install "$@" $(unwanted)
            ;;
        dnf)
            # shellcheck disable=SC2046
            dnf install -y $(unwanted) "$@"
            ;;
        pacman) pacman_ -S --needed "$@" ;;
        zypper) zypper_ install --auto-agree-with-licenses "$@" ;;
        xbps) xbps-install -y "$@" ;;
        apk) apk add "$@" ;;
        emerge) emerge_ --noreplace "$@" ;;
        eopkg) eopkg install -y "$@" ;;
        *) return 1 ;;
    esac
}

# A package file that was downloaded
pm_install_file() {
    case "$PM" in
        apt) apt_get install "$1" ;;
        dnf) dnf install -y "$1" ;;
        pacman) pacman_ -U --needed "$1" ;;
        zypper) zypper_ install --allow-unsigned-rpm "$1" ;;
        *) return 1 ;;
    esac
}

# Just these, even if others need them
pm_remove() {
    case "$PM" in
        pacman) pacman_ -Rdd "$@" ;;
        xbps) xbps-remove -Fy "$@" ;;
        *) return 1 ;;
    esac
}

installed() {
    case "$PM" in
        apt) dpkg-query -W -f='${db:Status-Status}\n' "$1" 2>/dev/null | grep -qx installed ;;
        dnf | zypper) rpm -q --whatprovides "$1" >/dev/null 2>&1 ;;
        pacman) pacman -Qq "$1" >/dev/null 2>&1 ;;
        xbps) xbps-query "$1" >/dev/null 2>&1 ;;
        apk) apk info -e "$1" >/dev/null 2>&1 ;;
        *) return 1 ;;          # their install command skips it by itself
    esac
}

refresh_lists() {
    case "$PM" in
        apt) apt_get update ;;
        dnf) dnf makecache ;;
        zypper) zypper_ refresh ;;
        xbps) xbps-install -S ;;
        apk) apk update ;;
        emerge) [ -d /var/db/repos/gentoo/profiles ] || emerge-webrsync ;;
        eopkg) eopkg update-repo ;;
        pacman) ;;      # only ever together with an upgrade, see below
        *) return 1 ;;
    esac
}

upgrade_system() {
    local name
    local -a keyrings=()
    case "$PM" in
        apt) apt_get upgrade --with-new-pkgs ;;
        dnf) dnf upgrade -y ;;
        pacman)
            # On a system that wasn't updated for a while the new packages are
            # signed with keys it doesn't know yet, so those come first
            for name in archlinux manjaro artix cachyos endeavouros; do
                if installed "$name-keyring"; then keyrings+=("$name-keyring"); fi
            done
            pacman_ -Sy --needed "${keyrings[@]}" && pacman_ -Su
            ;;
        zypper)
            case "$DISTRO" in
                *tumbleweed* | *slowroll*) zypper_ dist-upgrade --auto-agree-with-licenses ;;
                *) zypper_ update --auto-agree-with-licenses ;;
            esac
            ;;
        xbps) xbps-install -Suy xbps && xbps-install -Suy ;;
        apk) apk upgrade ;;
        emerge) echo "left alone: this can take hours on Gentoo" ;;
        eopkg) eopkg upgrade -y ;;
        *) return 1 ;;
    esac
}

# ── What is on offer ─────────────────────────────────────────────
# Names of all packages the distro has, one per line. With "cached" it only
# looks at lists that are already on this computer.
build_index() {
    local repo
    local -a dnf=(dnf -q) zypper=(zypper_)
    if [ "${1:-}" = cached ]; then
        # Half a list would be worse than none, so here every archive has to be there
        dnf=(command dnf -q -C --setopt=skip_if_unavailable=0)
        zypper=(zypper --non-interactive)
    fi
    case "$PM" in
        apt) apt-cache dumpavail | sed -n 's/^Package: //p' ;;
        dnf) "${dnf[@]}" repoquery --qf '%{name}\n' ;;
        pacman) pacman -Slq; pacman -Sg ;;      # XFCE is a group there, not a package
        zypper)     # lists what is installed as well, with "@System" as its source
            "${zypper[@]}" --no-refresh packages |
                awk -F'|' '/^-+\+/ { table = 1; next } table && $2 !~ /@System/ { gsub(/ /, "", $3); print $3 }'
            ;;
        xbps) xbps-query -Rs '' | awk '{ print $2 }' | sed 's/-[^-]*$//' ;;
        apk) apk search -q ;;
        emerge)
            for repo in /var/db/repos/*/; do
                ( cd "$repo" && printf '%s\n' *-*/*/ virtual/*/ | sed 's|/$||' )
            done
            ;;
        eopkg) eopkg --no-color list-available | awk '$2 == "-" { print $1 }' ;;
    esac 2>/dev/null | grep . | sort -u >"$STATE/index"
}

# What is on this computer already may be too little to tell what there is:
# nothing at all on a new system, and on RHEL hardly anything before EPEL
first_index() {
    [ "$PACKAGES" = yes ] || return 0
    if needs_epel && ! installed epel-release && ! installed "oracle-epel-release-el${DISTRO_VERSION%%.*}"; then
        : >"$STATE/index"
        return
    fi
    if [ -s "$STATE/index" ] || [ "$DRY_RUN" = yes ]; then return; fi
    case "$PM" in
        apt | dnf | zypper | xbps | apk | eopkg)
            info "Getting the package lists, to see what $DISTRO_NAME has."
            if refresh_lists >/dev/null 2>&1; then build_index; fi
            ;;
    esac
}

available() {
    [ -s "$STATE/index" ] || return 0       # no list to look at, so just try
    case "$PM:$1" in
        # Reports success for groups that don't exist, too
        dnf:@*) LC_ALL=C dnf -q group info "${1#@}" 2>/dev/null | grep -qE '^ *(Group|Id) *:' ;;
        *:*"("*) return 0 ;;                # pkgconfig(...) works on all RPM distros
        emerge:*/*) grep -qxF -- "${1%%:*}" "$STATE/index" ;;
        emerge:*) [ "$(grep -cE "^[^/]+/$1\$" "$STATE/index")" -eq 1 ] ;;
        *) grep -qxF -- "$1" "$STATE/index" ;;
    esac
}

# The distro may call a package something else that still "provides" this name:
# python3-pip is python313-pip on openSUSE
provided() {
    available "$1" && return
    case "$PM" in
        dnf) [ -n "$(dnf -q repoquery --whatprovides "$1" 2>/dev/null)" ] ;;
        zypper)     # its exit code can be about something else, so this looks for a line in the table
            zypper_ --no-refresh search --provides --match-exact "$1" 2>/dev/null |
                awk '/^-+\+/ { table = 1; next } table { found = 1 } END { exit !found }'
            ;;
        *) return 1 ;;
    esac
}

# Prints the package names this distro uses for a key
resolve() {
    local spec="${NAMES[$1]:-$1}" there choice name
    [ "$PACKAGES" = yes ] && [ "$spec" != - ] || return 1
    for there in available provided; do
        for choice in ${spec//|/ }; do
            for name in ${choice//,/ }; do
                "$there" "$name" || continue 2
            done
            echo "${choice//,/ }"
            return 0
        done
        case "$PM" in dnf | zypper) ;; *) return 1 ;; esac
    done
    return 1
}

offered() { resolve "$1" >/dev/null; }

# ── Installing ───────────────────────────────────────────────────
add_packages() {
    local mode="$1" key name names init
    local -a wanted=() missing=() failed=()
    shift
    if [ "$PACKAGES" = no ]; then
        echo "+ not installing: $*"
        return 0
    fi
    init="$(init_system)"
    for key; do
        if names="$(resolve "$key")"; then
            for name in $names; do
                installed "$name" || wanted+=("$name")
                # Artix has the service files in packages like sddm-runit
                if [ "$PM" = pacman ] && [ "$init" != systemd ] && grep -qxF "$name-$init" "$STATE/index" &&
                    ! installed "$name-$init"; then wanted+=("$name-$init"); fi
            done
        else
            missing+=("$key")
        fi
    done
    if [ "${#wanted[@]}" -gt 0 ]; then
        echo "+ installing ${wanted[*]}"
        if ! pm_install "${wanted[@]}"; then
            # One broken package must not take all the others down with it
            echo "+ that failed as a whole, trying them one at a time"
            for name in "${wanted[@]}"; do
                pm_install "$name" || failed+=("$name")
            done
        fi
    fi
    [ "${#missing[@]}" -eq 0 ] || echo "+ $DISTRO_NAME has no package for: ${missing[*]}"
    [ "${#failed[@]}" -eq 0 ] || echo "+ failed: ${failed[*]}"
    if [ "$mode" != extras ] && [ "${#failed[@]}" -gt 0 ]; then problem "${failed[*]}" "could not be installed"; fi
    case "$mode:${#missing[@]}" in
        *:0) ;;
        needed:*) problem "${missing[*]}" "$DISTRO_NAME has no package for this" ;;
        helpers:*) for key in "${missing[@]}"; do report absent "$key"; done ;;
    esac
    [ $((${#missing[@]} + ${#failed[@]})) -eq 0 ]
}

needed() { add_packages needed "$@"; }
# Worth having, but everything works without. Where the distro has no package
# for one, that is a note at the end and no failure: trying again can't help.
helpers() { add_packages helpers "$@" || true; }
extras() { add_packages extras "$@" || true; }

# ── The distro's own extra archives ──────────────────────────────
# apt_components NAME...    adds them wherever the distro's own archive is
# listed, unless some other line has them already
apt_components() {
    local file there
    # shellcheck disable=SC2016  # the $(...) are for apt
    there="$(apt-get indextargets -o APT::Get::IndexTargets::ReleaseInfo=false \
        --format '$(RELEASE)/$(COMPONENT)' 'Created-By: Packages' 2>/dev/null | sort -u | tr '\n' ' ')"
    for file in /etc/apt/sources.list /etc/apt/sources.list.d/*.list /etc/apt/sources.list.d/*.sources; do
        [ -f "$file" ] || continue
        awk -v want="$*" -v there="$there" -v blocks="${file##*.}" '
            BEGIN { n = split(there, list, " "); for (i = 1; i <= n; i++) known[list[i]] = 1 }
            function own_archive(uri) {
                if (uri ~ /winehq|raspberrypi/) return 0
                return uri ~ /\/(debian|debian-security|devuan|merged|raspbian|ubuntu|ubuntu-ports)(\/?|\.list)$/
            }
            function with_wanted(list, suites,   n, m, i, j, words, names, seen) {
                n = split(list, words, /[ \t]+/)
                for (i = 1; i <= n; i++) seen[words[i]] = 1
                if (!("main" in seen)) return list
                n = split(want, words, " ")
                m = split(suites, names, " ")
                for (i = 1; i <= n; i++)
                    for (j = 1; j <= m; j++)
                        if (!(words[i] in seen) && !((names[j] "/" words[i]) in known)) {
                            list = list " " words[i]
                            seen[words[i]] = 1
                        }
                return list
            }
            # block style:  URIs: ... / Suites: ... / Components: ...
            function flush_block(   i) {
                for (i = 1; i <= lines; i++) {
                    if (i == components && own && !off) line[i] = with_wanted(line[i], suites)
                    print line[i]
                }
                lines = components = own = off = 0
                suites = ""
            }
            blocks == "sources" {
                if ($0 ~ /^[ \t]*$/) { flush_block(); print; next }
                line[++lines] = $0
                field = tolower($1)
                if (field == "uris:") own = own_archive($2)
                if (field == "suites:") { suites = $0; sub(/^[^:]*:/, "", suites) }
                if (field == "components:") components = lines
                if (field == "enabled:" && tolower($2) == "no") off = 1
                next
            }
            # A DVD in the list makes apt wait for someone to insert it
            /^[ \t]*deb(-src)?[ \t]+cdrom:/ { print "# " $0; next }
            # one-line style:  deb [options] uri suite components
            match($0, /^[ \t]*deb[ \t]+(\[[^]]*\][ \t]+)?[^ \t]+[ \t]+[^ \t]+[ \t]+/) {
                start = substr($0, 1, RLENGTH)
                rest = substr($0, RLENGTH + 1)
                n = split(start, words, /[ \t]+/)
                if (own_archive(words[n - 2])) { print start with_wanted(rest, words[n - 1]); next }
            }
            { print }
            END { flush_block() }
        ' "$file" >"$STATE/sources"
        cmp -s "$STATE/sources" "$file" && continue
        mkdir -p /var/backups/dev-setup
        [ -e "/var/backups/dev-setup/$(basename "$file")" ] || cp -p "$file" /var/backups/dev-setup/
        cat "$STATE/sources" >"$file"
        echo "updated $file, the old version is in /var/backups/dev-setup"
    done
}

# Installed from a DVD without a network mirror: apt then has no server at all
apt_server() {
    local key
    [ "$DISTRO" = debian ] && [ -n "$DISTRO_CODENAME" ] || return 0
    grep -qsE '^[[:space:]]*(deb|URIs:).*(https?|mirror).*' /etc/apt/sources.list \
        /etc/apt/sources.list.d/*.list /etc/apt/sources.list.d/*.sources && return 0
    for key in /usr/share/keyrings/debian-archive-keyring.*; do :; done
    cat >/etc/apt/sources.list.d/debian.sources <<EOF
Types: deb
URIs: http://deb.debian.org/debian
Suites: $DISTRO_CODENAME $DISTRO_CODENAME-updates
Components: main
Signed-By: $key

Types: deb
URIs: http://security.debian.org/debian-security
Suites: $DISTRO_CODENAME-security
Components: main
Signed-By: $key
EOF
}

# RHEL and its rebuilds ship few desktop packages; EPEL and CRB have the rest
needs_epel() {
    [ "$PM" = dnf ] || return 1
    case "$DISTRO" in fedora | mageia | openmandriva | amzn) return 1 ;; esac
}

enable_epel() {
    local major="${DISTRO_VERSION%%.*}" name
    dnf install -y dnf-plugins-core
    case "$DISTRO" in
        ol)
            dnf install -y "oracle-epel-release-el$major"
            dnf config-manager --set-enabled "ol${major}_codeready_builder"
            ;;
        rhel)
            subscription-manager repos --enable "codeready-builder-for-rhel-$major-$ARCH-rpms"
            dnf install -y "https://dl.fedoraproject.org/pub/epel/epel-release-latest-$major.noarch.rpm"
            ;;
        *)
            dnf config-manager --set-enabled crb || dnf config-manager --set-enabled powertools
            dnf install -y epel-release
            ;;
    esac
    name="$(repo_sections /etc/yum.repos.d/*epel*.repo | head -n 1)"
    { [ -n "$name" ] && dnf_reaches "$name"; } ||
        problem EPEL "can't be reached, and most of the desktop comes from this archive. Please try again later"
}

# RPM Fusion has what Fedora can't ship: NVIDIA drivers and video codecs
enable_rpmfusion() {
    local release kind url
    local -a files
    case "$DISTRO" in
        fedora) release="fedora/rpmfusion-KIND-release-$(rpm -E %fedora)" ;;
        amzn) return 1 ;;
        *) release="el/rpmfusion-KIND-release-$(rpm -E %rhel)" ;;
    esac
    if [ "$DISTRO" = fedora ] && grep -qi rawhide /etc/os-release; then
        release="fedora/rpmfusion-KIND-release-rawhide"
    fi
    # The first address forwards to a mirror, and now and then one of those is down
    for url in https://mirrors.rpmfusion.org https://download1.rpmfusion.org; do
        files=()
        for kind in free nonfree; do
            installed "rpmfusion-$kind-release" || files+=("$url/$kind/${release//KIND/$kind}.noarch.rpm")
        done
        if [ "${#files[@]}" -eq 0 ] || dnf install -y "${files[@]}"; then return 0; fi
    done
    return 1
}

enable_archives() {
    case "$PM" in
        apt)
            if [ "$IS_UBUNTU" = yes ]; then apt_components universe; else apt_components; fi
            apt_server
            ;;
        dnf)
            if needs_epel; then enable_epel; fi
            if [ "$DISTRO" = fedora ] || needs_epel; then enable_rpmfusion; fi
            ;;
        apk)
            # "community" is switched off on a default install
            if [ -f /etc/apk/repositories ]; then
                sed -i 's|^#[[:space:]]*\(.*/alpine/[^/]*/community\)[[:space:]]*$|\1|' /etc/apk/repositories
            fi
            ;;
    esac
}

# Programs that are free of charge but not open source
enable_nonfree() {
    case "$PM" in
        apt)
            if [ "$IS_UBUNTU" = yes ]; then
                apt_components restricted multiverse
            elif [ "${DISTRO_VERSION%%.*}" -lt 12 ] 2>/dev/null; then
                apt_components contrib non-free
            else
                apt_components contrib non-free non-free-firmware
            fi
            apt_get update
            ;;
        xbps) xbps-install -Sy void-repo-nonfree && xbps-install -S ;;
        *) return 0 ;;
    esac
    build_index
}

# ── Archives of other vendors ────────────────────────────────────
# apt_vendor NAME KEY_URL KEY_FILE URI SUITE COMPONENTS
# A vendor whose server doesn't work is removed again; otherwise every later
# "apt update" would fail because of it.
apt_vendor() {
    local file="/etc/apt/sources.list.d/$1.sources"
    fetch "$2" "$STATE/key" || return 1
    mkdir -p "$(dirname "$3")"
    if [[ $3 = *.gpg ]] && grep -q 'BEGIN PGP' "$STATE/key"; then
        gpg --batch --yes --dearmor -o "$3" "$STATE/key" || return 1
    else
        cat "$STATE/key" >"$3"
    fi
    chmod 644 "$3"
    # The same server listed twice with two keys makes apt stop altogether
    rm -f "/etc/apt/sources.list.d/$1.list"
    cat >"$file" <<EOF
Types: deb
URIs: $4
Suites: $5
Components: $6
Architectures: $(dpkg --print-architecture)
Signed-By: $3
EOF
    apt_get update -o Dir::Etc::sourcelist="$file" -o Dir::Etc::sourceparts=- \
        -o APT::Get::List-Cleanup=0 -o APT::Update::Error-Mode=any || { rm -f "$file"; return 1; }
}

# The enabled [sections] of repo files
repo_sections() {
    awk '/^\[/ { if (on) print id; id = substr($0, 2, index($0, "]") - 2); on = 1 }
        /^enabled[ \t]*=[ \t]*0/ { on = 0 }
        END { if (on) print id }' "$@"
}

# rpm_vendor NAME REPO_FILE_URL|-    with "-" the repo file comes from stdin
rpm_vendor() {
    local file name
    case "$PM" in
        dnf) file="/etc/yum.repos.d/$1.repo" ;;
        zypper) file="/etc/zypp/repos.d/$1.repo" ;;
        *) return 1 ;;
    esac
    if [ "$2" = - ]; then cat >"$file"; else fetch "$2" "$file"; fi || return 1
    for name in $(repo_sections "$file"); do
        case "$PM" in
            dnf) dnf_reaches "$name" ;;
            zypper) zypper_ refresh "$name" ;;
        esac || { rm -f "$file"; return 1; }
    done
}

# ── Flathub ──────────────────────────────────────────────────────
# Set up as soon as the first app needs it
flathub() {
    if [ ! -e "$STATE/flathub" ]; then
        echo no >"$STATE/flathub"
        if setup_flatpak; then echo yes >"$STATE/flathub"; fi
    fi
    grep -q yes "$STATE/flathub"
}

setup_flatpak() {
    needed flatpak
    have flatpak || { [ "$PACKAGES" = yes ] || skipped Flatpak "install it with your package manager first"; return 1; }
    flatpak remote-add --if-not-exists --system flathub https://dl.flathub.org/repo/flathub.flatpakrepo ||
        { problem Flathub "could not be added, so apps that only exist there will be missing"; return 1; }
    # Some distros add a cut-down Flathub that hides most apps
    flatpak remote-modify --system --enable --no-filter flathub
    ok "Flatpak with Flathub"
}

# flatpak_install ID [COMMAND]
# The command makes the app start from key bindings and menus like any other.
flatpak_install() {
    flathub || return 1
    twice flatpak install -y --noninteractive --system flathub "$1" || return 1
    if [ -n "${2:-}" ]; then
        mkdir -p /usr/local/bin
        ln -sf "/var/lib/flatpak/exports/bin/$1" "/usr/local/bin/$2"
    fi
}

# ── Arch User Repository ─────────────────────────────────────────
# Builds as the user, as the AUR demands. Only installing needs root, so
# nobody has to hand out password-free sudo.
aur_install() {
    local dir="$USER_HOME/.cache/dev-setup/$1" name
    local -a depends=() files=()
    [ "$PM" = pacman ] && [ "$USER_NAME" != root ] || return 1
    needed compiler git || return 1
    rm -rf "$dir"
    user_dir "$dir"
    twice as_user git clone --depth 1 "https://aur.archlinux.org/$1.git" "$dir" || return 1
    [ -f "$dir/.SRCINFO" ] || return 1
    while read -r name; do
        pacman -T "$name" >/dev/null || depends+=("${name%%[<>=]*}")
    done < <(sed -nE "s/^[[:space:]]*(make|check)?depends(_$ARCH)? = //p" "$dir/.SRCINFO")
    if [ "${#depends[@]}" -gt 0 ]; then
        pacman_ -S --needed --asdeps "${depends[@]}" || return 1
    fi
    # shellcheck disable=SC2016
    as_user env PKGDEST="$dir/built" sh -c 'mkdir -p "$PKGDEST" && cd "$1" && makepkg --force --nocheck --noconfirm' \
        sh "$dir" || return 1
    mapfile -t files < <(find "$dir/built" -name '*.pkg.tar*' ! -name '*.sig' ! -name '*-debug-*')
    [ "${#files[@]}" -gt 0 ] && pacman_ -U --needed "${files[@]}" || return 1
    rm -rf "$dir"
}
