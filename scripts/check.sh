#!/bin/sh
# Runs before a merge what the build workflow runs, on your own machine: GitHub's runners are not needed. It
# works in a container (Docker or Podman), so it needs no Swift here, uses none of this machine's ports and
# doesn't touch a Tokenmeter that runs here. The first run builds the container's image (a few minutes), and the
# service is built into a volume named tokenmeter-check-build, so later runs compile only what changed.
#
#   scripts/check.sh                  everything below but the slow extras
#   scripts/check.sh --quick          syntax, embedded files, the checks in Tests/, the build and four service tests
#   scripts/check.sh --all            also the idle budget (wants a quiet machine) and the KDE app's drills and Gizmo
#   scripts/check.sh --only wire,mesh only the service tests named (the build still runs)
#   scripts/check.sh --list           the names --only takes
#
# What it runs, in order:
#   syntax    every Swift file is parsed, the Mac-only ones too (they can't be compiled off a Mac)
#   embedded  the files written from others (agent reporters, web dashboard, drills) match their sources
#   agents    the agent hook, plugin and setup scripts' own tests
#   tests     the checks in Tests/ (scripts/test-linux.sh)
#   build     the service as a release ships it (swift build -c release --static-swift-stdlib)
#   service   each script in Linux/tests against that build
#   kde       the KDE app's pages stand still when nothing changes (Linux/tests/idle-frames.sh)
#
# Not run here: compiling the Mac app (build-library-app.sh --fast on a Mac), the Flatpak, the Android app, the
# browser walks through the web dashboard (they need Playwright) and Linux/tests/updates.sh (two versions).
#
# The result is printed and kept in .build-check/report.txt, ready to paste into a pull request.
# CHECK_BASE names another Swift image to build on (a mirror), CHECK_ENGINE the container program.
set -eu
project_dir=$(cd "$(dirname "$0")/.." && pwd)
cd "$project_dir"

# The service tests, in the workflow's order. `machines` reads a service this script starts for it.
service_tests="gpu machines mesh viewer phone-alerts alerts alert-channels alerts-remote targets-remote targets spend drills gizmo-guide tools mcp-proxy wait history-line history-store storage wire stream workload share bench other-engine models otlp desktops"
quick_tests="wire storage history-store mesh"
extra_tests="idle-budget drill-screens gizmo-screens"

mode=usual
only=
inside=false
while [ $# -gt 0 ]; do
    case "$1" in
        --quick) mode=quick ;;
        --all) mode=all ;;
        --only) shift; only=$(echo "${1:-}" | tr ',' ' ') ;;
        --only=*) only=$(echo "${1#--only=}" | tr ',' ' ') ;;
        --list) echo "$service_tests $extra_tests" | tr ' ' '\n'; exit 0 ;;
        --inside) inside=true ;;
        -h|--help) sed -n '2,26p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "scripts/check.sh doesn't know $1. Try --help." >&2; exit 2 ;;
    esac
    shift
done
for name in $only; do
    echo " $service_tests $extra_tests " | grep -q " $name " || { echo "There is no service test named $name. scripts/check.sh --list names them." >&2; exit 2; }
done

if ! $inside; then
    engine=${CHECK_ENGINE:-}
    if [ -z "$engine" ]; then
        for candidate in docker podman; do
            if command -v "$candidate" >/dev/null 2>&1; then engine=$candidate; break; fi
        done
    fi
    [ -n "$engine" ] || { echo "scripts/check.sh runs in a container and found neither docker nor podman. Install one, or name yours with CHECK_ENGINE." >&2; exit 2; }
    # The image is named after its recipe, so a changed recipe builds a new one.
    image="tokenmeter-check:$(cat scripts/check.Dockerfile | cksum | cut -d' ' -f1)"
    if ! "$engine" image inspect "$image" >/dev/null 2>&1; then
        echo "Building the image the checks run in ($image), once…"
        "$engine" build -q -t "$image" ${CHECK_BASE:+--build-arg "BASE=$CHECK_BASE"} -f scripts/check.Dockerfile scripts >/dev/null \
            || { echo "The image couldn't be built. If Docker Hub refuses, name a mirror: CHECK_BASE=mirror.gcr.io/library/swift:6.2-noble scripts/check.sh" >&2; exit 2; }
    fi
    set -- --inside
    [ "$mode" = usual ] || set -- "$@" "--$mode"
    [ -z "$only" ] || set -- "$@" --only "$(echo "$only" | tr ' ' ',')"
    exec "$engine" run --rm -v "$project_dir:/src" -v tokenmeter-check-build:/build -w /src "$image" sh scripts/check.sh "$@"
fi

# From here on: inside the container.
scratch=.build-check
mkdir -p "$scratch/logs"
report="$scratch/report.txt"
built_in=/build
program="$built_in/release/tokenmeter"
: > "$report.lines"
failed=0
started=$(date +%s)

# step <name> <command…>: runs it with its output kept in a log, and notes how it went and how long it took.
step() {
    name=$1
    shift
    log="$scratch/logs/$name.log"
    from=$(date +%s)
    printf '%-22s ' "$name"
    if "$@" >"$log" 2>&1; then
        took=$(( $(date +%s) - from ))
        said=$(grep -v '^[[:space:]]*$' "$log" | tail -1 | cut -c1-110)
        echo "passed  ${took}s"
        printf 'passed  %-18s %4ss  %s\n' "$name" "$took" "$said" >> "$report.lines"
    else
        took=$(( $(date +%s) - from ))
        echo "FAILED  ${took}s  (see $log)"
        grep -v '^[[:space:]]*$' "$log" | tail -6 | sed 's/^/    /'
        said=$(grep 'FAILED\|error:' "$log" | head -1 | cut -c1-110)
        [ -n "$said" ] || said=$(grep -v '^[[:space:]]*$' "$log" | grep -v '^[0-9]* .* compared with' | tail -1 | cut -c1-110)
        printf 'FAILED  %-18s %4ss  %s\n' "$name" "$took" "$said" >> "$report.lines"
        failed=$((failed + 1))
    fi
}

syntax() {
    bad=0
    for file in App/*.swift Linux/*.swift Tests/*.swift; do
        if ! swiftc -frontend -parse "$file" 2>"$scratch/parse.err"; then
            bad=$((bad + 1))
            grep 'error' "$scratch/parse.err" | head -5
        fi
    done
    echo "$(ls App/*.swift Linux/*.swift Tests/*.swift | wc -l) Swift files parsed, $bad with errors."
    [ "$bad" -eq 0 ]
}

# The written files are made again in a copy and compared, so the working tree is left as it is.
embedded() {
    rm -rf "$scratch/embed"
    mkdir -p "$scratch/embed"
    tar -cf - --exclude .git --exclude '.build*' --exclude dist --exclude build . | tar -xf - -C "$scratch/embed"
    (cd "$scratch/embed" && scripts/embed-agents.sh >/dev/null && scripts/embed-web.sh >/dev/null && scripts/embed-drills.sh >/dev/null)
    stale=0
    for file in App/AgentReporterSources.swift App/ServiceInstallerSources.swift Linux/WebSources.swift App/DrillSources.swift; do
        if ! cmp -s "$file" "$scratch/embed/$file"; then
            echo "$file is not what its sources make it: run the embed script and commit the result."
            stale=$((stale + 1))
        fi
    done
    rm -rf "$scratch/embed"
    echo "4 embedded files compared with their sources, $stale differ."
    [ "$stale" -eq 0 ]
}

agents() {
    python3 agents/hooks/test_tokenmeter_hook.py && python3 agents/hermes/test_hermes_plugin.py && python3 agents/test_setup.py
}

# The package manager keeps its notes and the built program in a volume of the container program's, outside this
# folder: with them inside the source folder (anywhere but .build) it builds once and then refuses every later build
# with "unknown build description". A build that fails is a failed step even when an earlier run's program is there.
build() {
    if swift build -c release --static-swift-stdlib --scratch-path "$built_in" >"$scratch/logs/swift-build.log" 2>&1; then
        grep -E 'Build complete' "$scratch/logs/swift-build.log" | tail -1
        test -x "$program"
        return
    fi
    grep -E 'error' "$scratch/logs/swift-build.log" | head -20
    return 1
}

# `machines` asks a service on port 7733 that watches a server: both are started for it here, in a home of their own.
machines() {
    home=$(mktemp -d)
    python3 Linux/tests/fake_llama.py 8080 >/dev/null 2>&1 &
    llama=$!
    env HOME="$home" XDG_DATA_HOME="$home/share" XDG_CONFIG_HOME="$home/config" "$program" serve --port 7733 >"$home/log" 2>&1 &
    service=$!
    for _ in $(seq 1 40); do curl -sf -m 2 localhost:7733/monitor 2>/dev/null | grep -q '"place"' && break; sleep 0.5; done
    result=0
    sh Linux/tests/machines.sh "$program" || result=1
    kill $service $llama 2>/dev/null || true
    wait $service $llama 2>/dev/null || true
    rm -rf "$home"
    return $result
}

service_test() {
    case "$1" in
        machines) machines ;;
        idle-budget) pkill -f 'Linux/tests/fake_' 2>/dev/null || true; sleep 2; sh Linux/tests/idle-budget.sh "$program" ;;
        gizmo-screens) sh Linux/tests/gizmo-screens.sh ;;
        *) sh "Linux/tests/$1.sh" "$program" ;;
    esac
}

echo "Tokenmeter $(sed -n 's/.*releaseVersion = "\(.*\)".*/\1/p' App/StatusJSON.swift), checks ($mode${only:+, only $only})"
if [ -z "$only" ]; then
    step syntax syntax
    step embedded embedded
    step agents agents
    step tests sh scripts/test-linux.sh "$scratch/tests"
fi
built=$failed
step build build
if [ "$failed" -eq "$built" ] && [ -x "$program" ]; then
    if [ -n "$only" ]; then
        chosen=$only
    elif [ "$mode" = quick ]; then
        chosen=$quick_tests
    elif [ "$mode" = all ]; then
        chosen="$service_tests $extra_tests"
    else
        chosen=$service_tests
    fi
    for name in $chosen; do step "$name" service_test "$name"; done
    if [ -z "$only" ] && [ "$mode" != quick ]; then step kde sh Linux/tests/idle-frames.sh; fi
else
    echo "The build failed, so the service tests were not run."
fi

total=$(wc -l < "$report.lines")
took=$(( $(date +%s) - started ))
{
    echo "scripts/check.sh${only:+ --only $(echo "$only" | tr ' ' ',')}$([ "$mode" = usual ] || echo " --$mode"): $((total - failed)) of $total passed in $((took / 60)) min $((took % 60)) s (Tokenmeter $(sed -n 's/.*releaseVersion = "\(.*\)".*/\1/p' App/StatusJSON.swift), $(uname -m))"
    cat "$report.lines"
} > "$report"
rm -f "$report.lines"
echo
cat "$report"
echo
echo "Kept in $report; each step's output is in $scratch/logs/."
[ "$failed" -eq 0 ]
