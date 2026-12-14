#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
team="${CLOUDKIT_TEAM_ID:-9G57J2JMF7}"
container="${CLOUDKIT_CONTAINER_ID:-iCloud.com.ezgz.where}"
schema="$root/cloudkit/schema.ckdb"

usage() {
    echo "Usage: $0 {validate|import|export} [development|production] [export-file]" >&2
    echo "validate/import target development only; export requires an output file." >&2
    exit 2
}

[[ $# -ge 1 && $# -le 3 ]] || usage
command="$1"
environment="${2:-development}"
[[ "$environment" == development || "$environment" == production ]] || usage
common=(--team-id "$team" --container-id "$container" --environment "$environment")

case "$command" in
    validate|import)
        [[ $# -le 2 && "$environment" == development ]] || usage
        if [[ "$command" == validate ]]; then
            xcrun cktool validate-schema "${common[@]}" --file "$schema"
        else
            xcrun cktool validate-schema "${common[@]}" --file "$schema"
            xcrun cktool import-schema "${common[@]}" --file "$schema"
        fi
        ;;
    export)
        [[ $# -eq 3 ]] || usage
        xcrun cktool export-schema "${common[@]}" --output-file "$3"
        ;;
    *) usage ;;
esac
