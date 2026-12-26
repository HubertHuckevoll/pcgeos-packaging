#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CONFIG_FILE="${PACK_ENSEMBLE_CONFIG:-$SCRIPT_DIR/pack-ensemble.conf}"

if [[ ! -f "$CONFIG_FILE" ]]; then
    printf 'Error: Required config file not found: %s\n' "$CONFIG_FILE" >&2
    exit 1
fi

# shellcheck source=pack-ensemble.conf
source "$CONFIG_FILE"

BUILD_VARIANTS=()

ENSEMBLE_DIR_NAME="ENSEMBLE"
TEMPLATE_DIR_NAME="templ"
APP_TEMPLATE_DIR="/app/templ"
DOWNLOAD_DIR_NAME="downloads"
EXTRACT_DIR_NAME="extracted"
GEOS_EXTRACT_DIR_NAME="geos"
BASEBOX_EXTRACT_DIR_NAME="basebox"
GEOS_ZIP_FILE_NAME="geos.zip"
BASEBOX_ZIP_FILE_NAME="basebox.zip"
REGULAR_OUTPUT_DIR_NAME="english"
GERMAN_OUTPUT_DIR_NAME="german"
OUTPUT_ARCHIVE_PREFIX="ens"
OUTPUT_ARCHIVE_SUFFIX=".zip"

REQUIRED_VARIANTS=(
    "regular|$GEOS_ZIP_URL|$OUTPUT_DIR/$REGULAR_OUTPUT_DIR_NAME|$ENSEMBLE_PACKAGE_VERSION|e"
)

OPTIONAL_VARIANTS=(
    "german|$GEOS_GERMAN_ZIP_URL|$OUTPUT_DIR/$GERMAN_OUTPUT_DIR_NAME|$ENSEMBLE_PACKAGE_VERSION|d"
)

DOWNLOADER=""
TEMPLATE_DIR_RESOLVED=""
TMP_WORK_ROOT=""
TMP_ROOT=""
GEOS_ZIP_PATH=""
BASEBOX_ZIP_PATH=""
GEOS_EXTRACT_DIR=""
BASEBOX_EXTRACT_DIR=""
STAGED_ENSEMBLE_DIR=""
OUTPUT_ZIP_PATH=""
OUTPUT_NAME=""
VARIANT_OUTPUT_DIR=""
BUILT_ARCHIVES=()

progress() {
    printf '[pack-ensemble] %s\n' "$1"
}

cleanup() {
    progress 'cleanup'
    if [[ -n "$TMP_WORK_ROOT" && -d "$TMP_WORK_ROOT" ]]; then
        rm -rf "$TMP_WORK_ROOT"
    elif [[ -n "$TMP_ROOT" && -d "$TMP_ROOT" ]]; then
        rm -rf "$TMP_ROOT"
    fi
}

die() {
    progress 'die'
    printf 'Error: %s\n' "$1" >&2
    exit 1
}

require_cmd() {
    progress "require_cmd: $1"
    local cmd="$1"
    command -v "$cmd" >/dev/null 2>&1 || die "Required command not found: $cmd"
}

select_downloader() {
    progress 'select_downloader'
    if command -v curl >/dev/null 2>&1; then
        DOWNLOADER="curl"
        return
    fi

    if command -v wget >/dev/null 2>&1; then
        DOWNLOADER="wget"
        return
    fi

    die 'Need either curl or wget for downloads.'
}

check_required_tools() {
    progress 'check_required_tools'
    local cmd
    for cmd in unzip zip awk; do
        require_cmd "$cmd"
    done
    select_downloader
}

resolve_template_dir() {
    progress 'resolve_template_dir'
    local candidate
    local -a candidates=()

    if [[ -n "${TEMPLATE_DIR:-}" ]]; then
        candidates+=("$TEMPLATE_DIR")
    fi

    candidates+=(
        "$SCRIPT_DIR/$TEMPLATE_DIR_NAME"
        "$SCRIPT_DIR/../$TEMPLATE_DIR_NAME"
        "$PWD/$TEMPLATE_DIR_NAME"
        "$APP_TEMPLATE_DIR"
    )

    for candidate in "${candidates[@]}"; do
        if [[ -f "$candidate/basebox.conf" && -f "$candidate/ensemble.sh" &&
              -f "$candidate/ensemble.cmd" ]]; then
            TEMPLATE_DIR_RESOLVED="$candidate"
            return
        fi
    done
    die "Missing root launchers or basebox.conf."
}

init_work_root() {
    if [[ -z "$TMP_WORK_ROOT" ]]; then
        TMP_WORK_ROOT="$(mktemp -d)"
        trap cleanup EXIT
    fi
}

init_basebox_workspace() {
    progress 'init_basebox_workspace'

    init_work_root

    BASEBOX_ZIP_PATH="$TMP_WORK_ROOT/shared/$DOWNLOAD_DIR_NAME/$BASEBOX_ZIP_FILE_NAME"
    BASEBOX_EXTRACT_DIR="$TMP_WORK_ROOT/shared/$EXTRACT_DIR_NAME/$BASEBOX_EXTRACT_DIR_NAME"

    rm -rf "$TMP_WORK_ROOT/shared"
    mkdir -p \
        "$(dirname "$BASEBOX_ZIP_PATH")" \
        "$BASEBOX_EXTRACT_DIR"
}

init_variant_workspace() {
    progress "init_variant_workspace: $1"
    local variant_key="$1"

    init_work_root

    TMP_ROOT="$TMP_WORK_ROOT/$variant_key"
    rm -rf "$TMP_ROOT"

    GEOS_ZIP_PATH="$TMP_ROOT/$DOWNLOAD_DIR_NAME/$GEOS_ZIP_FILE_NAME"
    GEOS_EXTRACT_DIR="$TMP_ROOT/$EXTRACT_DIR_NAME/$GEOS_EXTRACT_DIR_NAME"
    STAGED_ENSEMBLE_DIR=""

    mkdir -p \
        "$(dirname "$GEOS_ZIP_PATH")" \
        "$GEOS_EXTRACT_DIR"
}

download_file() {
    progress "download_file: $1"
    local url="$1"
    local destination="$2"

    if [[ "$DOWNLOADER" == "curl" ]]; then
        curl -fL \
            --retry 5 \
            --connect-timeout 20 \
            --speed-limit 1024 \
            --speed-time 60 \
            --progress-bar \
            -o "$destination" \
            "$url"
    else
        wget \
            --tries=3 \
            --timeout=20 \
            --read-timeout=60 \
            --progress=bar:force:noscroll \
            -O "$destination" \
            "$url"
    fi
}

# Validate member names before extraction. A component owns exactly one
# version directory and its setup scripts. The DOS archive supplies ENSEMBLE.BAT.
extract_component() {
    local archive=$1 dest=$2 component=$3 language=${4:-} version file
    local -a required
    # Info-ZIP can extract more ZIP features than the updater. Keep the
    # shared format and ordinary-file checks separate from storage limits.
    unzip -Z -v "$archive" | LC_ALL=C awk '
        /^Central directory entry #[0-9]+:/ {directory=0}
        /^  ENSEMBLE\// {directory=($0 ~ /\/$/)}
        /32-bit CRC value \(hex\):/ && directory && $NF != "00000000" {bad=1}
        /uncompressed size:/ && directory && $(NF-1)+0 {bad=1}
        /minimum software version required to extract:/ && $NF+0 >= 4.5 {bad=1}
        /compression method:/ && $0 !~ /: +(none \(stored\)|deflated)$/ {bad=1}
        /file security status:/ && $0 !~ /: +not encrypted$/ {bad=1}
        /disk number on which file begins:/ && $NF != 1 {bad=1}
        /central directory contains [0-9]+ entries/ && $(NF-1)+0 > 65535 {bad=1}
        /Unix file attributes \(/ && $NF !~ /^[-d?]/ {bad=1}
        /MS-DOS file attributes \(/ {
            hex=tolower($0); sub(/^.*\(/, "", hex); sub(/ hex.*$/, "", hex)
            if (substr(hex,length(hex),1) ~ /[89a-f]/ ||
                (length(hex)>2 && substr(hex,length(hex)-2,1) ~ /[4567c-f]/)) bad=1
        }
        END {exit bad}' || die "Unsupported $component ZIP format or file type."
    unzip -Z -l "$archive" | LC_ALL=C awk -v part="$component" '
        NF >= 10 && $2 ~ /^[0-9]+\.[0-9]+$/ {
            type=substr($1,1,1); directory=($10 ~ /\/$/)
            if ((type=="d" && !directory) || (type=="-" && directory)) bad=1
            if ((part == "FREEGEOS" && ($10 == "ENSEMBLE/ENSEMBLE.BAT" ||
                 $10 == "ENSEMBLE/FREEGEOS/SETUP.BAT")) ||
                (part == "BASEBOX" && ($10 == "ENSEMBLE/BASEBOX/setup.sh" ||
                 $10 == "ENSEMBLE/BASEBOX/setup.cmd"))) {
                if (!$4 || $4+0 > 65535) bad=1
            }
        }
        END {exit bad}' || die "Invalid $component entry type or setup size."
    version=$(unzip -Z1 "$archive" | LC_ALL=C awk -F/ -v part="$component" '
        function target(path, directory, key) {
            key=toupper(path)
            if ((key in names && names[key] != path) ||
                (directory && key in files) || (!directory && (key in dirs || files[key]++))) exit 1
            names[key]=path
            if (directory) dirs[key]=1
        }
        {
            if ($1 != "ENSEMBLE" || /[^A-Za-z0-9_@.\/-]/ || /\/\// || /\/\./ || /\.(\/|$)/) exit 1
            directory=($0 ~ /\/$/); count=NF-directory
            if (count-1>12) exit 1
            path=""
            for (i=1; i<=count; i++) {
                if (toupper($i) ~ /^(CON|PRN|NUL|AUX|COM[0-9]|LPT[0-9])(\.|$)/) exit 1
                name=$i
                if (length(name)>32) {
                    if (part != "BASEBOX" || i != 8 || count != 8 ||
                        $4 !~ /^(binl64|binmac|binnt64|binrpi64)$/ ||
                        $5 != "resources" || $6 != "shaders" || $7 != "_internal" ||
                        name != "checkerboard-dedither-linearize.glsl") exit 1
                    name="checkerboard-dedithe~DEBD17.glsl"
                }
                path=path (i>1 ? "/" : "") name
                target(path, i<count || directory)
            }
            if (seen[toupper(path)]++) exit 1
        }
        $0 == "ENSEMBLE/" || $0 == "ENSEMBLE/" part "/" {next}
        part == "FREEGEOS" && /^ENSEMBLE\/ENSEMBLE\.BAT$/ {next}
        part == "FREEGEOS" && $0 == "ENSEMBLE/FREEGEOS/SETUP.BAT" {next}
        part == "BASEBOX" && ($0 == "ENSEMBLE/BASEBOX/setup.sh" ||
                               $0 == "ENSEMBLE/BASEBOX/setup.cmd") {next}
        $2 != part || NF < 4 || $3 !~ /^[A-Za-z0-9][A-Za-z0-9_.-]*$/ ||
        length($3) > 32 {exit 1}
        part == "FREEGEOS" {
            n=split($3, a, ".")
            if ($3 != toupper($3) || n>2 || length(a[1])>8 || length(a[2])>3) exit 1
        }
        version != "" && "x" version != "x" $3 {exit 1}
        {version=$3}
        END {if (!length(version)) exit 1; print version}
    ') || die "Invalid or ambiguous $component ZIP layout."
    unzip -q "$archive" -d "$dest"
    local setup
    if [[ $component == FREEGEOS ]]; then
        required=(SETUP.BAT)
    else
        required=(setup.sh setup.cmd)
    fi
    for setup in "${required[@]}"; do
        [[ -s "$dest/ENSEMBLE/$component/$setup" &&
           -f "$dest/ENSEMBLE/$component/$setup" ]] || die "Missing $component/$setup."
    done
    local tree="$dest/ENSEMBLE/$component/$version"
    if [[ $component == FREEGEOS ]]; then
        [[ -s "$dest/ENSEMBLE/ENSEMBLE.BAT" &&
           ! -e "$tree/SETUP/ACTIVATE/ENSEMBLE.BAT" ]] ||
            die "Invalid DOS startup files."
        # Keep this NC payload list equal to GSetup and EnsUpd requirements.
        required=(GSETUP.EXE GSETUP.BAT GINST.BAT GACT.BAT BOOT/NET.INI BOOT/GFS.IMG
                  BOOT/SYSTEM/GEOS.GEO BOOT/SYSTEM/HOSTIF.GEO
                  BOOT/SYSTEM/FS/NTFAT.GEO BOOT/SYSTEM/FS/MS4.GEO
                  BOOT/SYSTEM/FS/MSLF.GEO BOOT/SYSTEM/FS/DRI.GEO
                  BOOT/SYSTEM/FS/CDROM.GEO BOOT/SYSTEM/FS/MSNET.GEO
                  BOOT/SYSTEM/FS/OS2.GEO BOOT/SYSTEM/FS/MEGAFILE.GEO
                  BOOT/SYSTEM/FS/HOSTFS.GEO
                  SETUP/ACTIVATE/LOADER.EXE SETUP/ACTIVATE/VERSION.TXT)
        LC_ALL=C awk -v tag="$version" -v language="$language" '
            function trim(s) {sub(/^[ \t\r]+/, "", s); sub(/[ \t\r]+$/, "", s); return s}
            {
                # Match the updater line buffer, not its read-block position.
                if (length($0)>4095 || index($0, sprintf("%c", 0))) exit 1
                line=trim($0)
                if (substr(line,1,1)=="[") {systemSection=(tolower(line)=="[system]"); next}
                if (!systemSection) next
                equal=index(line,"="); if (!equal) next
                key=tolower(trim(substr(line,1,equal-1))); value=trim(substr(line,equal+1))
                if (key=="versiontag" || key=="languagetag" || key=="platform") {
                    if (seen[key]++) exit 1
                    expected=(key=="versiontag" ? tag : (key=="languagetag" ? language : "pm32"))
                    if ("x" value != "x" expected) exit 1
                }
            }
            END {if (!seen["versiontag"] || !seen["languagetag"] || !seen["platform"]) exit 1}
        ' "$tree/BOOT/NET.INI" || die "Wrong PC/GEOS system metadata."
    else
        required=(binl64/basebox binmac/basebox binnt64/basebox.exe binrpi64/basebox
                  ensemble-run.sh ensemble-run.cmd ensemble-linux-deps.sh basebox.launch.templ.conf)
    fi
    for file in "${required[@]}"; do
        [[ -f "$tree/$file" && -s "$tree/$file" ]] || die "Missing $component/$version/$file."
    done
}

prepare_output_paths() {
    progress "prepare_output_paths: $1"
    local variant_output_dir="$1"
    local package_version="$2"
    local language_suffix="$3"

    VARIANT_OUTPUT_DIR="$variant_output_dir"
    STAGED_ENSEMBLE_DIR="$VARIANT_OUTPUT_DIR/$ENSEMBLE_DIR_NAME"
    OUTPUT_NAME="$OUTPUT_ARCHIVE_PREFIX${package_version}${language_suffix}$OUTPUT_ARCHIVE_SUFFIX"
    OUTPUT_ZIP_PATH="$VARIANT_OUTPUT_DIR/$OUTPUT_NAME"
}

stage_ensemble_tree() {
    progress 'stage_ensemble_tree'
    mkdir -p "$VARIANT_OUTPUT_DIR"
    rm -rf "$STAGED_ENSEMBLE_DIR"
    rm -f "$OUTPUT_ZIP_PATH"

    mv "$GEOS_EXTRACT_DIR/ENSEMBLE" "$STAGED_ENSEMBLE_DIR"
    cp -a "$BASEBOX_EXTRACT_DIR/ENSEMBLE/BASEBOX" "$STAGED_ENSEMBLE_DIR/"
    cp "$TEMPLATE_DIR_RESOLVED/"{ensemble.sh,ensemble.cmd,basebox.conf} "$STAGED_ENSEMBLE_DIR/"
    chmod +x "$STAGED_ENSEMBLE_DIR/ensemble.sh"
}

resolve_build_variants() {
    progress 'resolve_build_variants'

    BUILD_VARIANTS=("${REQUIRED_VARIANTS[@]}")

    case "${BUILD_OPTIONAL_VARIANTS,,}" in
        yes|true|1)
            BUILD_VARIANTS+=("${OPTIONAL_VARIANTS[@]}")
            ;;
        no|false|0)
            ;;
        *)
            die "Invalid BUILD_OPTIONAL_VARIANTS '$BUILD_OPTIONAL_VARIANTS' (expected: yes/no/true/false/1/0)"
            ;;
    esac
}

cleanup_staged_ensemble_tree() {
    progress 'cleanup_staged_ensemble_tree'
    case "${DELETE_STAGED_ENSEMBLE_DIRS,,}" in
        yes|true|1)
            rm -rf "$STAGED_ENSEMBLE_DIR"
            ;;
        no|false|0)
            ;;
        *)
            die "Invalid DELETE_STAGED_ENSEMBLE_DIRS '$DELETE_STAGED_ENSEMBLE_DIRS' (expected: yes/no/true/false/1/0)"
            ;;
    esac
}

build_archive() {
    progress 'build_archive'
    (
        cd "$VARIANT_OUTPUT_DIR"
        # Publish setup entries after all version files. The DOS entry is last.
        zip -r -dc "$OUTPUT_NAME" "$ENSEMBLE_DIR_NAME" \
            -x 'ENSEMBLE/FREEGEOS/SETUP.BAT' 'ENSEMBLE/BASEBOX/setup.sh' 'ENSEMBLE/BASEBOX/setup.cmd'
        zip "$OUTPUT_NAME" ENSEMBLE/BASEBOX/setup.sh ENSEMBLE/BASEBOX/setup.cmd ENSEMBLE/FREEGEOS/SETUP.BAT
    )
}

verify_zip_layout() {
    progress 'verify_zip_layout'
    unzip -Z1 "$OUTPUT_ZIP_PATH" | awk -v root="$ENSEMBLE_DIR_NAME/" 'index($0, root) != 1 { bad=1 } END { exit bad ? 1 : 0 }' \
        || die "ZIP layout invalid; expected top-level $ENSEMBLE_DIR_NAME/."
}

print_success() {
    progress 'print_success'
    local archive_path

    for archive_path in "${BUILT_ARCHIVES[@]}"; do
        printf 'Created %s\n' "$archive_path"
    done
}

build_variant() {
    progress "build_variant: $1"
    local variant_key="$1"
    local geos_zip_url="$2"
    local variant_output_dir="$3"
    local package_version="$4"
    local language_suffix="$5"
    local language_tag=EN

    if [[ $variant_key == german ]]; then language_tag=DE; fi
    init_variant_workspace "$variant_key"
    download_file "$geos_zip_url" "$GEOS_ZIP_PATH"
    extract_component "$GEOS_ZIP_PATH" "$GEOS_EXTRACT_DIR" FREEGEOS "$language_tag"
    prepare_output_paths "$variant_output_dir" "$package_version" "$language_suffix"
    stage_ensemble_tree
    build_archive
    verify_zip_layout
    cleanup_staged_ensemble_tree
    BUILT_ARCHIVES+=("$OUTPUT_ZIP_PATH")
}

main() {
    progress 'main'
    local variant_spec
    local variant_key
    local geos_zip_url
    local variant_output_dir
    local package_version
    local language_suffix

    if [[ -z "$OUTPUT_DIR" || "$OUTPUT_DIR" == "/" ]]; then
        die "Refusing unsafe OUTPUT_DIR value: '$OUTPUT_DIR'"
    fi

    check_required_tools
    resolve_template_dir
    resolve_build_variants
    init_basebox_workspace
    download_file "$BASEBOX_ZIP_URL" "$BASEBOX_ZIP_PATH"
    extract_component "$BASEBOX_ZIP_PATH" "$BASEBOX_EXTRACT_DIR" BASEBOX

    for variant_spec in "${BUILD_VARIANTS[@]}"; do
        IFS='|' read -r variant_key geos_zip_url variant_output_dir package_version language_suffix <<< "$variant_spec"

        [[ -n "$variant_key" ]] || die "Invalid variant key in BUILD_VARIANTS entry: $variant_spec"
        [[ -n "$geos_zip_url" ]] || die "Missing GEOS URL for variant '$variant_key'"
        [[ -n "$variant_output_dir" ]] || die "Missing output directory for variant '$variant_key'"
        [[ -n "$package_version" ]] || die "Missing package version for variant '$variant_key'"
        [[ -n "$language_suffix" ]] || die "Missing language suffix for variant '$variant_key'"

        build_variant "$variant_key" "$geos_zip_url" "$variant_output_dir" "$package_version" "$language_suffix"
    done

    [[ "${#BUILT_ARCHIVES[@]}" -gt 0 ]] || die 'No archives were built.'

    print_success
}

main "$@"
