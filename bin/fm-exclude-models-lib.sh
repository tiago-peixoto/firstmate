#!/usr/bin/env bash
# fm-exclude-models-lib.sh - the home-local model exclusion list,
# config/exclude-models, sourced by bin/fm-dispatch-resolve.sh, bin/fm-spawn.sh,
# and bin/fm-control.sh.
#
# docs/configuration.md "Model exclusions" owns the file format and operator
# contract.

# fm_exclude_models_line <config-dir> <model>: print the line number that lists
# <model>, or nothing when the file is absent, <model> is empty, or no line
# lists it. Non-zero with the reason on stderr when the file is not a readable
# regular file, so a broken list is never read as an empty one.
fm_exclude_models_line() {
  local file=$1/exclude-models model=$2 line n=0
  [ -e "$file" ] || [ -L "$file" ] || return 0
  if [ ! -f "$file" ] || [ ! -r "$file" ]; then
    echo "error: $file must be a readable regular file" >&2
    return 1
  fi
  [ -n "$model" ] || return 0
  while IFS= read -r line || [ -n "$line" ]; do
    n=$((n + 1))
    line=${line#"${line%%[![:space:]]*}"}
    line=${line%"${line##*[![:space:]]}"}
    [ "$line" != "$model" ] || { printf '%s\n' "$n"; return 0; }
  done <"$file" || {
    echo "error: cannot read $file" >&2
    return 1
  }
}

# fm_exclude_models_check <config-dir> <model>: succeed when this home may
# launch <model>; otherwise refuse on stderr naming the file and line.
fm_exclude_models_check() {
  local n
  n=$(fm_exclude_models_line "$1" "$2") || return 1
  [ -z "$n" ] || {
    echo "error: model '$2' is excluded on this home by $1/exclude-models line $n; launch another approved model" >&2
    return 1
  }
}
