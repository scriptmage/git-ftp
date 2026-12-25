#!/usr/bin/env bash
#
# Runs the tests against a private FTP server on 127.0.0.1.
#
# Usage: run-local.sh [test name ...]
#
# Everything lives in one temporary directory: the server root, $HOME and the
# Git configuration. The tests can not reach the settings of the user.
# Every test runs in its own process and is stopped after TEST_TIMEOUT seconds.
# TEST_JOBS tests run at the same time, each with its own repository.

tests_dir="$(cd "$(dirname "$0")" && pwd)"
limit="${TEST_TIMEOUT:-60}"

if [ $# -eq 0 ]; then
	mapfile -t tests < <(sed -n 's/^\(test_[A-Za-z0-9_]*\)().*/\1/p' "$tests_dir/git-ftp-test.sh")
	set -- "${tests[@]}"
fi
[ $# -gt 0 ] || { echo "No tests found" >&2; exit 1; }
for name in "$@"; do
	# shunit2 reports success for an unknown test
	grep -q "^$name()" "$tests_dir/git-ftp-test.sh" || { echo "Unknown test: $name" >&2; exit 1; }
done

work="$(mktemp -d -t git-ftp-local-XXXXXX)" || exit 1
mkdir "$work/root" "$work/root/pub" "$work/home" "$work/tmp" || exit 1

python3 "$tests_dir/ftpserver.py" "$work/root" "$work/port" "$work/commands.log" &
server=$!

stop_server() {
	kill "$server" 2> /dev/null
	wait "$server" 2> /dev/null
	if kill -0 "$server" 2> /dev/null; then
		echo "FTP server $server is still running" >&2
	else
		echo "FTP server stopped"
	fi
	rm -rf "$work"
}
trap stop_server EXIT
trap 'exit 130' INT TERM

for _ in {1..50}; do
	[ -f "$work/port" ] && break
	sleep 0.1
done
[ -f "$work/port" ] || { echo "FTP server did not start" >&2; exit 1; }

unset "${!GIT_CONFIG_@}" http_proxy https_proxy ftp_proxy all_proxy HTTPS_PROXY FTP_PROXY ALL_PROXY
export HOME="$work/home"
export TMPDIR="$work/tmp"
export GIT_CONFIG_GLOBAL="$work/home/.gitconfig"
export GIT_CONFIG_NOSYSTEM=1
git config --global user.name "Test"
git config --global user.email "test@example.com"
git config --global init.defaultBranch master
git config --global protocol.file.allow always

# A numeric address, because lftp retries a failing name lookup for days
export GIT_FTP_HOST=127.0.0.1
export GIT_FTP_PORT=":$(cat "$work/port")"
export GIT_FTP_ROOT=pub
export GIT_FTP_USER=test
export GIT_FTP_PASSWD=secret
export GIT_FTP_SERVER_LOG="$work/commands.log"

run_test() {
	local name="$1" out status result
	out="$(TEST_CASES="$name" timeout -k 5 "$limit" "$tests_dir/git-ftp-test.sh" 2>&1 < /dev/null)"
	status=$?
	if [ $status -eq 0 ] && [[ $out == *"Ran 1 test"* ]]; then
		touch "$work/passed/$name"
		echo "ok      $name"
		return
	fi
	result="FAILED "
	if [ $status -eq 124 ] || [ $status -eq 137 ]; then
		result="TIMEOUT"
	fi
	printf '%s %s\n%s\n' "$result" "$name" "${out//$'\n'/$'\n'        }"
}
export -f run_test
export work tests_dir limit

mkdir "$work/passed"
printf '%s\n' "$@" | xargs -P "${TEST_JOBS:-4}" -I '{}' bash -c 'run_test "$1"' _ '{}'

# Counting the passed tests also catches tests that never ran
passed="$(find "$work/passed" -type f | wc -l)"
echo "$# tests, $passed passed"
[ "$passed" -eq $# ]
