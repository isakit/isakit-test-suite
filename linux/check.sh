#!/bin/sh
# Checks that the lines of a file occur in the standard input in order, each
# as a part of a line, and prints the first that does not. Fails when the file
# has no lines.
#
# Usage: linux/check.sh EXPECTED

exec awk -v expected="$1" '
  BEGIN {
    i = n = 0
    while ((getline line < expected) > 0)
      want[n++] = line
  }
  i < n && index($0, want[i]) { ++i }
  END {
    if (n == 0) {
      print "no expected lines in " expected
      exit 1
    }
    if (i < n) {
      print "missing from the output: " want[i]
      exit 1
    }
    print n " of " n " lines found"
  }'
