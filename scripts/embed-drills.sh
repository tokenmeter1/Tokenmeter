#!/bin/bash
# Writes App/DrillSources.swift from the drill packs in Drills/<id>/ (Drills/make.py writes them), so the service and
# the Mac app carry Gizmo's incident drills without a folder beside the program. Run it after changing a pack; the
# build check fails when the written file differs from the packs.
set -euo pipefail
cd "$(dirname "$0")/.."
out=App/DrillSources.swift
names=(drill.json room-history.jsonl requests.jsonl agent-replies.jsonl)
{
    echo "// Made by scripts/embed-drills.sh from Drills/. Don't edit: change Drills/make.py, run it, then the script."
    echo
    echo "/// The drill packs: for each drill, its files by name, as Drills/<id>/ holds them."
    echo "enum DrillSources {"
    echo "    static let packs: [String: [String: String]] = ["
    for folder in Drills/*/; do
        id=$(basename "$folder")
        echo "        \"$id\": ["
        for name in "${names[@]}"; do
            path="$folder$name"
            [ -f "$path" ] || continue
            if grep -q '"""##' "$path"; then echo "$path holds \"\"\"##, which ends a Swift raw string" >&2; exit 1; fi
            echo "            \"$name\": ##\"\"\""
            cat "$path"
            echo "\"\"\"##,"
        done
        echo "        ],"
    done
    echo "    ]"
    echo "}"
} > "$out"
