#!/bin/bash
# Run with Bash in the same Linux environment as pg-backup.sh.
set -euo pipefail
source "$(dirname "$0")/pg-backup.sh"
work=$(mktemp -d)
trap 'rm -rf -- "$work"' EXIT
archive="$work/test.sql.gz"
log="$work/output"
fixture="$work/dump.sql"
printf '%s\n' '-- PostgreSQL database dump' 'SELECT 1;' '-- PostgreSQL database dump complete' '--' >"$fixture"

pg_dump() {
	case "$scenario" in
		valid|corrupt|compressor-failure) cat "$fixture" ;;
		failed) return 1 ;;
		partial-failure) cat "$fixture"; return 1 ;;
		empty) return 0 ;;
		truncated) echo 'SELECT 1;' ;;
	esac
}

gzip() {
	if [[ $# == 0 && "$scenario" == corrupt ]]; then
		cat >/dev/null
		printf 'invalid gzip'
	elif [[ $# == 0 && "$scenario" == compressor-failure ]]; then
		return 1
	else
		command gzip "$@"
	fi
}

expect_failure() {
	if run_backup "$archive" >"$log" 2>&1; then
		echo "Unexpected success: $scenario" >&2; exit 1
	fi
	if grep -Fq 'Backup complete:' "$log" || compgen -G "$archive.partial.*" >/dev/null; then
		echo "False completion or leftover partial: $scenario" >&2; exit 1
	fi
}

for scenario in failed partial-failure empty truncated corrupt compressor-failure; do
	expect_failure
	[[ ! -e "$archive" ]]
done

scenario=valid
run_backup "$archive" >"$log"
grep -Fq 'Backup complete:' "$log"
gzip -dc "$archive" | cmp - "$fixture"
cp "$archive" "$work/original"
expect_failure
cmp "$archive" "$work/original"

# A failed scheduled attempt must report the failure and skip retention.
run_backup() { return 1; }
prune_backups() { touch "$work/pruned"; }
attempt_backup >"$log" 2>&1
grep -Fq 'ERROR: Backup failed:' "$log"
[[ ! -e "$work/pruned" ]]
echo "Backup regression checks passed"
