[[ -o interactive ]] || return

[[ -f ~/.zsh-termsupport ]] && source ~/.zsh-termsupport

[[ -f ~/.nix-profile/etc/profile.d/hm-session-vars.sh ]] && source ~/.nix-profile/etc/profile.d/hm-session-vars.sh

# NixOS: setuid sudo lives in /run/wrappers/bin and must shadow the unwrapped copy.
export PATH="/run/wrappers/bin:$HOME/.nix-profile/bin:/nix/var/nix/profiles/default/bin:/run/current-system/sw/bin:/usr/local/bin:$HOME/bin:$PATH"

export XDG_CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
export XDG_DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
export XDG_STATE_HOME="${XDG_STATE_HOME:-$HOME/.local/state}"
export XDG_CACHE_HOME="${XDG_CACHE_HOME:-$HOME/.cache}"

export XDG_DESKTOP_DIR="$HOME/Desktop"
export XDG_DOCUMENTS_DIR="$HOME/Documents"
export XDG_DOWNLOAD_DIR="$HOME/Downloads"
export XDG_MUSIC_DIR="$HOME/Music"
export XDG_PICTURES_DIR="$HOME/Pictures"
export XDG_PUBLICSHARE_DIR="$HOME/Public"
export XDG_TEMPLATES_DIR="$HOME/.Templates"
export XDG_VIDEOS_DIR="$HOME/Videos"

export NH_FLAKE="$HOME/dots"
export EDITOR=hx
export VISUAL=hx
export SKIM_DEFAULT_OPTIONS="--height=40% --layout=reverse --bind='ctrl-j:down,ctrl-k:up' \
  --color=bg+:#313244,spinner:#f5e0dc,hl:#f38ba8,fg:#cdd6f4,header:#f38ba8,info:#cba6f7,pointer:#f5e0dc,marker:#f5e0dc,fg+:#cdd6f4,prompt:#cba6f7,hl+:#f38ba8"
export SKIM_ALT_C_COMMAND="fd --type d --hidden --follow --exclude .git"
export SKIM_CTRL_T_COMMAND="fd --type f --hidden --follow --exclude .git"

# macOS bsdtar writes ._* files and SCHILY.* headers into archives.
[[ "$OSTYPE" == darwin* ]] && alias tar='gtar'

alias ..='cd ..'
alias ...='cd ../..'
alias ....='cd ../../..'
alias c='clear'
alias cat='bat'
alias l='eza --group --header --group-directories-first --long --git --all --binary --all --icons always'
alias ls='eza'
alias nb='nix build'
alias nd='nix develop'
alias nfc='nix flake check'
alias nfca='nix flake check --all-systems'
alias nfl='nix flake lock'
alias nfs='nix flake show'
alias nfu='nix flake update'
alias nhs='nh home switch -b backup'
alias tf='tofu'
alias tg='terragrunt'
alias tree='eza --tree'
alias zj='zellij'
alias zja='zellij attach'
alias zjac='zellij attach -c'
alias zjda='zellij da'
alias zjka='zellij ka'
alias zjls='zellij ls'
alias mwg='GITEA_TOKEN="$(rbw get gitea-access-token)" merge-when-green'
alias deploy='instant-deploy'
alias ge='hx $(git ls)'
alias j='jj'
alias je='hx $(jj diff --name-only)'

alias eza='eza --icons always --git --group-directories-first --header --color=always --long --no-filesize --no-time --no-user --no-permissions'
alias la='eza -a'
alias ll='eza -l'
alias lla='eza -la'
alias lt='eza --tree'

alias dra='direnv allow'
alias drb='direnv block'
alias drr='direnv reload'

_github_repo_slug() {
  if (( $# != 1 )) || [[ -z "$1" || "$1" != */* ]]; then
    echo "Usage: <user/repo>" >&2
    return 1
  fi

  local repo=$1
  repo=${repo#github:}
  repo=${repo#https://github.com/}
  repo=${repo#git@github.com:}
  repo=${repo%.git}
  echo "$repo"
}

_github_repo_dir() {
  local repo=$1
  repo=${repo:t}
  echo "${repo%.git}"
}

rebase() {
  if (( $# > 1 )); then
    echo "Usage: rebase [remote]" >&2
    return 1
  fi

  local remote=${1:-origin}
  jj git fetch --remote "$remote" && jj rebase -s 'roots(mutable())' -d 'trunk()'
}

clone() {
  local cd_after=1 repo arg
  while (( $# > 0 )); do
    arg=$1
    shift
    case "$arg" in
      --no-cd|--no-chdir|-n) cd_after=0 ;;
      -*) echo "Usage: clone [--no-cd] <user/repo>" >&2; return 1 ;;
      *)
        if [[ -n "$repo" ]]; then
          echo "Usage: clone [--no-cd] <user/repo>" >&2
          return 1
        fi
        repo=$arg
        ;;
    esac
  done
  if [[ -z "$repo" ]]; then
    echo "Usage: clone [--no-cd] <user/repo>" >&2
    return 1
  fi

  local slug base dest
  slug=$(_github_repo_slug "$repo") || return
  base="$HOME/git"
  dest="$base/$(_github_repo_dir "$slug")"
  if [[ -e "$dest" ]]; then
    echo "clone: $dest already exists" >&2
    return 1
  fi

  mkdir -p -- "$base" || return
  git clone --depth=1 "https://github.com/$slug" "$dest" || return
  jj git init --colocate "$dest" || return
  if (( cd_after )); then
    cd -- "$dest"
  fi
}

fork() {
  local cd_after=1 repo arg
  while (( $# > 0 )); do
    arg=$1
    shift
    case "$arg" in
      --no-cd|--no-chdir|-n) cd_after=0 ;;
      -*) echo "Usage: fork [--no-cd] <user/repo>" >&2; return 1 ;;
      *)
        if [[ -n "$repo" ]]; then
          echo "Usage: fork [--no-cd] <user/repo>" >&2
          return 1
        fi
        repo=$arg
        ;;
    esac
  done
  if [[ -z "$repo" ]]; then
    echo "Usage: fork [--no-cd] <user/repo>" >&2
    return 1
  fi

  local slug base dest
  slug=$(_github_repo_slug "$repo") || return
  base="$HOME/git"
  dest="$base/$(_github_repo_dir "$slug")"
  if [[ -e "$dest" ]]; then
    echo "fork: $dest already exists" >&2
    return 1
  fi

  mkdir -p -- "$base" || return
  (cd -- "$base" && gh repo fork "$slug" --clone) || return
  jj git init --colocate "$dest" || return
  if (( cd_after )); then
    cd -- "$dest"
  fi
}

upterm-tmux() {
  if (( $# < 1 || $# > 2 )); then
    echo "Usage: upterm-tmux <github-username> [tmux-session]" >&2
    return 1
  fi
  if ! command -v tmux >/dev/null 2>&1; then
    echo "upterm-tmux: tmux is not in PATH" >&2
    return 127
  fi

  local github_user=$1
  local session_name=${2:-pair-programming}
  local server=${UPTERM_SERVER:-ssh://upterm.mulatta.io:2323}
  local quoted_session=${(q)session_name}
  local -a upterm_cmd

  if command -v upterm >/dev/null 2>&1; then
    upterm_cmd=(upterm host)
  else
    upterm_cmd=(nix run nixpkgs#upterm -- host)
  fi

  echo "Starting upterm tmux session '$session_name' on $server" >&2
  echo "Share the SSH Session printed by upterm with your peer." >&2
  "${upterm_cmd[@]}" \
    --github-user "$github_user" \
    --server "$server" \
    --force-command "tmux attach-session -t $quoted_session" \
    -- tmux new-session -A -s "$session_name"
}

tmux-upterm() {
  upterm-tmux "$@"
}

y() {
  local tmp=$(mktemp -t "yazi-cwd.XXXXX")
  command yazi "$@" --cwd-file="$tmp"
  local cwd
  if cwd=$(< "$tmp") && [[ -n "$cwd" && "$cwd" != "$PWD" && -d "$cwd" ]]; then
    builtin cd -- "$cwd"
  fi
  rm -f -- "$tmp"
}

mk() {
  [[ $# -eq 0 ]] && { echo "Usage: mk <directory_name>"; return 1; }
  mkdir -p -- "$1" && cd -- "$1" && jj git init --colocate
}

g() {
  if [[ $# -eq 0 ]]; then
    local trunk base
    local -a range
    trunk=$(git trunk 2>/dev/null) || return
    base=$(git merge-base HEAD "$trunk") || return
    if git rev-parse --verify --quiet "$base^" >/dev/null; then
      range=("$base^..HEAD")
    else
      range=(--root HEAD)
    fi
    command git log --graph --pretty=format:'%C(auto)%h %s%C(auto)%d' --date-order "$range[@]"
  else
    command git "$@"
  fi
}

reporoot() {
  cd "$(git rev-parse --show-toplevel)"
}

real-which() {
  readlink -f "$(command which "$@")"
}

hm() {
  nix run "$HOME/dots#hm" -- "$@"
}

tempdir() {
  local random_adjective=$(shuf -n 1 "$HOME/.zsh/random-adjective.txt")
  local random_name=$(shuf -n 1 "$HOME/.zsh/random-name.txt")

  cd "$(mktemp -d "/tmp/$random_adjective-$random_name-XXXXXX")"
}
alias tmpd=tempdir

hmg() {
  local current_gen=$(home-manager generations | head -n 1 | awk '{print $7}')
  home-manager generations | awk '{print $7}' | tac | \
    sk --preview "nvd --color=always diff $current_gen {}" | \
    xargs -I{} bash {}/activate
}

nix-pkg-path() {
  if [[ $# != 1 ]]; then
    echo "USAGE: nix-pkg-path <package>" >&2
    return 1
  fi
  nix-shell -p "$1" --run 'echo $buildInputs'
}

nix-unpack() {
  if [[ $# != 1 ]]; then
    echo "USAGE: nix-unpack <package>" >&2
    return 1
  fi
  local pkg=$1
  nix-shell \
    -E "with import <nixpkgs> {}; mkShell { buildInputs = [ (srcOnly pkgs.$pkg) ]; }" \
    --run "cp -r \$buildInputs $pkg; chmod -R +w $pkg"
}

nix-call-package() {
  if [[ $# -lt 1 ]]; then
    echo "USAGE: nix-call-package <file.nix> [args...]" >&2
    return 1
  fi
  local file=$1
  shift
  nix-build -E "with import <nixpkgs> {}; pkgs.callPackage $file {}" "$@"
}

nix-update() {
  if [[ -f $HOME/git/nix-update/flake.nix ]]; then
    nix run $HOME/git/nix-update#nix-update -- "$@"
  else
    nix run nixpkgs#nix-update -- "$@"
  fi
}

nix-fast-build() {
  nix run github:mic92/nix-fast-build -- "$@"
}

nixify() {
  if [[ ! -e shell.nix ]] && [[ ! -e default.nix ]]; then
    nix flake new -t github:mulatta/flake-templates#nix-shell .
  elif [[ ! -e .envrc ]]; then
    echo "use nix" > .envrc
  fi
  direnv allow
  ${EDITOR:-vim} default.nix
}

flakify() {
  if [[ -n "$1" ]]; then
    nix flake init -t "github:mulatta/flake-templates#$1" || return
  else
    nix flake init -t github:mulatta/flake-templates || return
  fi
  jj git init --colocate .
}

uvfy() {
  local template="uv"
  [[ "$1" == "pure" ]] && template="uv2nix"
  nix flake init -t "github:mulatta/flake-templates#$template" && uv init && direnv allow
}

t() {
  case "$1" in
    n)  shift; command todo new "$@" ;;
    l)  shift; command todo list "$@" ;;
    raw) shift; (export TODOMAN_DISABLE_CUSTOM_LIST=1; command todo "$@") ;;
    d)  shift; command todo done "$@" ;;
    e)  shift; command todo edit "$@" ;;
    s)  shift; command todo show "$@" ;;
    c)  shift; command todo cancel "$@" ;;
    rm) shift; command todo delete "$@" ;;
    mv) shift; command todo move "$@" ;;
    cp) shift; command todo copy "$@" ;;
    fl) shift; command todo flush "$@" ;;
    "") command todo list ;;
    *)  command todo "$@" ;;
  esac
}

cal() {
  if [[ $# -eq 0 ]]; then
    command khal calendar
  else
    command khal "$@"
  fi
}

[[ -d ~/.zsh-completions/src ]] && fpath=(~/.zsh-completions/src $fpath)
[[ -d ~/.nix-profile/share/zsh/site-functions ]] && fpath=(~/.nix-profile/share/zsh/site-functions $fpath)

autoload -Uz compinit
if [[ -n ~/.cache/zcompdump(#qN.mh+24) ]]; then
  compinit -d "$HOME/.cache/zcompdump"
else
  compinit -d "$HOME/.cache/zcompdump" -C
fi

zstyle ':completion:*' matcher-list 'm:{a-zA-Z}={A-Za-z}'
zstyle ':completion:*' menu select
zstyle ':completion:*' list-colors "${(s.:.)LS_COLORS}"
zstyle ':completion:*' completer _complete _match _approximate
zstyle ':completion:*:match:*' original only
zstyle ':completion:*:approximate:*' max-errors 2 numeric
zstyle ':completion:*' group-name ''
zstyle ':completion:*:descriptions' format '%F{yellow}-- %d --%f'
zstyle ':completion:*' special-dirs true
zstyle ':completion:*' use-cache on
zstyle ':completion:*' cache-path "$HOME/.cache/zsh/compcache"

# fzf-tab loads after compinit and before widget wrappers: https://github.com/Aloxaf/fzf-tab#install

if [[ -f ~/.zsh-fzf-tab/fzf-tab.plugin.zsh ]]; then
  source ~/.zsh-fzf-tab/fzf-tab.plugin.zsh
  zstyle ':fzf-tab:*' fzf-command sk
  zstyle ':fzf-tab:*' fzf-min-height 4
  zstyle ':fzf-tab:*' show-group none
  zstyle ':fzf-tab:*' fzf-flags --height=40% --layout=reverse --no-info
  zstyle ':fzf-tab:*' switch-group '<' '>'
  zstyle ':fzf-tab:complete:cd:*' fzf-preview 'eza -1 --color=always $realpath 2>/dev/null || ls -1 $realpath'
fi

[[ -f ~/.zsh-autosuggestions/zsh-autosuggestions.zsh ]] && \
  source ~/.zsh-autosuggestions/zsh-autosuggestions.zsh

[[ -f ~/.zsh-autopair/autopair.zsh ]] && {
  source ~/.zsh-autopair/autopair.zsh
  autopair-init
}

if [[ -f ~/.nix-profile/share/zsh-helix-mode/zsh-helix-mode.plugin.zsh ]]; then
  if [[ "$OSTYPE" == darwin* ]]; then
    export ZHM_CLIPBOARD_PIPE_CONTENT_TO="pbcopy"
    export ZHM_CLIPBOARD_READ_CONTENT_FROM="pbpaste"
  else
    zhm_clip_copy() {
      local s
      s=$(cat; print x)
      s=${s%x}
      if (( $+commands[wl-copy] )) && [[ -n $WAYLAND_DISPLAY ]]; then
        print -rn -- "$s" | wl-copy 2>/dev/null
      fi
      print -rn -- "$s" | osc52
    }
    zhm_clip_paste() {
      (( $+commands[wl-paste] )) && wl-paste --no-newline 2>/dev/null
    }
    export ZHM_CLIPBOARD_PIPE_CONTENT_TO="zhm_clip_copy"
    export ZHM_CLIPBOARD_READ_CONTENT_FROM="zhm_clip_paste"
  fi
  source ~/.nix-profile/share/zsh-helix-mode/zsh-helix-mode.plugin.zsh

  if (( $+widgets[autosuggest-accept] )); then
    ZSH_AUTOSUGGEST_CLEAR_WIDGETS+=(
      zhm_accept
      zhm_accept_or_insert_newline
      zhm_prompt_accept
      zhm_history_prev
      zhm_history_next
      zhm_move_up_or_history_prev
      zhm_move_down_or_history_next
    )
  fi
fi

# fast-syntax-highlighting must load after every other plugin.
if [[ -f ~/.fast-syntax-highlighting/fast-syntax-highlighting.plugin.zsh ]]; then
  source ~/.fast-syntax-highlighting/fast-syntax-highlighting.plugin.zsh
  (( $+functions[zhm-add-update-region-highlight-hook] )) && zhm-add-update-region-highlight-hook
fi

if command -v sk &>/dev/null; then
  source ~/.nix-profile/share/skim/key-bindings.zsh 2>/dev/null
  # skim's default keys collide with zellij and atuin.
  bindkey -r '^T' '^R' '\ec' 2>/dev/null
  # Alt+D jumps to a directory, Alt+G picks a file.
  bindkey '\ed' skim-cd-widget 2>/dev/null
  bindkey '\eg' skim-file-widget 2>/dev/null
fi

command -v nix-your-shell &>/dev/null && eval "$(nix-your-shell zsh)"

command -v zoxide &>/dev/null && eval "$(zoxide init zsh --cmd cd)"

if command -v starship &>/dev/null && [[ "$TERM" != "dumb" ]]; then
  eval "$(starship init zsh)"
fi

if command -v jj &>/dev/null; then
  source <(COMPLETE=zsh jj)

  _jj_bookmark_names() {
    local -a bookmarks
    bookmarks=("${(@f)$(command jj bookmark list -T 'name ++ "\n"' 2>/dev/null | sort -u)}")
    _describe 'bookmarks' bookmarks
  }

  _jj_dynamic_completion() {
    local _CLAP_COMPLETE_INDEX=$((CURRENT - 1))
    local _CLAP_IFS=$'\n'
    local -a completions dirs other
    local completion value desc dir_no_slash

    completions=("${(@f)$(
      _CLAP_IFS="$_CLAP_IFS" \
        _CLAP_COMPLETE_INDEX="$_CLAP_COMPLETE_INDEX" \
        COMPLETE="zsh" \
        command jj -- "${words[@]}" 2>/dev/null
    )}")

    if [[ -n $completions ]]; then
      for completion in $completions; do
        value="${completion%%:*}"
        if [[ "$value" == */ ]]; then
          dir_no_slash="${value%/}"
          if [[ "$completion" == *:* ]]; then
            desc="${completion#*:}"
            dirs+=("$dir_no_slash:$desc")
          else
            dirs+=("$dir_no_slash")
          fi
        else
          other+=("$completion")
        fi
      done
      [[ -n $dirs ]] && _describe 'values' dirs -S '/' -r '/'
      [[ -n $other ]] && _describe 'values' other
    fi
  }

  _jj_with_scope_aliases() {
    case "${words[2]}" in
      cap|topic|trunk)
        if (( CURRENT == 3 )); then
          _jj_bookmark_names
          return
        fi
        ;;
    esac

    _jj_dynamic_completion "$@"
  }

  compdef _jj_with_scope_aliases jj
  compdef _jj_with_scope_aliases j
fi

# fzf-tab shows only matches from zsh completion, so wrappers need compdef.
(( $+commands[git] )) && compdef g=git
(( $+commands[home-manager] )) && compdef hm=home-manager
(( $+commands[khal] )) && compdef cal=khal
(( $+commands[yazi] )) && compdef y=yazi
(( $+commands[todo] )) && compdef t=todo

_forklift() {
  local curcontext="$curcontext" state line
  typeset -A opt_args
  local -a commands global_options submit_options sync_options merge_options get_options repair_options unfreeze_options status_options track_options pr_options ui_options

  commands=(
    'submit:Push branches and create or update PRs for the current stack'
    's:Alias for submit'
    'sync:Fetch, advance trunk, and rebase tracked stacks onto it'
    'merge:Fast-forward trunk onto an approved, mergeable stack'
    'm:Alias for merge'
    'get:Fetch a PR and its stack into a local tracked stack'
    'g:Alias for get'
    'repair:Rebuild forklift bookmarks and cache for a stack'
    'r:Alias for repair'
    'unfreeze:Turn a frozen dependency back into an owned, editable change'
    'uf:Alias for unfreeze'
    'status:Show state of tracked stacks and PRs'
    'st:Alias for status'
    'track:Adopt an existing branch and its open PR into tracking'
    'tr:Alias for track'
    'pr:Open a pull request in browser'
    'ui:Open jjui filtered to tracked stacks'
    'l:Alias for ui'
    'help:Print help for command or subcommand'
  )
  global_options=(
    '(-v --verbose)'{-v,--verbose}'[show verbose output]'
    '(-n --dry-run)'{-n,--dry-run}'[preview planned changes]'
    '(-h --help)'{-h,--help}'[print help]'
    '(-V --version)'{-V,--version}'[print version]'
  )
  submit_options=('--draft[create PRs as draft]' '--ready[mark PRs ready for review]')
  sync_options=('--submit[submit after syncing]' '--current[only sync current stack]')
  merge_options=('--delete-branch[delete remote branches after merge]' ':target:')
  get_options=(':target:')
  repair_options=(':target:')
  unfreeze_options=(':target:')
  status_options=('--json[print JSON output]')
  track_options=(':target:')
  pr_options=(':target:')
  ui_options=('--all[show all tracked stacks]')

  _arguments -C \
    $global_options \
    '1:command:->command' \
    '*::arg:->args' && return

  case $state in
    command)
      _describe -t commands 'forklift command' commands
      ;;
    args)
      case ${line[1]} in
        submit|s) _arguments $global_options $submit_options ;;
        sync) _arguments $global_options $sync_options ;;
        merge|m) _arguments $global_options $merge_options ;;
        get|g) _arguments $global_options $get_options ;;
        repair|r) _arguments $global_options $repair_options ;;
        unfreeze|uf) _arguments $global_options $unfreeze_options ;;
        status|st) _arguments $global_options $status_options ;;
        track|tr) _arguments $global_options $track_options ;;
        pr) _arguments $global_options $pr_options ;;
        ui|l) _arguments $global_options $ui_options ;;
        help) _describe -t commands 'forklift command' commands ;;
        *) _files ;;
      esac
      ;;
  esac
}
(( $+commands[forklift] )) && compdef _forklift forklift fl

_merge_when_green() {
  _arguments \
    '(-h --help)'{-h,--help}'[show help]' \
    '--no-wait[do not wait for CI checks to complete]' \
    '(-m --message)'{-m,--message}'[PR title and body separated by newline]:message:'
}
(( $+commands[merge-when-green] )) && compdef _merge_when_green merge-when-green mwg

if command -v atuin &>/dev/null; then
  eval "$(atuin init zsh --disable-up-arrow)"
  # atuin binds only the emacs and vi keymaps, so Ctrl+R needs the helix ones too.
  bindkey -M hxins '^R' atuin-search 2>/dev/null
  bindkey -M hxnor '^R' atuin-search 2>/dev/null
fi

if [[ -n "${commands[direnv-instant]}" ]]; then
  export DIRENV_INSTANT_MUX_DELAY=6
  eval "$(direnv-instant hook zsh)"
fi

_zellij_update_tabname() {
  [[ -z "$ZELLIJ" ]] && return
  local current_dir="$PWD" tab_name
  if [[ "$current_dir" == "$HOME" ]]; then
    tab_name="~"
  else
    tab_name="${current_dir##*/}"
  fi
  if git rev-parse --is-inside-work-tree &>/dev/null; then
    local git_root
    git_root=$(git rev-parse --show-superproject-working-tree 2>/dev/null)
    [[ -z "$git_root" ]] && git_root=$(git rev-parse --show-toplevel 2>/dev/null)
    if [[ -n "$git_root" && "${git_root:l}" != "${current_dir:l}" ]]; then
      tab_name="${git_root##*/}/${current_dir##*/}"
    fi
  fi
  nohup zellij action rename-tab "$tab_name" &>/dev/null
}

if [[ -n "$ZELLIJ" ]]; then
  chpwd_functions+=(_zellij_update_tabname)
  _zellij_update_tabname
fi

if [[ -n "$GHOSTTY_RESOURCES_DIR" ]]; then
  [[ -f "$GHOSTTY_RESOURCES_DIR/shell-integration/zsh/ghostty-integration" ]] && \
    source "$GHOSTTY_RESOURCES_DIR/shell-integration/zsh/ghostty-integration"
fi

HISTFILE="$HOME/.local/state/zsh_history"
HISTSIZE=50000
SAVEHIST=50000
setopt HIST_IGNORE_DUPS
setopt HIST_IGNORE_SPACE
setopt SHARE_HISTORY
setopt EXTENDED_HISTORY

# Right arrow or Ctrl+E accepts the suggestion, Alt+Right accepts one word.
bindkey '^[[C' autosuggest-accept
bindkey '^[OC' autosuggest-accept
bindkey '^E' autosuggest-accept
bindkey '^[^[[C' forward-word
bindkey '^[O3C' forward-word

autoload -Uz edit-command-line
# Alt+E edits the command line in $EDITOR.
zle -N edit-command-line
bindkey '^[e' edit-command-line

export PATH="$HOME/.local/bin:$PATH"

if (( $+commands[macism] )); then
  autoload -Uz add-zsh-hook
  # The macOS input source is global, so it changes only while the terminal reports focus.
  _focus_report_on() { printf '\e[?1004h' }
  _focus_report_off() { printf '\e[?1004l' }
  add-zsh-hook precmd _focus_report_on
  add-zsh-hook preexec _focus_report_off

  _focus_in() { macism com.apple.keylayout.ABC &>/dev/null &! }
  _focus_out() { : }
  zle -N _focus_in
  zle -N _focus_out
  for keymap in main hxins hxnor; do
    bindkey -M $keymap '^[[I' _focus_in 2>/dev/null
    bindkey -M $keymap '^[[O' _focus_out 2>/dev/null
  done
  unset keymap
fi

if command -v wt >/dev/null 2>&1; then eval "$(command wt config shell init zsh)"; fi
