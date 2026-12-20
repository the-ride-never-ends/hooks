# Match Python imports against the edited modules and public names.
BEGIN {
    while ((getline name < names) > 0) wanted[name] = 1
    close(names)
}
FNR == 1 { line = "" }
line != "" || $1 == "from" || $1 == "import" {
    sub(/[#;].*/, "")
    line = line " " $0
    if (sub(/\\[[:space:]]*$/, "", line) || (line ~ /\(/ && line !~ /\)/)) next
    gsub(/[(),]/, " ", line)
    sub(/^[[:space:]]+/, "", line)
    count = split(line, words, /[[:space:]]+/)
    line = ""
    package = FILENAME
    sub(/^\.\//, "", package)
    sub(/^src\//, "", package)
    sub(/[^/]+$/, "", package)
    gsub(/\//, ".", package)
    base = ""
    i = 2
    if (words[1] == "from") {
        base = words[2]
        if (sub(/^\./, "", base)) {
            parent = package
            while (sub(/^\./, "", base)) sub(/[^.]+\.$/, "", parent)
            base = parent base
        }
        if (base != "" && base !~ /\.$/) base = base "."
        i = 4
    }
    owner = base
    sub(/\.$/, "", owner)
    for (; i <= count && words[i] != ""; i++) {
        item = base words[i]
        alias = words[i]
        if (words[i+1] == "as") { alias = words[i+2]; i += 2 }
        if (!(item in wanted || owner in wanted)) continue
        if (exports) print package alias
        else { printf "%s%c", FILENAME, 0; nextfile }
    }
}
