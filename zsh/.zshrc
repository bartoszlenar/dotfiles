# History
HISTFILE=${ZDOTDIR:-$HOME}/.zsh_history
HISTSIZE=100000
SAVEHIST=50000

setopt SHARE_HISTORY          # Share history between sessions
setopt HIST_IGNORE_ALL_DUPS   # Keep only the latest identical command
setopt HIST_SAVE_NO_DUPS      # Omit duplicates when saving history
setopt HIST_FIND_NO_DUPS      # Skip duplicates when searching
setopt HIST_IGNORE_SPACE      # Ignore commands starting with a space
setopt HIST_REDUCE_BLANKS     # Remove unnecessary whitespace
setopt HIST_VERIFY            # Review history expansion before execution

# Up/Down prefix-based history search
# (Widgets must be created before zsh-syntax-highlighting is sourced.)
autoload -Uz up-line-or-beginning-search down-line-or-beginning-search

zle -N up-line-or-beginning-search
zle -N down-line-or-beginning-search

bindkey '^[[A' up-line-or-beginning-search
bindkey '^[OA' up-line-or-beginning-search
bindkey '^[[B' down-line-or-beginning-search
bindkey '^[OB' down-line-or-beginning-search

# Define `y`, which runs yazi and then moves the shell to the folder you quit in.
function y() {
	local tmp cwd; tmp="$(mktemp -t "yazi-cwd.XXXXXX")"
	command yazi "$@" --cwd-file="$tmp"
	IFS= read -r -d '' cwd < "$tmp"
	[ "$cwd" != "$PWD" ] && [ -d "$cwd" ] && builtin cd -- "$cwd" || builtin true
	command rm -f -- "$tmp"
}

# Show only the Claude Code background agents started under the current folder.
# (Single quotes: $PWD must expand when the alias runs, not when it is defined.)
alias claudehere='claude agents --cwd "$PWD"'

# Load the Spaceship prompt.
source $(brew --prefix)/opt/spaceship/spaceship.zsh

# Suggest commands from history as you type.
source $(brew --prefix)/share/zsh-autosuggestions/zsh-autosuggestions.zsh

# Load the Catppuccin colors for syntax highlighting.
# (Must come before zsh-syntax-highlighting.)
source ~/.zsh/catppuccin_mocha-zsh-syntax-highlighting.zsh

# Highlight commands as you type.
# (Must stay last: it wraps every ZLE widget defined before it.)
source $(brew --prefix)/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh
