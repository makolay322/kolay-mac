# The app: product | bundle name | bundle id | release tag prefix
PRODUCT=KolayMac
NAME="Kolay Mac"
ID=io.github.makolay322.kolaymac
PREFIX=mac
# The separate apps it replaces (their settings folders stay).
OLD_APPS="Kolay Display|Kolay Mouse|Kolay Snap|Kolay EQ|Kolay EQ for Mac"

# Quits the separate apps and moves them out of the way.
remove_old_apps() {
    IFS='|'
    for old in $OLD_APPS; do
        if [ -d "$HOME/Applications/$old.app" ]; then
            osascript -e "if application \"$old\" is running then tell application \"$old\" to quit" 2>/dev/null || true
            mv "$HOME/Applications/$old.app" "$(mktemp -d)/"
        fi
    done
    unset IFS
}
