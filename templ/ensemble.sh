#!/bin/sh
set -eu
CDPATH='' cd -- "$(dirname -- "$0")"
fail() { echo "$1" >&2; exit 1; }

valid() {
    case "$1" in ''|[!A-Za-z0-9]*|*[!A-Za-z0-9._-]*|*.) return 1 ;; esac
    [ "${#1}" -le 32 ] || return 1
    case "$(printf '%s' "${1%%.*}" | tr a-z A-Z)" in
        AUX|CON|PRN|NUL|COM[0-9]|LPT[0-9]) return 1 ;;
    esac
    [ ! -L "BASEBOX/$1" ] && [ -f "BASEBOX/$1/ensemble-run.sh" ] &&
        [ ! -L "BASEBOX/$1/ensemble-run.sh" ]
}

# Read data only. A malformed or repeated selection must stop startup.
selection() {
    [ ! -L "$1" ] || return 1
    [ -e "$1" ] || return 0
    [ -f "$1" ] || return 1
    LC_ALL=C awk -v prefix="$2" '
        { sub(/\r$/, "") }
        tolower($0) ~ /^[ \t]*@?rem[ \t]+basebox/ ||
        /^# BASEBOX_VERSION=/ {
            if (index($0, prefix) != 1 || seen++ || length($0) == length(prefix)) exit 1
            print substr($0, length(prefix) + 1)
        }' "$1"
}

[ ! -L BASEBOX ] || fail 'Invalid Basebox path.'
pending=$(selection UPDATE.BAT 'rem BASEBOX=') || fail 'Invalid UPDATE.BAT directive.'
default=$pending
if [ -z "$default" ]; then
    default=$(selection BASEBOX/basebox.launch.conf '# BASEBOX_VERSION=') ||
        fail 'Invalid Basebox selection.'
fi
if [ -z "$default" ]; then
    for dir in BASEBOX/*; do
        tag=${dir##*/}
        LC_ALL=C valid "$tag" || continue
        [ -z "$default" ] || fail 'Multiple Basebox versions. Select one in BASEBOX/basebox.launch.conf.'
        default=$tag
    done
fi
LC_ALL=C valid "$default" || fail 'Invalid or missing Basebox version.'
run=${BASEBOX_BUILD:-$default}
LC_ALL=C valid "$run" || fail 'Invalid or missing BASEBOX_BUILD.'
if [ -f UPDATE.BAT ] && [ "$run" != "$default" ]; then
    fail 'Remove the BASEBOX_BUILD override to apply the pending update.'
fi
: > ensemble.log
export BASEBOX_VERSION="$default"
exec sh "BASEBOX/$run/ensemble-run.sh" "$@"
