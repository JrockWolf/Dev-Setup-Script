# shellcheck shell=bash
# shellcheck disable=SC2016  # $HOME in single quotes is for the user's shell
# ================================================================
#  Programming languages, dev tools, fastfetch and the startup files
#  Node, Rust and Java go into the user's home folder, not the system.
# ================================================================

get_tools() {
    local name found=""
    needed compiler make git git-lfs tmux curl wget jq
    helpers httpie
    extras pkg-config openssl-headers
    if have git-lfs; then git lfs install --system --skip-repo; fi
    for name in gcc make git git-lfs tmux jq http; do
        if have "$name"; then found+="${found:+, }$name"; fi
    done
    [ -z "$found" ] || ok "Command line tools" "$found"
}

# by_package TITLE COMMAND KEY...      what only the distro itself has
by_package() {
    local title="$1" command="$2"
    shift 2
    needed "$@"
    if have "$command"; then ok "$title" "$("$command" --version 2>/dev/null | first_version)"
    elif [ "$PACKAGES" = no ]; then skipped "$title" "install it with your package manager"
    fi
}

get_python() { by_package Python python3 python; }
get_psql() { by_package psql psql psql; }
get_beekeeper() { app beekeeper flatpak:io.beekeeperstudio.Studio; }
get_paru() { app paru pkg:paru pkg:yay aur:paru aur:yay; }

# ── Node.js ──────────────────────────────────────────────────────
with_node() {
    as_user bash -c 'export NVM_DIR="$HOME/.nvm"; [ ! -s "$NVM_DIR/nvm.sh" ] || . "$NVM_DIR/nvm.sh"; "$@"' bash "$@"
}

get_node() {
    local version
    case "$LIBC:$ARCH" in
        glibc:x86_64 | glibc:aarch64 | glibc:ppc64le | glibc:s390x) ;;
        *)      # nodejs.org has no builds for these
            needed nodejs && ok Node.js "$(node --version), $DISTRO_NAME package"
            return
            ;;
    esac
    if ! grep -qs nosource "$USER_HOME/.nvm/nvm.sh"; then       # missing, or too old for -b
        version="$(latest_release nvm-sh/nvm || echo v0.42.0)"
        fetch "https://raw.githubusercontent.com/nvm-sh/nvm/$version/install.sh" "$STATE/nvm.sh" &&
            user_dir "$USER_HOME/.nvm" &&
            as_user env NVM_DIR="$USER_HOME/.nvm" PROFILE=/dev/null METHOD=script bash <"$STATE/nvm.sh"
    fi
    extras libatomic        # the ready-made builds need it
    # -b: only ready-made builds. Otherwise one broken download is enough for nvm
    # to start compiling Node.js, which takes hours.
    twice with_node nvm install -b --lts
    if with_node nvm use --lts && with_node nvm alias default 'lts/*' && version="$(with_node node --version)"; then
        ok Node.js "$version, managed by nvm"
    else
        needed nodejs && ok Node.js "$(node --version), $DISTRO_NAME package, because nvm failed"
    fi
}

get_opencode() {
    if have opencode || [ -x "$USER_HOME/.opencode/bin/opencode" ] || with_node which opencode >/dev/null 2>&1; then
        ok opencode "was already there"
        return
    fi
    # npm 12 only runs a package's install script if it is allowed by name
    local -a install=(npm install -g --allow-scripts=opencode-ai opencode-ai)
    if [ -s "$USER_HOME/.nvm/nvm.sh" ]; then twice with_node "${install[@]}"
    elif have npm; then twice "${install[@]}"
    else false
    fi && with_node opencode --version && { ok opencode "npm"; return; }
    fetch https://opencode.ai/install "$STATE/opencode.sh" && as_user bash <"$STATE/opencode.sh" &&
        as_user "$USER_HOME/.opencode/bin/opencode" --version && { ok opencode; return; }
    problem opencode "could not be installed from npm or from opencode.ai"
}

# ── Docker ───────────────────────────────────────────────────────
# Docker's own packages, where it makes them for this very release
docker_repository() {
    local url=https://download.docker.com/linux system codename
    case "$PM" in
        apt)
            system=debian codename="$(os_release DEBIAN_CODENAME)"
            if [ "$DISTRO" = debian ]; then codename="$DISTRO_CODENAME"; fi
            if [ "$IS_UBUNTU" = yes ]; then system=ubuntu codename="$UBUNTU_CODENAME"; fi
            [ -n "$codename" ] && fetch "$url/$system/dists/$codename/Release" >/dev/null || return 1
            apt_vendor docker "$url/$system/gpg" /etc/apt/keyrings/docker.asc "$url/$system" "$codename" stable
            ;;
        dnf)
            case "$DISTRO" in
                fedora | rhel | centos) system="$DISTRO" ;;
                rocky | almalinux | ol) system=centos ;;
                *) return 1 ;;
            esac
            rpm_vendor docker-ce "$url/$system/docker-ce.repo"
            ;;
        *) return 1 ;;
    esac && pm_install docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
}

get_docker() {
    local from="was already there"
    if have docker && docker --version 2>/dev/null | grep -qi podman; then
        ok Docker "Podman answers to the docker command here"
        return
    fi
    if ! have docker; then
        if docker_repository; then
            from="from docker.com"
        else
            needed docker docker-compose
            if ! have docker; then
                [ "$PACKAGES" = yes ] || skipped Docker "install it with your package manager"
                return
            fi
            extras docker-buildx
            from="$DISTRO_NAME package"
        fi
    fi
    getent group docker >/dev/null || groupadd --system docker || addgroup -S docker
    add_to_group docker
    if [ "$WSL" = yes ] && [ "$(init_system)" = none ]; then
        remember "Docker needs systemd in WSL: put 'systemd=true' under [boot] in /etc/wsl.conf and restart WSL."
    elif service_enable docker dockerd; then
        service_start docker
        service_start dockerd
    else
        problem Docker "its service could not be enabled"
        return
    fi
    ok Docker "$from"
    [ "$USER_NAME" = root ] ||
        remember "$USER_NAME can use Docker without sudo after the next login. That is as powerful as root, see docs.docker.com/engine/security."
}

# ── Rust ─────────────────────────────────────────────────────────
get_rust() {
    needed compiler         # Rust has no linker of its own
    if [ ! -x "$USER_HOME/.cargo/bin/rustup" ]; then
        fetch https://static.rust-lang.org/rustup/rustup-init.sh "$STATE/rustup.sh" &&
            as_user sh -s -- -y --no-modify-path <"$STATE/rustup.sh" ||
            { needed rust && ok Rust "$DISTRO_NAME package, because rustup failed"; return; }
    fi
    ok Rust "$(as_user "$USER_HOME/.cargo/bin/rustc" --version | cut -d' ' -f2), managed by rustup"
}

# ── Go ───────────────────────────────────────────────────────────
go_release() {
    local arch="$ARCH" file sum
    case "$ARCH" in
        x86_64) arch=amd64 ;;
        aarch64) arch=arm64 ;;
        armv*) arch=armv6l ;;
        i686) arch=386 ;;
    esac
    file="$(fetch "https://go.dev/VERSION?m=text" | head -n 1).linux-$arch.tar.gz"
    case "$file" in go[0-9]*) ;; *) return 1 ;; esac
    sum="$(fetch "https://dl.google.com/go/$file.sha256")" && fetch "https://go.dev/dl/$file" "$STATE/$file" || return 1
    echo "$sum  $STATE/$file" | sha256sum -c - || return 1
    rm -rf /usr/local/go
    mkdir -p /usr/local/bin
    tar -xzf "$STATE/$file" -C /usr/local && rm -f "$STATE/$file" || return 1
    ln -sf /usr/local/go/bin/go /usr/local/go/bin/gofmt /usr/local/bin/
}

get_go() {
    if [ -x /usr/local/go/bin/go ] && ! have go; then
        mkdir -p /usr/local/bin
        ln -sf /usr/local/go/bin/go /usr/local/go/bin/gofmt /usr/local/bin/
    fi
    # Debian and Ubuntu are often a year or more behind
    if [ "$PM" = apt ]; then app go go_release pkg:go
    else app go pkg:go go_release
    fi
}

# ── Java ─────────────────────────────────────────────────────────
with_sdkman() {
    as_user env PAGER=cat bash -c '. "$HOME/.sdkman/bin/sdkman-init.sh" && eval "$1"' bash "$1"
}

get_java() {
    local version=""
    case "$LIBC:$ARCH" in
        glibc:x86_64 | glibc:aarch64)
            needed unzip zip
            if [ ! -s "$USER_HOME/.sdkman/bin/sdkman-init.sh" ]; then
                fetch "https://get.sdkman.io?ci=true&rcupdate=false" "$STATE/sdkman.sh" &&
                    as_user bash <"$STATE/sdkman.sh"
            fi
            # The name is in the last column: 21.0.5-tem, or 21.0.13.1+2-tem
            version="$(with_sdkman 'sdk list java' | awk '$NF ~ /^21\.[0-9.+]+-tem$/ { print $NF }' | sort -V | tail -n 1)"
            if [ -d "$USER_HOME/.sdkman/candidates/java/current" ] ||
                { [ -n "$version" ] && twice with_sdkman "sdk install java $version"; }; then
                ok Java "$(with_sdkman 'basename "$(readlink -f "$JAVA_HOME")"'), managed by SDKMAN"
                return
            fi
            ;;
    esac
    needed java && ok Java "$DISTRO_NAME package"
}

# ── Fastfetch ────────────────────────────────────────────────────
fastfetch_release() {
    local arch="$ARCH" url=https://github.com/fastfetch-cli/fastfetch/releases/latest/download
    [ "$LIBC" = glibc ] || return 1
    [ "$arch" != x86_64 ] || arch=amd64
    # "polyfilled" runs on older systems
    release_tarball "$url/fastfetch-linux-$arch.tar.gz" /opt/fastfetch usr/bin/fastfetch fastfetch ||
        release_tarball "$url/fastfetch-linux-$arch-polyfilled.tar.gz" /opt/fastfetch usr/bin/fastfetch fastfetch
}

get_fastfetch() {
    app fastfetch pkg:fastfetch fastfetch_release
    put fastfetch/config.jsonc .config/fastfetch/config.jsonc
    put fastfetch/wolf.txt .config/fastfetch/wolf.txt
}

# ── Startup files of the shell ───────────────────────────────────
# Here the shell learns where Rust, Node.js and Java are, and fastfetch
# greets. Only what was chosen now, or is there from an earlier run.
SHELL_BEGIN='# >>> dev-setup >>>'
SHELL_END='# <<< dev-setup <<<'

# Adds the lines from stdin, unless the file already does this by itself
shell_part() { grep -qF -- "$1" "$STATE/shell" && cat >/dev/null || cat; }

in_shell() {        # APP FILE
    wants_app "$1" || [ -e "$USER_HOME/$2" ]
}

shell_lines() {
    if in_shell rust .cargo/env; then shell_part cargo/env <<'EOF'
# Rust
if [ -f "$HOME/.cargo/env" ]; then . "$HOME/.cargo/env"; fi
EOF
    fi
    if in_shell node .nvm/nvm.sh; then shell_part nvm.sh <<'EOF'
# Node.js
export NVM_DIR="$HOME/.nvm"
if [ -s "$NVM_DIR/nvm.sh" ]; then . "$NVM_DIR/nvm.sh"; fi
if [ -s "$NVM_DIR/bash_completion" ]; then . "$NVM_DIR/bash_completion"; fi
EOF
    fi
    if in_shell java .sdkman/bin/sdkman-init.sh; then shell_part sdkman-init.sh <<'EOF'
# Java
export SDKMAN_DIR="$HOME/.sdkman"
if [ -s "$SDKMAN_DIR/bin/sdkman-init.sh" ]; then . "$SDKMAN_DIR/bin/sdkman-init.sh"; fi
EOF
    fi
    if in_shell fastfetch .config/fastfetch/wolf.txt; then shell_part fastfetch <<'EOF'
# System info when a terminal opens, but not in every tmux pane
case $- in
    *i*) if [ -z "${TMUX:-}" ] && command -v fastfetch >/dev/null; then fastfetch; fi ;;
esac
EOF
    fi
}

# For shells that nvm and SDKMAN don't support, such as ksh or Alpine's ash
shell_lines_plain() {
    if in_shell rust .cargo/env; then shell_part cargo/env <<'EOF'
if [ -f "$HOME/.cargo/env" ]; then . "$HOME/.cargo/env"; fi
EOF
    fi
    if in_shell node .nvm/nvm.sh || in_shell java .sdkman/bin/sdkman-init.sh; then shell_part .nvm/versions <<'EOF'
for dir in "$HOME"/.nvm/versions/node/*/bin "$HOME/.sdkman/candidates/java/current/bin"; do
    if [ -d "$dir" ]; then PATH="$dir:$PATH"; fi
done
unset dir
EOF
    fi
}

shell_lines_fish() {
    if in_shell rust .cargo/env || in_shell node .nvm/nvm.sh || in_shell java .sdkman/bin/sdkman-init.sh; then
        shell_part .cargo/bin <<'EOF'
for dir in ~/.cargo/bin ~/.nvm/versions/node/*/bin ~/.sdkman/candidates/java/current/bin
    test -d $dir; and not contains -- $dir $PATH; and set -gx PATH $dir $PATH
end
EOF
    fi
    if in_shell fastfetch .config/fastfetch/wolf.txt; then shell_part fastfetch <<'EOF'
if status is-interactive; and not set -q TMUX; and command -q fastfetch
    fastfetch
end
EOF
    fi
}

# shell_file FILE FUNCTION    replaces our block in FILE by what FUNCTION prints
shell_file() {
    local file="$USER_HOME/$1" new="$STATE/shell" lines="$STATE/lines"
    user_dir "$(dirname "$file")"
    : >"$new"
    if [ -f "$file" ]; then
        if ! grep -qF "$SHELL_BEGIN" "$file" && ! back_up "$file"; then
            problem "$file" "could not be backed up, so it was left alone"
            return 1
        fi
        # Everything but our block. If its last line is missing there is no
        # telling where it ends, so then the lines stay.
        awk -v first="$SHELL_BEGIN" -v last="$SHELL_END" '
            $0 == first { printf "%s", held; held = ""; inside = 1; next }
            inside && $0 == last { held = ""; inside = 0; next }
            inside { held = held $0 "\n"; next }
            { print }
            END { printf "%s", held }
        ' "$file" >"$new" || { problem "$file" "could not be read, so it was left alone"; return 1; }
    fi
    "$2" >"$lines"
    if [ ! -s "$lines" ] && ! grep -qsF "$SHELL_BEGIN" "$file"; then return 0; fi
    {
        echo "$SHELL_BEGIN"
        echo "# Written by Dev-Setup-Script, which replaces everything up to the last line"
        cat "$lines"
        echo "$SHELL_END"
    } >>"$new"
    # Written in place, because the file may be a link into a dotfiles folder
    if [ "$(tail -n 1 "$new")" != "$SHELL_END" ] || ! as_user sh -c '
            cat >"$1.dev-setup" && { [ ! -e "$1" ] || [ -w "$1" ]; } || { rm -f "$1.dev-setup"; exit 1; }
            cat "$1.dev-setup" >"$1" && rm -f "$1.dev-setup"' sh "$file" <"$new"; then
        problem "$file" "could not be written"
        return 1
    fi
    ok "Shell" "$file"
}

startup_files() {
    case "$(basename "${USER_SHELL:-sh}")" in
        bash) shell_file .bashrc shell_lines ;;
        zsh) shell_file .zshrc shell_lines ;;
        fish) shell_file .config/fish/conf.d/dev-setup.fish shell_lines_fish ;;
        *) shell_file .profile shell_lines_plain ;;
    esac
    # A second shell that is set up as well
    if [ "$(basename "${USER_SHELL:-sh}")" != zsh ] && [ -f "$USER_HOME/.zshrc" ]; then shell_file .zshrc shell_lines; fi
    if [ "$(basename "${USER_SHELL:-sh}")" != bash ] && [ -f "$USER_HOME/.bashrc" ]; then shell_file .bashrc shell_lines; fi
}
