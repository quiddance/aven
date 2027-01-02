# Source the installed copy. No checkout scripts run during shell startup.
function _aven_refresh_build_guard() {
    emulate -L zsh
    local base="$HOME/.local/share/aven-build-guard" dir="$PWD" owner link
    [[ -r "$base/checkout" ]] || return 0
    IFS= read -r owner < "$base/checkout" || return 0
    path=("${(@)path:#$base/bin}")
    dir="${dir:A}"
    while [[ "$dir" != / ]]; do
        if [[ "$dir" == "$owner" ]]; then
            path=("$base/bin" "${path[@]}")
            break
        fi
        if [[ -f "$dir/.git" && ! -L "$dir/.git" ]]; then
            IFS= read -r link < "$dir/.git" || link=""
            if [[ "$link" == "gitdir: "* ]]; then
                link="${link#gitdir: }"
                [[ "$link" = /* ]] || link="$dir/$link"
            fi
            if [[ "${link:A}" == "$owner/.git/worktrees/"* ]]; then
                path=("$base/bin" "${path[@]}")
                break
            fi
        fi
        dir="${dir:h}"
    done
    return 0
}
autoload -Uz add-zsh-hook
add-zsh-hook chpwd _aven_refresh_build_guard
_aven_refresh_build_guard
