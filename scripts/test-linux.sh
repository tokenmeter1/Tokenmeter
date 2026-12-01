#!/bin/sh
# The checks in Tests/ on Linux: builds the service's files (the ones Package.swift lists) together with Tests/,
# which stand in for the service's entry point, and runs them. scripts/test.sh does the same on a Mac with every
# file of App/. SQLite and zlib are compiled once and kept in the scratch folder.
#
#   scripts/test-linux.sh [scratch folder, .build/tests unless given]
set -eu
project_dir=$(cd "$(dirname "$0")/.." && pwd)
cd "$project_dir"
scratch=${1:-.build/tests}
mkdir -p "$scratch/CSQLite" "$scratch/CZlib" "$scratch/zlib"
scratch=$(cd "$scratch" && pwd)

sources=""
for file in $(grep -o '"\(App\|Linux\)/[A-Za-z0-9_+]*\.swift"' Package.swift | tr -d '"' | sort -u); do
    if [ "$file" = Linux/Service.swift ]; then
        # The service's own entry point makes way for the checks'.
        sed 's/^@main$//' "$file" > "$scratch/Service.swift"
        sources="$sources $scratch/Service.swift"
    else
        sources="$sources $file"
    fi
done

# The two C libraries, as Package.swift builds them, once per version of their source.
stamp=$(cat ThirdParty/CSQLite/README.md ThirdParty/CZlib/README.md Package.swift | cksum | tr ' ' '-')
if [ ! -f "$scratch/built-$stamp" ]; then
    rm -f "$scratch"/built-* "$scratch"/zlib/*.o
    clang -c -O1 -w -DSQLITE_THREADSAFE=1 -DSQLITE_OMIT_LOAD_EXTENSION -DSQLITE_DQS=0 -DSQLITE_DEFAULT_MEMSTATUS=0 -DSQLITE_OMIT_DEPRECATED \
        -DSQLITE_OMIT_SHARED_CACHE -DSQLITE_ENABLE_DBSTAT_VTAB -I ThirdParty/CSQLite/include ThirdParty/CSQLite/sqlite3.c -o "$scratch/sqlite3.o"
    for name in adler32 crc32 deflate trees zutil inflate inftrees inffast; do
        clang -c -O1 -w -DHAVE_UNISTD_H -I ThirdParty/CZlib/include "ThirdParty/CZlib/$name.c" -o "$scratch/zlib/$name.o"
    done
    : > "$scratch/built-$stamp"
fi
printf 'module CSQLite {\n  header "%s/ThirdParty/CSQLite/include/sqlite3.h"\n  export *\n}\n' "$project_dir" > "$scratch/CSQLite/module.modulemap"
printf 'module CZlib {\n  header "%s/ThirdParty/CZlib/include/zlib.h"\n  export *\n}\n' "$project_dir" > "$scratch/CZlib/module.modulemap"

# shellcheck disable=SC2086
swiftc -swift-version 5 -parse-as-library -Onone -D TESTING -D TOKENMETER_SERVICE -suppress-warnings \
    -I "$scratch/CSQLite" -I "$scratch/CZlib" $sources Tests/*.swift "$scratch/sqlite3.o" "$scratch"/zlib/*.o -o "$scratch/TokenmeterTests"
"$scratch/TokenmeterTests"
