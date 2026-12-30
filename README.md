# Bartosz Lenar's dotfiles

macOS config for **zsh** (+ spaceship prompt), **kitty**, **yazi**, **micro**, **bat**, **VS Code**, **Claude Code** and **Codex**, all on Catppuccin Mocha, plus **git settings** (aliases, push).

`install.zsh` copies the files to where each tool expects them, and adds the git settings to your global git config. The longer git aliases are scripts in `git/scripts/`, copied to `~/.config/git/scripts/`. It works per file (per setting for git), is safe to re-run, and has a dry-run mode. It runs on macOS only.

```text
dotfiles/
├── install.zsh
├── bat/                  config, themes/CatppuccinMocha.tmTheme
├── claude/               settings.json (merged into yours), keybindings.json, themes/
├── codex/                config.toml
├── git/                  .gitconfig (each setting is merged into your global config), scripts/ (the longer aliases), tests/
├── kitty/                kitty.conf
├── micro/                settings.json, colorschemes/catppuccin-mocha.micro
├── scripts/              clone-with-key
├── spaceship/            .spaceshiprc.zsh
├── visual-studio-code/   settings.json (merged into yours), extensions.txt
├── yazi/                 yazi.toml, keymap.toml, theme.toml, init.lua, package.toml (plugins, fetched by `ya pkg install`), plugins/last-commit.yazi (custom)
└── zsh/                  .zshenv, .zshrc, catppuccin_mocha-zsh-syntax-highlighting.zsh
```

---

## New Mac: quick start

### 1. Install the tools

```zsh
# the console tools
brew install micro bat yazi spaceship zsh-autosuggestions zsh-syntax-highlighting

# the apps
brew install --cask kitty visual-studio-code

# yazi's optional helpers: previews (video, pdf, svg, images, archives, media metadata), search, jumping
# (install.zsh needs jq too, to merge the Claude Code and VS Code settings into existing ones)
brew install ffmpeg sevenzip jq poppler fd ripgrep fzf zoxide resvg imagemagick media-info

# kitty, VS Code and the icons in yazi and spaceship use JetBrains Mono Nerd Font
brew install --cask font-jetbrains-mono-nerd-font
# or for all macOS accounts (may ask for an admin password):
# brew install --cask --fontdir=/Library/Fonts font-jetbrains-mono-nerd-font
```

### 2. Get the dotfiles and install them

```zsh
git clone <your-repo-url> ~/dotfiles
cd ~/dotfiles
./install.zsh -h     # everything about the script, full instructions and examples

./install.zsh -n     # preview: lists what would happen to every file

./install.zsh        # copy everything that's missing
```

The script also:
- runs `ya pkg install` if it copied any yazi files, then renames `plugins/clipboard.yazi` to `plugins/xyenon-clipboard.yazi`: yazi has a built-in `clipboard` plugin and warns when a custom one uses that name. So after a `ya pkg install` or `ya pkg upgrade` of your own, run `./install.zsh -p yazi`
- runs `bat cache --build` if it copied any bat files
- installs the VS Code extensions from `visual-studio-code/extensions.txt` that are missing, whenever the vscode section runs

To run just these steps, without copying anything: `./install.zsh -p` (add `yazi`, `bat` or `vscode` to pick).

### 3. Post install

A few things are left to do by hand.

1. Toogle kitty with ⌥⌘` (option+command+backtick, the ~ key):
- in the Shortcuts app (macos built-in app), create a shortcut named "Open kitty" with one action: Open App, set to kitty
- open its details (info button), click "Add Keyboard Shortcut" and press ⌥⌘`
(hiding kitty with the ⌥⌘` combination is configured in kitty.conf)

2. Restart your terminal to load the new config. 

## Shell

- ↑ / ↓ search the history for commands that begin with what you have typed
- `y` opens yazi, and moves the shell to the folder you quit in
- `claudehere` lists only the Claude Code background agents started under the current folder

## Yazi

- **Header**: folder path, git branch and status; on the right background jobs and the number of files, selected, and copied or cut
- **Status line**: mode, size, name (and link target), last commit of the hovered file; on the right what is unusual about the view (hidden files shown, a filter, another sort), file type, permissions and position
- **Previews**: images, video and audio are centered, with their metadata underneath (needs `media-info`)
- **Clipboard**: `y` and `x` also put the files on the system clipboard, `Ctrl+P` pastes files from it

## Git shortcuts

| Command | What it does |
| --- | --- |
| `git aliases` | lists all the aliases |
| `git s` | short status with the branch |
| `git lg` | log as a graph, one line per commit |
| `git ac -m <message>` | stages everything and commits it |
| `git amend [-m <message>] [--reset-author]` | stages everything and adds it to the last commit, keeps its message without `-m` |
| `git undo [n]` | undoes the last commit (or the last `n`), keeps the changes unstaged |

## Git branches and worktrees

| Command | What it does |
| --- | --- |
| `git brls` | lists branches: mixed, local only, remote only |
| `git brclean` | deletes the local-only branches |
| `git wtls` | lists worktrees with date and state, tickets below their root |
| `git wtland <source>` | squashes `<source>` into the current branch as one commit, then drops it like `wtdrop` |
| `git wtdrop <source>` | deletes a worktree, its branch and the ticket worktrees merged into it |
| `git wtclean` | deletes every worktree whose work has landed |

The ones that delete show a plan and ask once. `-n` only shows the plan, `-y` does not ask, `-f` also deletes uncommitted changes and locked worktrees. `wtland` takes the commit message with `-m`, or opens your editor; with `-y` it needs `-m`. `-h` has the details (`git brls -h` and so on).

After changing a script, or the `ac` or `amend` alias, run `git/tests/run.sh`.

---

## License

This project is licensed under the [MIT License](LICENSE).

These shared personal dotfiles and scripts are provided as-is with no guarantees or warranty of any kind.
