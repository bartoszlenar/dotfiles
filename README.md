# Bartosz Lenar's dotfiles

macOS config for **zsh** (+ spaceship prompt), **kitty**, **yazi**, **micro**, **bat**, **VS Code**, **Claude Code** and **Codex**, all on Catppuccin Mocha, plus **git settings** (aliases, push).

`install.zsh` copies the files to where each tool expects them, and adds the git settings to your global git config. It works per file (per setting for git), is safe to re-run, and has a dry-run mode. It runs on macOS only.

```text
dotfiles/
├── install.zsh
├── bat/                  config, themes/CatppuccinMocha.tmTheme
├── claude/               settings.json (merged into yours), keybindings.json, themes/
├── codex/                config.toml
├── git/                  .gitconfig (each setting is merged into your global config)
├── kitty/                kitty.conf
├── micro/                settings.json, colorschemes/catppuccin-mocha.micro
├── scripts/              clone-with-key
├── spaceship/            .spaceshiprc.zsh
├── visual-studio-code/   settings.json, extensions.txt
├── yazi/                 yazi.toml, keymap.toml, theme.toml, init.lua, package.toml, plugins/
└── zsh/                  .zshenv, .zshrc, catppuccin_mocha-zsh-syntax-highlighting.zsh
```

---

## New Mac: quick start

### 1. Install the tools

```zsh
# the tools these dotfiles configure (zsh ships with macOS)
brew install micro bat yazi spaceship zsh-syntax-highlighting
brew install --cask kitty visual-studio-code

# yazi's optional helpers: previews (video, pdf, svg, images, archives), search, jumping
brew install ffmpeg sevenzip jq poppler fd ripgrep fzf zoxide resvg imagemagick

# icons in yazi and spaceship need a Nerd Font
brew install --cask font-symbols-only-nerd-font
# or global for all macos accounts:
# brew install --cask --fontdir=/Library/Fonts font-symbols-only-nerd-font
```

### 2. Get the dotfiles and install them

```zsh
git clone <your-repo-url> ~/dotfiles
cd ~/dotfiles
./install.zsh -h     # everything about the script
./install.zsh -n     # preview: lists what would happen to every file
./install.zsh        # copy everything that's missing
```

Type `./install.zsh -h` for full instructions and examples.

### 3. After the install: plugins and caches

```zsh
cd ~/dotfiles

# yazi: fetch the plugins/flavors pinned in package.toml
# (plugins vendored in yazi/plugins/ are already in place)
ya pkg install

# bat: load the Catppuccin theme (install.zsh does this when it copies it)
bat cache --build

# VS Code extensions, if you keep a list
[[ -f visual-studio-code/extensions.txt ]] &&
  xargs -n1 code --install-extension < visual-studio-code/extensions.txt

# start a fresh shell so the new .zshrc and spaceship prompt load
exec zsh
```

Quit and reopen kitty (⌘Q) to pick up `kitty.conf`.

## License

This project is licensed under the [MIT License](LICENSE).

These shared personal dotfiles and scripts are provided as-is with no guarantees or warranty of any kind.
