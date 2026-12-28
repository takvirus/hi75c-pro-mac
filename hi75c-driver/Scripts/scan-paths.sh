# Looks for the paths of the machine a build was made on: the folder of the sources, and with it the
# login name of its owner. Swift leaves them in the symbol table of every executable, and an image was
# once published with them. Sourced by make-app.sh and make-dmg.sh; not a command of its own.
#
# Every file is read raw. `strings -a` does not show the symbol table, and a grep that skips binaries
# does not look at all: both said "none" of an executable that held 174.

# scan_paths <file or folder> <folder of the sources>
# Sets scan_files (how many files were read) and scan_found (one line for each hit: the file and what
# is in it, never the text itself). A file that cannot be read counts as a hit.
scan_paths() {
    local root="$1" file i status
    local whats=("the folder of the sources" "/Users/" "the home folder" "the login name")
    local needles=("$2" "/Users/" "$HOME" "$(id -un)")
    scan_files=0
    scan_found=""
    while IFS= read -r -d '' file; do
        scan_files=$((scan_files + 1))
        for i in 0 1 2 3; do
            status=0
            LC_ALL=C /usr/bin/grep -a -q -F -e "${needles[$i]}" -- "$file" || status=$?
            case $status in
                0) scan_found+="  ${file#"$root"/}: ${whats[$i]}"$'\n' ;;
                1) ;;
                *) scan_found+="  ${file#"$root"/}: could not be read"$'\n' ;;
            esac
        done
    done < <(find "$root" -type f -print0)
}

# require_no_paths <folder> <folder of the sources>: stops at any hit, and at a folder with no files.
require_no_paths() {
    scan_paths "$1" "$2"
    [[ -z "$scan_found" ]] || fail "paths of this machine are in what is given away:"$'\n'"$scan_found"
    [[ $scan_files -gt 0 && $scan_files -eq $(find "$1" -type f | wc -l) ]] || fail "the scan for paths read $scan_files files, not all of $1"
}

# require_scan_sees <file that holds the path> <folder of the sources>: the positive control.
require_scan_sees() {
    scan_paths "$1" "$2"
    [[ "$scan_found" == *": the folder of the sources"* ]] || fail "the scan for paths is blind: it does not find the folder of the sources in $(basename "$1"), where it must be"
}
