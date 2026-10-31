# The luacheck 421/431 question that CI asks and no local tool answers: is this name declared
# twice? A declaration can hide in a comma list, so the head of the local statement is split on
# commas rather than grepped for the name next to the word local. A duplicate across two functions
# is not a warning, so pairs are printed with their line numbers and judged by eye.
#
#   awk -f Tools/duplocal.awk UI/Editor.lua
/local[ \t]+[A-Za-z_]/ {
	line = $0
	sub(/^[ \t]*local[ \t]+/, "", line)
	eq = index(line, "=")
	if (eq > 0) { line = substr(line, 1, eq - 1) }
	count = split(line, names, ",")
	for (i = 1; i <= count; i++) {
		gsub(/[^A-Za-z0-9_]/, "", names[i])
		if (names[i] ~ /^[A-Za-z_][A-Za-z0-9_]*$/ && names[i] != "_") {
			declared[names[i]]++
			lines[names[i]] = lines[names[i]] " " NR
		}
	}
}
END {
	for (name in declared) {
		if (declared[name] > 1) {
			print "twice: " name lines[name]
		}
	}
}
