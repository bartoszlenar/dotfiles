# Load the Spaceship prompt.
source $(brew --prefix)/opt/spaceship/spaceship.zsh

# Define `y`, which runs yazi and then moves the shell to the folder you quit in.
function y() {
	local tmp cwd; tmp="$(mktemp -t "yazi-cwd.XXXXXX")"
	command yazi "$@" --cwd-file="$tmp"
	IFS= read -r -d '' cwd < "$tmp"
	[ "$cwd" != "$PWD" ] && [ -d "$cwd" ] && builtin cd -- "$cwd" || builtin true
	command rm -f -- "$tmp"
}

# Load the Catppuccin colors for syntax highlighting.
source ~/.zsh/catppuccin_mocha-zsh-syntax-highlighting.zsh

# Highlight commands as you type.
source $(brew --prefix)/share/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh

# Suggest commands from history as you type.
source $(brew --prefix)/share/zsh-autosuggestions/zsh-autosuggestions.zsh
