# Oh My Zsh is part of the read-only ISO (/usr/share/oh-my-zsh); update it by rebuilding.
ZSH=/usr/share/oh-my-zsh
ZSH_CUSTOM=$HOME/.config/oh-my-zsh      # your own plugins and themes; saved to the stick
ZSH_CACHE_DIR=$HOME/.cache/oh-my-zsh    # never saved
ZSH_COMPDUMP=$ZSH_CACHE_DIR/zcompdump
mkdir -p "$ZSH_CACHE_DIR/completions"
zstyle ':omz:update' mode disabled

ZSH_THEME=robbyrussell
# sudo: Esc Esc adds sudo. extract: `x file.zip`. fzf: Ctrl+R history, Ctrl+T files. zoxide: `z folder`.
# eza: better `ls`. direnv: loads a project's .envrc.
plugins=(git sudo extract fzf zoxide eza direnv)
source $ZSH/oh-my-zsh.sh

source /usr/share/zsh/plugins/zsh-autosuggestions/zsh-autosuggestions.zsh  # right arrow accepts
source /usr/share/zsh/plugins/zsh-syntax-highlighting/zsh-syntax-highlighting.zsh  # must stay last
