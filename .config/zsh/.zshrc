export LANG=ja_JP.UTF-8

export XDG_CONFIG_HOME="$HOME/.config"

alias refresh=". ~/.config/zsh/.zshrc"

# ================================ 
# Zsh Plugins 
# ================================ 

# zplug [https://github.com/zplug/zplug]
# - Zsh Plugin Manager
if [ -e ~/.zplug ]; then
  export ZPLUG_HOME=~/.zplug
elif [ -e /opt/homebrew/opt/zplug ]; then
  export ZPLUG_HOME=/opt/homebrew/opt/zplug # installed by brew
fi
if [[ ! -f ${ZPLUG_HOME}/init.zsh ]]; then
  echo "NOT INSTALLED: zplug/zplug (https://github.com/zplug/zplug)"
else
	source ${ZPLUG_HOME}/init.zsh

	zplug "b4b4r07/enhancd", use:init.sh
	zplug "zdharma/fast-syntax-highlighting"

	# zplug check returns true if all packages are installed
	# Therefore, when it returns false, run zplug install
	if ! zplug check --verbose; then
		printf 'Install? [y/N]: '
		if read -q; then
			echo; zplug install
		fi
	fi
	
	# source plugins and add commands to the PATH
	zplug load

	# zplug check returns true if the given repository exists
	if zplug check 'b4b4r07/enhancd'; then
		# setting if enhancd is available
		export ENHANCD_FILTER=fzf
	fi
fi

# ================================ 
# Check OS
# ================================ 

OS_NAME=$(
  case $OSTYPE in
    linux*)  echo 'Linux' ;;
    darwin*) echo 'MacOS' ;;
    MINGW*)  echo 'Windows' ;;
    *)       echo 'Unknown' ;;
  esac
)

# ================================ 
# Key Binding
# ================================ 

# vim-like style
bindkey -v

# Disable keymaps
bindkey -r '^T' 

# Ctrl-P: EOF (to accept zsh-autosuggestions)
bindkey -M viins '^P' end-of-line

# ================================ 
# Colors
# ================================ 

autoload -Uz colors && colors

# Sample
# fg: for c in {000..255}; do echo -n "\e[38;5;${c}m $c" ; [ $(($c%16)) -eq 15  ] && echo;done; echo 
# bg: for c in {000..255}; do echo -n "\e[30;48;5;${c}m $c\e[0m" ; [ $(($c%16)) -eq 15   ] && echo;done; echo

if type -p dircolors >/dev/null ; then
    eval $(dircolors ~/.dir_colors)
fi

[[ $OS_NAME == Windows ]] && {
  # Solarized
  source "$GOPATH/src/github.com/mavnn/mintty-colors-solarized/sol.light"
}

# ================================ 
# Suggestion
# ================================ 

# zsh-autosuggestions
[[ -f $(brew --prefix)/share/zsh-autosuggestions/zsh-autosuggestions.zsh ]] && {
  source $(brew --prefix)/share/zsh-autosuggestions/zsh-autosuggestions.zsh
}

# ================================ 
# Completion
# ================================ 

autoload -Uz compinit # && compinit <<DONT run 'compinit' because it's called by zplug>>

zstyle ':compinstall' filename '~/.zshrc'
zstyle ':completion:*' auto-description 'specify: %d'
zstyle ':completion:*' completer _expand _complete _correct _approximate
zstyle ':completion:*' format 'Completing %d'
zstyle ':completion:*' group-name ''
zstyle ':completion:*' menu select=2
type dircolors >/dev/null  && {
  eval "$(dircolors -b)"
  zstyle ':completion:*:default' list-colors ${(s.:.)LS_COLORS}
}
zstyle ':completion:*' list-colors ''
zstyle ':completion:*' list-prompt %SAt %p: Hit TAB for more, or the character to insert%s
zstyle ':completion:*' matcher-list '' 'm:{a-z}={A-Z}' 'm:{a-zA-Z}={A-Za-z}' 'r:|[._-]=* r:|=* l:|=*'
zstyle ':completion:*' menu select=long
zstyle ':completion:*' select-prompt %SScrolling active: current selection at %p%s
zstyle ':completion:*' use-compctl false
zstyle ':completion:*' verbose true

zstyle ':completion:*:*:kill:*:processes' list-colors '=(#b) #([0-9]#)*=0=01;31'
zstyle ':completion:*:kill:*' command 'ps -u $USER -o pid,%cpu,tty,cputime,cmd'

zstyle ":completion:*:commands" rehash 1

# History
setopt share_history
HISTSIZE=1000
SAVEHIST=1000
HISTFILE=~/.zsh_history

# Disable zsh builtin commands 
disable r # r: replay last command

# ================================ 
# Prompt
# ================================ 

# prompt theme
#autoload -Uz promptinit
#promptinit
#prompt adam1

PROMPT_EMOJI=$(
  zoo=(
    "🐁" "🐈" "🐕️" "🐇" "🦔" 
    "🐄" "🐖" "🦌" "🐎" "🎠" "🦄" 
    "🐅" "🐆" "🦒" "🐘" "🦣" 
    "🦎" "🐊" "🐢" "🐍" 
    "🪿" "🦆" "🐦" "🐤" "🐧" "🦅" "🦚" "🦤" 
    "🐬" "🐳" "🦭" "🐠" "🐡" "🪼" "🐙" "🦑" "🦀" 
    "🦖" "🦕" "🐉" 
  )
  i=$((RANDOM % ${#zoo[@]}))
  echo "${zoo[i]}"
)

function print-badge {
  local text="$1"
  local fgcolor=$2
  local bgcolor=$3

  local c_round_l='\ue0b6' # nf-ple-left_half_circle_thick
  local c_round_r='\ue0b4' # nf-ple-right_half_circle_thick

  local t1="%F{$bgcolor}$c_round_l%f"
  local t2="%F{$fgcolor}%K{$bgcolor}$text%f%k"
  local t3="%F{$bgcolor}$c_round_r%f"
  echo "${t1}${t2}${t3}"
}

function get-git-info {
  ! type git >/dev/null && return
  ! git rev-parse --is-inside-work-tree >/dev/null 2>/dev/null && return

  local branch_name=$(git rev-parse --abbrev-ref HEAD 2> /dev/null)
  local branch_status

  local st=$(git status 2> /dev/null)

  if [[ -n $(echo "$st" | grep "^nothing to") ]]; then
    branch_status="clean"
  elif [[ -n $(echo "$st" | grep "^Untracked files") ]]; then
    branch_status="has_untracked"
  elif [[ -n $(echo "$st" | grep "^Changes not staged for commit") ]]; then
    branch_status="has_not_staged"
  elif [[ -n $(echo "$st" | grep "^Changes to be committed") ]]; then
    branch_status="staged"
  elif [[ -n $(echo "$st" | grep "^rebase in progress") ]]; then
    branch_status="rebase"
  else
    branch_status=""
  fi

  echo -n "$branch_name $branch_status"
}

function print-git-badge {
  local arr=( $(get-git-info) )
  local git_branch=${arr[1]}
  local git_status=${arr[2]}

  if [[ "$git_branch" == '' ]]; then
    return
  fi

  local t_icon='\ue725'    # nf-dev-git_branch
  local t_branch="$git_branch"
  local t_status=$(
    case "$git_status" in
      clean)          echo "" ;;
      has_untracked)  echo "|?" ;;
      has_not_staged) echo "|+" ;;
      has_staged)     echo "|!" ;;
      *) echo "" ;
    esac
  )

  local fgcolor=000 # black
  local bgcolor=248 # lightgrey

  echo "$(print-badge "${t_icon} ${t_branch}${t_status}" $fgcolor $bgcolor)"
}

function print-prompt {
  #local exitcode=$?
  #local t_color
  #if [[ $exitcode == 0 ]]; then
  #  t_color=003
  #else
  #  t_color=202
  #fi
  #echo "${PROMPT_EMOJI} %F{$t_color}>%f " 
  echo "${PROMPT_EMOJI} > "
}

function print-rprompt {
  local exitcode=$?
  local exitcode_icon='\uf06a' # nf-fa-exclamation_circle
  local exitcode_badge=$(
    if [[ $exitcode != 0 ]]; then
      print-badge "$exitcode_icon $exitcode" 255 202 
    fi 
  )

  echo "${exitcode_badge}$(print-git-badge)"
}

setopt prompt_subst
PROMPT='$(print-prompt)'
RPROMPT='$(print-rprompt)'
#PROMPT2=
#SPROMPT=

# ================================ 
# Zsh Hook Functions
# https://zsh.sourceforge.io/Doc/Release/Functions.html#Hook-Functions
# ================================ 

autoload -Uz add-zsh-hook

add-zsh-hook preexec _zshhook_preexec
add-zsh-hook precmd  _zshhook_precmd

chpwd() {
  # iTerm2 tab name
  #echo -ne "\033]0;$(pwd | rev | awk -F \/ '{print "/"$1"/"$2}'| rev)\007"

  local gitproj="$(git rev-parse --show-toplevel 2>/dev/null | xargs -I {} basename {})"
  local tname=""
  if [ -n "$gitproj" ]; then
    tname="$gitproj"
  else
    tname="${PWD##*/}" 
  fi
  echo -ne "\033]1;$tname\007"
}

_zshhook_preexec() {
  local cmd="$(echo $2 | awk '{print $1}')"
  local ignore_cmds=(vim nvim git tig)
  if (( ${ignore_cmds[(I)$cmd]} )); then
    :
  else
    EXEC_START_TIME=$(date +%s)
  fi
}

_zshhook_precmd() {
  if [ -n "$EXEC_START_TIME" ]; then
    local startTime=$EXEC_START_TIME
    local endTime=$(date +%s)
    local delta=$(( $endTime - startTime ))
    if (( $delta > 3 )); then
      [[ "$OS_NAME" == MacOS ]] && {
        find "$HOME/Music/Sounds/" -name '*.mp3' | shuf -n1 | xargs -I{} afplay {}
      }
    fi

    unset EXEC_START_TIME
  fi
}

# ================================ 
# Alias
# ================================ 

alias l='ls --color=auto'
alias ll='ls -alF --color=auto'
alias l1='ls -a1 --color=auto'

alias d='cd "./$(ls -d1 */ | fzf)"'
alias mkcd='mkdir -p "$1" && cd "$1"'

alias h='history'

alias grep="grep --color=auto"

alias t='tmux'
alias v='nvim'

# ghq
alias ghqq='{ p=$(ghq list | fzf | xargs -I_ echo "$(ghq root)/_"); [[ -n "$p" ]] && cd $p && pwd; }'

alias yt-mp4='yt-dlp -f "bestvideo[ext=mp4]+bestaudio[ext=m4a]/best[ext=mp4]/best"' 
alias yt-mp3='yt-dlp -x --audio-format mp3'

# For MacOS
[[ "$OS_NAME" == MacOS ]] && {
  if type brew >/dev/null; then
    # GNU tools
    brew list coreutils >/dev/null 2>&1 && {
      PATH="$(brew --prefix coreutils)/libexec/gnubin:${PATH}"
      MANPATH="$(brew --prefix coreutils)/libexec/gnuman:${MANPATH}"
    }
    brew list grep >/dev/null 2>&1 && {
      PATH="$(brew --prefix grep)/libexec/gnubin:$PATH"
      MANPATH="$(brew --prefix grep)/libexec/gnuman:$MANPATH"
    }
  fi

  alias lsusb='system_profiler SPUSBDataType'

  alias p='pbpaste'
}

# For Windows
[[ $OS_NAME == Windows ]] && {
  alias m="mintty.exe --daemon"
  alias s=cygstart

  alias desktop="cd $(cygpath --desktop); pwd"
  alias home="cd $(cygpath --home)/$USER; pwd"
  
  # kill windows process
  # ("ps -W" lists windows processes.)
  alias wkill='taskkill /F /pid $@'
  
  # sudo
  if [[ -n "$PS1" ]]; then
      cygsudo() {
          local executable=$(which "${1:-cmd}")
          shift
          /usr/bin/cygstart --action=runas "$executable" "$@"
      }
  
      if [[ -x "/usr/bin/cygstart" ]]; then
          alias sudo=cygsudo
      fi
  fi
}  

# ================================ 
# User Command
# ================================ 

export PATH=:"~/bin:$PATH"

export PAGER=less
export LESS='-iNMRj.5'

export EDITOR=nvim
export GIT_EDITOR=nvim

function pj {
  # プロジェクトの取得
  local p=$(ghq list | fzf | xargs -I_ echo "$(ghq root)/_");
  [ -n "$p" ] || return

  local session_name=$(basename "$p" | tr '.' '_')

  # Rex 上では tmux を使わず、Rex のタブ・ペインで開く
  if [ -n "$REX_BLOCK" ] && type rex >/dev/null 2>&1; then
    _pj_rex "$p" "$session_name"
  else
    _pj_tmux "$p" "$session_name"
  fi
}

# _pj_tmux <dir> <name>
# tmux の <name> セッション (上下 2 分割) にアタッチする. なければ作成する
function _pj_tmux {
  local p="$1" name="$2"
  local t="=$name"  # -t は前方一致するため完全一致を指定 (decosuke → decosuke-config の誤爆防止)

  if ! tmux has-session -t "$t" 2>/dev/null; then
    tmux new-session -d -s "$name" -c "$p"
    tmux split-window -v -p 50 -c "$p" -t "$t:"

    tmux select-pane -t "$t:.0"  # 上ペイン(0)を選択
    tmux send-keys -t "$t:.0" "pwd" C-m
  fi

  tmux attach-session -t "$t"
}

# _pj_rex <dir> <name>
# 現在の Rex セッションに <name> のタブ (上下 2 分割) を開く. 既にあればそのタブに移動する
function _pj_rex {
  local p="$1" name="$2" window created block

  window=$(rex window ls --json | jq -r --arg n "$name" 'first(.windows[] | select(.label == $n) | .window_id) // empty') || return
  if [ -n "$window" ]; then
    rex window focus "$window"
    return
  fi

  created=$(rex window new "$name" -c "$p" --json) || return
  block=$(jq -r '.block_ids[0]' <<<"$created")
  rex split -b "$block" --split=below --ratio 50 -c "$p" --focus=false >/dev/null || return
  rex send -b "$block" 'pwd' && rex send-key -b "$block" enter
}

function wanip {
  dig -4 @resolver1.opendns.com myip.opendns.com A +short
}

# fenc <from> <to> <filepath>
fenc() {
  if ! type vim > /dev/null; then
    echo "Vim is our help and shield."
    exit 1;
  fi

  local from="$1"
  local to="$2"
  local filepath="$3"
  : ${from:?} ${to:?} ${filepath:?}

  vim -c ":e ++enc=${from}" -c "set fenc=${to}" -c ":wq" "$filepath"
}

# ff <file-format>
ff() {
  if ! type vim > /dev/null; then
    echo "Vim is our help and shield."
    exit 1;
  fi

  local format="$1"
  local filepath="$2"
  : ${format:?} ${filepath:?}

  vim -c ":set ff=${format}" -c ":wq" "$filepath"
}

# ================================ 
# tmux
# ================================ 

if [ -z "$TMUX" ]; then
  if [[ 0 < $(tmux ls 2>/dev/null | wc -l) ]]; then
    echo '----------------------------------------------------------------'
    echo 'tmux sessions:'
    tmux ls
    echo '----------------------------------------------------------------'
  fi
fi

# ================================ 
# Apps
# ================================ 

export PATH="$HOME/.local/bin:$PATH"

[ -f ~/.fzf.zsh ] && source ~/.fzf.zsh

# wezterm
() {
  export PATH="/Applications/WezTerm.app/Contents/MacOS:$PATH"
}

# mise (https://github.com/jdx/mise)
() {
  eval "$(mise activate zsh)"
  export PATH="$HOME/.local/share/mise/shims:$PATH"
}

# golang
() {
  export GOROOT=/usr/local/go
  export GOPATH=$HOME/go
  export PATH=$GOROOT/bin:$PATH
  export PATH=$GOPATH/bin:$PATH
  
  ## syndbg/goenv
  export GOENV_ROOT="$HOME/go/src/github.com/syndbg/goenv"
  export PATH="$GOENV_ROOT/bin:$PATH"
  [[ -d "$GOENV_ROOT" ]] && {
    eval "$(goenv init -)"
  }
}

# Python
() {
  # pyenv/pyenv
  export PYENV_ROOT="$HOME/go/github.com/pyenv/pyenv"
  export PATH="$PYENV_ROOT/bin:$PATH"
  [[ -d "$PYENV_ROOT" ]] && {
    eval "$(pyenv init -)"
  }
}

# Ruby
() {
  # rbenv
  if which rbenv >/dev/null; then eval "$(rbenv init -)"; fi

  # 3rd party sources (@3.2.0+)
  # https://www.ruby-lang.org/en/news/2022/12/25/ruby-3-2-0-released/#no-longer-bundle-3rd-party-sources
  [[ $OS_NAME == 'MacOS' ]] && {
    export RUBY_CONFIGURE_OPTS="--with-libyaml-dir=$(brew --prefix libyaml)"
  }
}

# Java
() {
  # jenv (http://www.jenv.be/)
  export PATH="$HOME/.jenv/bin:$PATH"
  [[ -d "$HOME/.jenv/bin" ]] && {
    eval "$(jenv init -)"
  }
}

# Node.js
() {
  # nodebrew (https://github.com/hokaccha/nodebrew)
  export PATH="$HOME/.nodebrew/current/bin:$PATH"
}

# Android
() {
  [[ $OS_NAME == 'MacOS' ]] && {
    export PATH="$HOME/Library/Android/sdk/platform-tools:$PATH"
    export PATH="$HOME/Library/Android/sdk/emulator:$PATH"
  }

  # Android CLI
  type android &>/dev/null && {
    source <(android completion zsh)
  } 

  alias pull-apk="adb shell pm list package -f | fzf | grep -oP '(?<=package:).*\.apk' | xargs -I{} adb pull {}"

  # MobileCli
  type mobilecli &>/dev/null && {
    source <(mobilecli completion zsh)
  }
}

adb-device-select() {
  local list=$(adb devices -l | tail -n+2) 
  local cnt=$(echo "$list" | wc -l)
  
  local d
  if (( cnt == 0 )); then
    d=""
  elif (( cnt == 1 )); then
    d="$(echo $list)"
  else
    d="$(echo $list | fzf )"
  fi

  echo $d | grep -oP '^[^ \t]+'
}

adbtcp() {
  ip=$(adb shell "ip addr | grep inet | grep -oE '[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}\.[0-9]{1,3}'" | fzf)
  if [ -z "$ip" ]; then
    echo 'No IP seleceted'
    return 1;
  fi

  adb tcpip 5555

  echo -n "PRESS ENTER after unplug USB:"
  read foo

  adb connect $ip:5555
}

adbshot() {
  adb shell screencap -p /sdcard/screen.png
  adb pull /sdcard/screen.png
  adb shell rm /sdcard/screen.png
  mv screen.png $1
}

# Flutter
() {
  # fvm
  export PATH="$HOME/fvm/bin:$PATH"
  export PATH="$HOME/fvm/default/bin:$PATH"

  # flutter global tools
  export PATH="$HOME/.pub-cache/bin:$PATH"

  # Dart completion
  [[ -f $HOME/.dart-cli-completion/zsh-config.zsh ]] && . $HOME/.dart-cli-completion/zsh-config.zsh || true
}

# .Net
() {
  export DOTNET_ROOT="/usr/local/opt/dotnet/libexec"
}

# ================================ 
# Services
# ================================ 

# cloudflare
(){
  export PATH="$HOME/.bun/bin:$PATH"
}

# gcloud
(){
  [[ $OS_NAME == MacOS ]] && {
    local p=/opt/homebrew/share/google-cloud-sdk/bin
    [[ -d $p ]] && {
      export PATH=$p:"$PATH"
    }
  }
}

