# ai-layout.zsh — thin sourced wrapper: put the `ai-layout` script on PATH.
#
# Source this from your shell profile:
#   source ~/Tools/ai-layout/ai-layout.zsh
#
# Or skip it entirely and symlink the script somewhere already on PATH:
#   ln -sf ~/Tools/ai-layout/ai-layout /usr/local/bin/ai-layout

_ail_dir="${${(%):-%N}:A:h}"
if (( ! ${path[(I)$_ail_dir]} )); then
  path+=("$_ail_dir")
fi
unset _ail_dir
