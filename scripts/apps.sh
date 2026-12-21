# The Kolay Mac apps: key | product | bundle name | bundle id
APPS='display|KolayDisplay|Kolay Display|io.github.makolay322.kolaydisplay
mouse|KolayMouse|Kolay Mouse|io.github.makolay322.kolaymouse
snap|KolaySnap|Kolay Snap|io.github.makolay322.kolaysnap
eq|KolayEQ|Kolay EQ for Mac|io.github.makolay322.kolayeq'

app_field() { # app_field <key> <number>
    echo "$APPS" | awk -F'|' -v key="$1" -v n="$2" '$1 == key { print $n }'
}
app_keys() { echo "$APPS" | cut -d'|' -f1; }
