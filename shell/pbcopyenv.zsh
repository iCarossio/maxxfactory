# pbcopyenv NAME: append NAME=<secret> to ./.env (created if missing, private to you).
# The secret is never printed, so it stays out of an agent's conversation.
# Where the secret comes from (rule 2026-12-19: it must work on Linux too):
#   - the clipboard: pbpaste (macOS), wl-paste (Wayland), xclip or xsel (X11);
#   - with no clipboard command (a Linux server, an SSH session), a prompt in the
#     terminal that does not echo what you type;
#   - with neither (no clipboard and no terminal, e.g. a `!` command of an agent
#     session on a server), nothing is written: run it in a terminal instead.
# Install: echo "source $PWD/shell/pbcopyenv.zsh" >> ~/.zshrc   (run from the clone)
# In a Claude Code session: ! pbcopyenv MY_SUPER_TOKEN_NAME
# Without a clipboard: in a terminal, from the folder of the .env: pbcopyenv MY_SUPER_TOKEN_NAME

# Print the clipboard on stdout; return 3 when no clipboard command can be used.
_pbcopyenv_clipboard() {
  if (( $+commands[pbpaste] )); then
    pbpaste
  elif [[ -n "$WAYLAND_DISPLAY" ]] && (( $+commands[wl-paste] )); then
    wl-paste --no-newline
  elif [[ -n "$DISPLAY" ]] && (( $+commands[xclip] )); then
    xclip -o -selection clipboard
  elif [[ -n "$DISPLAY" ]] && (( $+commands[xsel] )); then
    xsel --clipboard --output
  else
    return 3
  fi
}

pbcopyenv() {
  if [[ $# -ne 1 || ! "$1" =~ '^[A-Za-z_][A-Za-z0-9_]*$' ]]; then
    print -u2 "usage: pbcopyenv VARIABLE_NAME"
    return 2
  fi
  local name=$1 value file=.env source=clipboard rc
  value=$(_pbcopyenv_clipboard)
  rc=$?
  if (( rc == 3 )); then
    if [[ ! -t 0 ]]; then
      print -u2 "pbcopyenv: no clipboard command here and no terminal to ask in; nothing written."
      print -u2 "pbcopyenv: run it in a terminal of this machine, from ${PWD}: pbcopyenv $name"
      return 1
    fi
    source=input
    read -rs "value?Value for $name (hidden): " || { print -u2; return 1; }
    print -u2
  elif (( rc != 0 )); then
    print -u2 "pbcopyenv: reading the clipboard failed"
    return 1
  fi
  if [[ -z "$value" ]]; then
    print -u2 "pbcopyenv: the $source is empty, not written"
    return 1
  fi
  if [[ "$value" == *$'\n'* ]]; then
    print -u2 "pbcopyenv: the $source holds several lines, not written"
    return 1
  fi
  if [[ ! -e $file ]]; then
    (umask 077; : > $file) || return 1
  elif grep -q "^${name}=" $file; then
    print -u2 "pbcopyenv: $name is already in $file, appending anyway (the last line usually wins)"
  fi
  # Start on a fresh line when the file does not end with a newline.
  [[ -s $file && -n "$(tail -c 1 $file)" ]] && print >> $file
  print -r -- "${name}=${value}" >> $file
  print "pbcopyenv: added $name to ${PWD}/$file"
}
