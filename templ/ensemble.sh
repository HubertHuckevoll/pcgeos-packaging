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

# Read the saved selection as data. Never execute configuration text.
selection() {
    [ -f BASEBOX/basebox.launch.conf ] && [ ! -L BASEBOX/basebox.launch.conf ] || return 1
    LC_ALL=C awk '
        { sub(/\r$/, "") }
        /^# BASEBOX_VERSION/ {
            if (index($0, "# BASEBOX_VERSION=") != 1 || seen++) exit 1
            print substr($0, 19)
        }
        END {if (!seen) exit 1}' BASEBOX/basebox.launch.conf
}

[ -d BASEBOX ] && [ ! -L BASEBOX ] || fail 'Invalid Basebox path.'
pending=0
# SETUP.NEW holds Basebox setup until EnsUpd publishes the DOS setup.
if [ ! -e FREEGEOS/SETUP.NEW ] && [ ! -L FREEGEOS/SETUP.NEW ]; then
    if [ -e BASEBOX/setup.sh ] || [ -L BASEBOX/setup.sh ] ||
       [ -e BASEBOX/setup.cmd ] || [ -L BASEBOX/setup.cmd ]; then
        [ -f BASEBOX/setup.sh ] && [ ! -L BASEBOX/setup.sh ] || fail 'Missing Basebox setup.sh.'
        sh BASEBOX/setup.sh || fail 'Basebox setup failed. Start Ensemble again to retry.'
        pending=1
    fi
fi
default=$(selection) || fail 'Invalid Basebox selection.'
LC_ALL=C valid "$default" || fail 'Invalid or missing Basebox version.'
if [ "$pending" = 1 ]; then
    # Keep this platform's setup until the other script is removed.
    rm -f BASEBOX/setup.cmd && rm -f BASEBOX/setup.sh || fail 'Cannot remove completed Basebox setup.'
fi
: > ensemble.log
export BASEBOX_VERSION="$default"
exec sh "BASEBOX/$BASEBOX_VERSION/ensemble-run.sh" "$@"
