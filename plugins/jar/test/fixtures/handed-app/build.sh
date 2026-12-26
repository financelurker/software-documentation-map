#!/bin/sh
# SPDX-FileCopyrightText: 2026 financelurker
# SPDX-License-Identifier: AGPL-3.0-only
#
# Builds handed-app.jar, a small plain JAR whose methods hand objects of
# its classes to code of the JDK, which calls them back: as an argument
# (a named class, an anonymous class, this), by a method that the class
# inherits from the JDK, and through an interface of the JDK. One class
# keeps lambdas in its fields and calls them later, one keeps them in
# objects of the JDK, one runs code by its name (reflection, a service, a
# proxy, a management bean), and one makes Java call methods by itself
# (`"" + order`), one gives lambdas to objects of the
# JDK that run them later, and one overrides methods that the JDK calls.
#
#   ./build.sh          rebuild handed-app.jar
#   ./build.sh --check  rebuild into a temporary folder and compare bytes
#
# Needs JDK 21 (javac, jar). The output is reproducible: fixed entry dates,
# sorted entries, and a manifest without tool versions.
set -eu

cd "$(dirname "$0")"
DATE=2026-01-01T00:00:00Z
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

sources() { find "$1" -name '*.java' | LC_ALL=C sort; }

JAVAC="javac --release 17 -encoding UTF-8 -g:source,lines,vars -implicit:none"

mkdir -p "$WORK/classes"
# shellcheck disable=SC2046
$JAVAC -d "$WORK/classes" $(sources src)
cp -R src/META-INF "$WORK/classes/META-INF"

(cd "$WORK/classes" && find . -type f | sed 's|^\./||' | LC_ALL=C sort) > "$WORK/list"
args=""
while IFS= read -r f; do args="$args -C $WORK/classes $f"; done < "$WORK/list"
printf 'Manifest-Version: 1.0\nCreated-By: SDM test fixture\n\n' > "$WORK/app.mf"
# shellcheck disable=SC2086
jar --create --file "$WORK/handed-app.jar" --manifest "$WORK/app.mf" --date "$DATE" $args

if [ "${1:-}" = "--check" ]; then
  if cmp -s "$WORK/handed-app.jar" handed-app.jar; then
    echo "handed-app.jar is reproducible"
  else
    echo "handed-app.jar differs from a fresh build" >&2
    exit 1
  fi
else
  cp "$WORK/handed-app.jar" handed-app.jar
  echo "built handed-app.jar"
fi
