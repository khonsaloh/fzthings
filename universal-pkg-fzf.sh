#!/bin/sh

# Universal Interactive Package Manager Wrapper with fzf (POSIX sh)
# Supports: APT (Debian/Ubuntu), Pacman (Arch), DNF (Fedora/RHEL), XBPS (Void), APK (Alpine), Zypper (openSUSE), Brew (macOS/Linux), Termux (pkg)

for dep in fzf awk; do
    command -v "$dep" >/dev/null 2>&1 || {
        printf '\033[0;31mError: %s is not installed.\033[0m\n' "$dep"
        exit 1
    }
done

export LESS='-R'

# Detect privilege escalation (not needed on Termux or Brew)
if [ -n "$TERMUX_VERSION" ] || [ "$(id -u)" -eq 0 ]; then
    export priv=""
elif command -v sudo >/dev/null 2>&1; then
    export priv="sudo"
elif command -v doas >/dev/null 2>&1; then
    export priv="doas"
else
    export priv=""
fi

: "${no_confirm:=1}"

# Detect Package Manager automatically (or allow override via PKG_MGR=...)
if [ -z "$PKG_MGR" ]; then
    if [ -n "$TERMUX_VERSION" ] && command -v pkg >/dev/null 2>&1; then
        PKG_MGR="termux"
    elif command -v apt-cache >/dev/null 2>&1 && command -v dpkg-query >/dev/null 2>&1; then
        PKG_MGR="apt"
    elif command -v pacman >/dev/null 2>&1; then
        PKG_MGR="pacman"
    elif command -v dnf >/dev/null 2>&1; then
        PKG_MGR="dnf"
    elif command -v xbps-query >/dev/null 2>&1; then
        PKG_MGR="xbps"
    elif command -v apk >/dev/null 2>&1; then
        PKG_MGR="apk"
    elif command -v zypper >/dev/null 2>&1; then
        PKG_MGR="zypper"
    elif command -v brew >/dev/null 2>&1; then
        PKG_MGR="brew"
    else
        printf '\033[0;31mError: No supported package manager detected.\033[0m\n'
        exit 1
    fi
fi
export PKG_MGR

# Pure POSIX builtin colorizer (zero external forks)
_colorize() {
    _rest="$1"
    while [ -n "$_rest" ]; do
        case "$_rest" in
            *\[*\]*)
                _before="${_rest%%\[*}"
                _after_open="${_rest#*\[}"
                _inside="${_after_open%%\]*}"
                _rest="${_after_open#*\]}"
                printf '%s\033[0;32m[%s]\033[0m' "$_before" "$_inside"
                ;;
            *)
                printf '%s' "$_rest"
                break
                ;;
        esac
    done
    printf '\n'
}

# Keybindings
: "${install_pkgs:=ctrl-i}"
: "${remove_pkgs:=ctrl-r}"
: "${purge_pkgs:=ctrl-p}"
: "${upgrade_all:=ctrl-u}"
: "${list_installed:=ctrl-l}"
: "${list_all:=ctrl-a}"
: "${clean_cache:=ctrl-w}"
: "${show_files:=ctrl-f}"
: "${find_owner:=ctrl-z}"

tmp_dir="${TMPDIR:-/tmp}"
cache_file="$tmp_dir/upm_cache_${PKG_MGR}_${USER:-$(id -u)}.txt"

_build_cache() {
    mkdir -p "$tmp_dir"
    tmp_build=$(mktemp "$tmp_dir/upm_build.XXXXXX") || return 1

    case "$PKG_MGR" in
        apt|termux)
            {
                dpkg-query -W -f='INST\t${Package}\n' 2>/dev/null
                apt-cache search '' 2>/dev/null
            } | awk '
                /^INST	/ { installed[substr($0, 6)] = 1; next }
                {
                    pkg = $1; sub(/^[^ ]+ - /, "", $0)
                    if (pkg in installed) printf "%s	[0;32m[instalado][0m %s
", pkg, $0
                    else printf "%s	%s
", pkg, $0
                }' > "$tmp_build"
            ;;
        pacman)
            {
                pacman -Qq 2>/dev/null | awk '{ print "INST	" $0 }'
                pacman -Ss 2>/dev/null | awk '
                    /^[^ ]/ {
                        sub(/^[^\/]+\//, "", $1)
                        pkg = $1
                        getline desc
                        sub(/^[ 	]+/, "", desc)
                        print pkg " - " desc
                    }'
            } | awk '
                /^INST	/ { installed[substr($0, 6)] = 1; next }
                {
                    pkg = $1; sub(/^[^ ]+ - /, "", $0)
                    if (pkg in installed) printf "%s	[0;32m[instalado][0m %s
", pkg, $0
                    else printf "%s	%s
", pkg, $0
                }' > "$tmp_build"
            ;;
        xbps)
            {
                xbps-query -l 2>/dev/null | awk '{ sub(/-[^-]+$/, "", $2); print "INST	" $2 }'
                xbps-query -Rs '' 2>/dev/null | awk '{
                    pkg = $2; sub(/-[^-]+$/, "", pkg)
                    $1 = ""; $2 = ""; sub(/^[ 	]+/, "", $0)
                    print pkg " - " $0
                }'
            } | awk '
                /^INST	/ { installed[substr($0, 6)] = 1; next }
                {
                    pkg = $1; sub(/^[^ ]+ - /, "", $0)
                    if (pkg in installed) printf "%s	[0;32m[instalado][0m %s
", pkg, $0
                    else printf "%s	%s
", pkg, $0
                }' > "$tmp_build"
            ;;
        dnf)
            {
                rpm -qa --qf 'INST\t%{NAME}\n' 2>/dev/null
                dnf -q list available 2>/dev/null | awk 'NF>=2 && $1 !~ /^(Available|Last)/ { sub(/\.[^.]+$/, "", $1); print $1 " - " $2 }'
            } | awk '
                /^INST	/ { installed[substr($0, 6)] = 1; next }
                {
                    pkg = $1; sub(/^[^ ]+ - /, "", $0)
                    if (pkg in installed) printf "%s	[0;32m[instalado][0m %s
", pkg, $0
                    else printf "%s	%s
", pkg, $0
                }' > "$tmp_build"
            ;;
        apk)
            {
                apk info 2>/dev/null | awk '{ print "INST	" $0 }'
                apk search -v 2>/dev/null | awk '{
                    pkg = $1; sub(/-[0-9].*$/, "", pkg)
                    $1 = ""; sub(/^[ 	-]+/, "", $0)
                    print pkg " - " $0
                }'
            } | awk '
                /^INST	/ { installed[substr($0, 6)] = 1; next }
                {
                    pkg = $1; sub(/^[^ ]+ - /, "", $0)
                    if (pkg in installed) printf "%s	[0;32m[instalado][0m %s
", pkg, $0
                    else printf "%s	%s
", pkg, $0
                }' > "$tmp_build"
            ;;
        zypper)
            {
                rpm -qa --qf 'INST\t%{NAME}\n' 2>/dev/null
                zypper -q se 2>/dev/null | awk -F'|' 'NF>=4 && $1 ~ /^[ i]/ { gsub(/^[ 	]+|[ 	]+$/, "", $2); gsub(/^[ 	]+|[ 	]+$/, "", $3); print $2 " - " $3 }'
            } | awk '
                /^INST	/ { installed[substr($0, 6)] = 1; next }
                {
                    pkg = $1; sub(/^[^ ]+ - /, "", $0)
                    if (pkg in installed) printf "%s	[0;32m[instalado][0m %s
", pkg, $0
                    else printf "%s	%s
", pkg, $0
                }' > "$tmp_build"
            ;;
        brew)
            {
                brew list -1 2>/dev/null | awk '{ print "INST	" $0 }'
                brew formulae 2>/dev/null | awk '{ print $0 " - Homebrew formula" }'
            } | awk '
                /^INST	/ { installed[substr($0, 6)] = 1; next }
                {
                    pkg = $1; sub(/^[^ ]+ - /, "", $0)
                    if (pkg in installed) printf "%s	[0;32m[instalado][0m %s
", pkg, $0
                    else printf "%s	%s
", pkg, $0
                }' > "$tmp_build"
            ;;
    esac

    [ -s "$tmp_build" ] && mv -f "$tmp_build" "$cache_file" || rm -f "$tmp_build"
}

_pause() {
    printf '\nPulsa Enter para volver al menu...'
    read -r _
}

# Subshell action router
case "$1" in
    --refresh)
        _build_cache
        cat "$cache_file"
        exit 0
        ;;
    --list-all)
        [ -s "$cache_file" ] || _build_cache
        cat "$cache_file"
        exit 0
        ;;
    --list-installed)
        awk '/\033\[0;32m\[instalado\]/' "$cache_file"
        exit 0
        ;;
    --preview)
        pkg="$2"
        case "$PKG_MGR" in
            apt|termux) apt-cache show "$pkg" 2>/dev/null ;;
            pacman)     pacman -Si "$pkg" 2>/dev/null || pacman -Qi "$pkg" 2>/dev/null ;;
            xbps)       xbps-query -R "$pkg" 2>/dev/null ;;
            dnf)        dnf info "$pkg" 2>/dev/null ;;
            apk)        apk info -a "$pkg" 2>/dev/null ;;
            zypper)     zypper info "$pkg" 2>/dev/null ;;
            brew)       brew info "$pkg" 2>/dev/null ;;
        esac
        exit 0
        ;;
    --install)
        shift
        [ $# -eq 0 ] && exit 0
        case "$PKG_MGR" in
            apt)    [ "$no_confirm" = '1' ] && f="-y" || f=""; $priv apt install $f "$@" ;;
            termux) pkg install -y "$@" ;;
            pacman) [ "$no_confirm" = '1' ] && f="--noconfirm" || f=""; $priv pacman -S $f "$@" ;;
            xbps)   [ "$no_confirm" = '1' ] && f="-y" || f=""; $priv xbps-install $f "$@" ;;
            dnf)    [ "$no_confirm" = '1' ] && f="-y" || f=""; $priv dnf install $f "$@" ;;
            apk)    $priv apk add "$@" ;;
            zypper) [ "$no_confirm" = '1' ] && f="-y" || f=""; $priv zypper install $f "$@" ;;
            brew)   brew install "$@" ;;
        esac
        _pause
        exit 0
        ;;
    --remove)
        shift
        [ $# -eq 0 ] && exit 0
        case "$PKG_MGR" in
            apt)    [ "$no_confirm" = '1' ] && f="-y" || f=""; $priv apt autoremove $f "$@" ;;
            termux) pkg uninstall -y "$@" ;;
            pacman) [ "$no_confirm" = '1' ] && f="--noconfirm" || f=""; $priv pacman -Rs $f "$@" ;;
            xbps)   [ "$no_confirm" = '1' ] && f="-y" || f=""; $priv xbps-remove -R $f "$@" ;;
            dnf)    [ "$no_confirm" = '1' ] && f="-y" || f=""; $priv dnf remove $f "$@" ;;
            apk)    $priv apk del "$@" ;;
            zypper) [ "$no_confirm" = '1' ] && f="-y" || f=""; $priv zypper remove $f "$@" ;;
            brew)   brew uninstall "$@" ;;
        esac
        _pause
        exit 0
        ;;
    --purge)
        shift
        [ $# -eq 0 ] && exit 0
        case "$PKG_MGR" in
            apt)    [ "$no_confirm" = '1' ] && f="-y" || f=""; $priv apt purge $f "$@" ;;
            termux) pkg uninstall -y "$@" ;;
            pacman) [ "$no_confirm" = '1' ] && f="--noconfirm" || f=""; $priv pacman -Rns $f "$@" ;;
            xbps)   [ "$no_confirm" = '1' ] && f="-y" || f=""; $priv xbps-remove -Oo $f "$@" ;;
            dnf)    [ "$no_confirm" = '1' ] && f="-y" || f=""; $priv dnf remove $f "$@" ;;
            apk)    $priv apk del --purge "$@" ;;
            zypper) [ "$no_confirm" = '1' ] && f="-y" || f=""; $priv zypper remove --clean-deps $f "$@" ;;
            brew)   brew uninstall --zap "$@" ;;
        esac
        _pause
        exit 0
        ;;
    --upgrade)
        case "$PKG_MGR" in
            apt)    [ "$no_confirm" = '1' ] && f="-y" || f=""; $priv apt update $f && $priv apt upgrade $f ;;
            termux) pkg update -y && pkg upgrade -y ;;
            pacman) [ "$no_confirm" = '1' ] && f="--noconfirm" || f=""; $priv pacman -Syu $f ;;
            xbps)   [ "$no_confirm" = '1' ] && f="-y" || f=""; $priv xbps-install -Su $f ;;
            dnf)    [ "$no_confirm" = '1' ] && f="-y" || f=""; $priv dnf upgrade $f ;;
            apk)    $priv apk update && $priv apk upgrade ;;
            zypper) [ "$no_confirm" = '1' ] && f="-y" || f=""; $priv zypper refresh && $priv zypper update $f ;;
            brew)   brew update && brew upgrade ;;
        esac
        _pause
        exit 0
        ;;
    --clean)
        case "$PKG_MGR" in
            apt)    $priv apt autoremove -y && $priv apt clean ;;
            termux) pkg autoclean && pkg clean ;;
            pacman) $priv pacman -Sc --noconfirm ;;
            xbps)   $priv xbps-remove -Oo ;;
            dnf)    $priv dnf autoremove -y && $priv dnf clean all ;;
            apk)    $priv apk cache clean ;;
            zypper) $priv zypper clean --all ;;
            brew)   brew cleanup --prune=all ;;
        esac
        printf 'Cache limpiada.\n'
        _pause
        exit 0
        ;;
    --files)
        pkg="$2"
        [ -z "$pkg" ] && exit 0
        case "$PKG_MGR" in
            apt|termux) dpkg -L "$pkg" 2>/dev/null | less ;;
            pacman)     pacman -Ql "$pkg" 2>/dev/null | less ;;
            xbps)       xbps-query -f "$pkg" 2>/dev/null | less ;;
            dnf|zypper) rpm -ql "$pkg" 2>/dev/null | less ;;
            apk)        apk info -L "$pkg" 2>/dev/null | less ;;
            brew)       brew list "$pkg" 2>/dev/null | less ;;
        esac
        exit 0
        ;;
    --owner)
        clear
        printf 'Ruta o binario a buscar: '
        read -r bin
        [ -z "$bin" ] && exit 0
        case "$PKG_MGR" in
            apt|termux) dpkg -S "$bin" 2>/dev/null | less ;;
            pacman)     pacman -Qo "$bin" 2>/dev/null | less ;;
            xbps)       xbps-query -o "$bin" 2>/dev/null | less ;;
            dnf|zypper) rpm -qf "$bin" 2>/dev/null | less ;;
            apk)        apk info --who-owns "$bin" 2>/dev/null | less ;;
            brew)       printf 'No soportado directamente en brew\n'; _pause ;;
        esac
        exit 0
        ;;
esac

# Resolve absolute path using pure POSIX builtins
case "$0" in
    /*) SELF="$0" ;;
    */*) SELF="$(cd -- "${0%/*}" && pwd)/${0##*/}" ;;
    *) SELF="$(command -v -- "$0")" ;;
esac

HEADER_PKGS="$(_colorize "[$install_pkgs] Instalar [$remove_pkgs] Eliminar [$purge_pkgs] Purgar [$upgrade_all] Actualizar todo
[$list_installed] Ver instalados [$list_all] Ver todos [$clean_cache] Limpiar cache
[$show_files] Archivos del paquete [$find_owner] Buscar dueno [Tab] Multi-seleccion [Esc] Salir")"

TAB="$(printf '\t')"

# Build cache if missing or older than 12h
if [ ! -s "$cache_file" ] || [ -n "$(find "$cache_file" -mmin +720 2>/dev/null)" ]; then
    _build_cache
fi

fzf     --prompt="${PKG_MGR} > "     --marker="M"     --ansi     --delimiter="$TAB"     --with-nth="1.."     --layout=reverse     --cycle     --multi     --inline-info     --header="$HEADER_PKGS"     --border="${BORDER:-sharp}"     --preview ""$SELF" --preview {1}"     --preview-window="down:wrap:border-${PREVIEW_BORDER:-sharp}"     --exact     -i     --bind "$install_pkgs:execute("$SELF" --install {+1})+reload("$SELF" --refresh)"     --bind "$remove_pkgs:execute("$SELF" --remove {+1})+reload("$SELF" --refresh)"     --bind "$purge_pkgs:execute("$SELF" --purge {+1})+reload("$SELF" --refresh)"     --bind "$upgrade_all:execute("$SELF" --upgrade)+reload("$SELF" --refresh)"     --bind "$list_installed:reload("$SELF" --list-installed)"     --bind "$list_all:reload("$SELF" --list-all)"     --bind "$clean_cache:execute("$SELF" --clean)+reload("$SELF" --refresh)"     --bind "$show_files:execute("$SELF" --files {1})"     --bind "$find_owner:execute("$SELF" --owner)"     -q "${*:-}" < "$cache_file"
