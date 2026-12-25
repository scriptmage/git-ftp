#!/usr/bin/env bash
#
# Tests the progress line of the upload in a pseudo terminal.
#
# Usage: progress-test.sh [older git-ftp]
#
# With an older version, it also compares the output without a progress line
# and the time for 500 files.
#
# Starts ftpserver.py on 127.0.0.1 and works in one temporary directory with
# its own $HOME. Needs python3 and script.

here="$(cd "$(dirname "$0")" && pwd)"
new="$(dirname "$here")/git-ftp"
original="$1"

work="$(mktemp -d -t git-ftp-progress-XXXXXX)" || exit 1
mkdir "$work/root" "$work/home" "$work/tmp"
python3 "$here/ftpserver.py" "$work/root" "$work/port" "$work/commands.log" &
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
for _ in {1..50}; do [ -f "$work/port" ] && break; sleep 0.1; done
[ -f "$work/port" ] || { echo "FTP server did not start" >&2; exit 1; }

unset "${!GIT_CONFIG_@}" http_proxy https_proxy ftp_proxy all_proxy HTTPS_PROXY FTP_PROXY ALL_PROXY
export HOME="$work/home" TMPDIR="$work/tmp" GIT_CONFIG_NOSYSTEM=1 LC_ALL=C.UTF-8 TERM=xterm
export GIT_CONFIG_GLOBAL="$work/home/.gitconfig"
git config --global user.name Test
git config --global user.email test@example.com
url="ftp://127.0.0.1:$(cat "$work/port")"

failures=0
# $1 - description, $2 - expected, $3 - actual
check() {
	if [ "$2" = "$3" ]; then
		echo "ok      $1"
	else
		echo "FAILED  $1"
		printf '        expected: %q\n        actual:   %q\n' "$2" "$3"
		failures=$((failures + 1))
	fi
}

# Creates a repository and enters it. $1 - name, also used on the server
new_repo() {
	repo="$work/$1"
	git init -q "$repo"
	cd "$repo" || exit 1
}
commit() { git add -A . && git commit -q -m "$1"; }

# Runs git-ftp in a pseudo terminal. $1 - columns, $2 - script, $3... - arguments
# Sets output and status.
in_terminal() {
	local columns="$1" command
	shift
	printf -v command '%q ' "$@" -u test -p secret
	output="$(script -qec "stty cols $columns; $command" /dev/null < /dev/null)"
	status=$?
}
# Splits the output into the single states of the progress line
progress_states() { tr '\r' '\n' <<< "$output" | sed -n $'s/^\033\\[K//p'; }
last_state() { progress_states | grep '%  ' | tail -n 1; }

bash -n "$new"; check "bash -n" 0 $?

# 1. Many files
new_repo many
mkdir css js
for i in {1..250}; do
	echo "body$i {}" > "css/style$i.css"
	head -c $((i * 40)) /dev/zero | tr '\0' x > "js/$i.js"
done
commit 'many files'
in_terminal 100 "$new" init "$url/many"
check "500 files: exit code" 0 $status
check "500 files: counter reaches the end" "[##########################] 100%  500/500  1.3/1.3 MB  js/99.js" "$(last_state)"
check "500 files: one step per file" 501 "$(progress_states | grep -c '%  ')"
check "500 files: ends with a new line" 1 "$(grep -c '^Last deployment changed' <<< "$output")"
check "500 files: same content" "" "$(diff -r -x .git -x .git-ftp.log "$repo" "$work/root/many")"
check "500 files: one upload connection" 1 "$(awk '/^USER/ {n=0} /^STOR js/ || /^STOR style/ || /^STOR [0-9]/ {if (!n++) c++} END {print c}' "$work/commands.log")"
check "no password shown" 0 "$(grep -c secret <<< "$output")"

# 2. File names
new_repo names
mkdir -p 'dirő'
for name in 'árvíztűrő' 'hash#1' '100%' 'dirő/ű#1' 'with space' '50%20off' 'say "hi"' 'back\slash'; do
	echo "$name" > "$name"
done
commit names
in_terminal 100 "$new" init "$url/names"
check "special names: exit code" 0 $status
check "special names: same content" "" "$(diff -r -x .git -x .git-ftp.log "$repo" "$work/root/names")"
check "special names: counter" 1 "$(last_state | grep -c '100%  8/8')"

# 3. Empty files
new_repo empty
touch a b c d
commit 'empty files'
in_terminal 100 "$new" init "$url/empty"
check "only empty files: exit code" 0 $status
check "only empty files: percent from count" "0% 25% 50% 75% 100%" "$(progress_states | grep -oE '[0-9]+%' | tr '\n' ' ' | sed 's/ $//')"
echo content > e
commit 'one with content'
in_terminal 100 "$new" push "$url/empty"
check "push counts only its own files" 1 "$(last_state | grep -c '100%  1/1')"

# 4. Failures
new_repo failure
echo 1 > first
commit first
"$new" init -n -u test -p secret "$url/failure"
deployed="$(cat "$work/root/failure/.git-ftp.log")"
echo 2 > b
echo 3 > dropconn
echo 4 > z-denied
commit 'connection breaks'
in_terminal 100 "$new" push "$url/failure"
check "broken connection: exit code" 4 $status
check "broken connection: old commit id stays" "$deployed" "$(cat "$work/root/failure/.git-ftp.log")"
check "broken connection: only good files counted" 1 "$(last_state | grep -c ' 33%  1/3')"
check "broken connection: one curl error shown" 1 "$(grep -c 'curl: ([0-9]*)' <<< "$output")"
grep -o 'curl: ([0-9]*).*' <<< "$output"
git rm -q dropconn
commit 'last file refused'
in_terminal 100 "$new" push "$url/failure"
check "refused last file: curl error shown" 1 "$(grep -c 'curl: (25)' <<< "$output")"
check "refused last file: exit code" 4 $status
check "refused last file: old commit id stays" "$deployed" "$(cat "$work/root/failure/.git-ftp.log")"

# 5. Only deletions
new_repo deletion
touch a b
commit files
"$new" init -n -u test -p secret "$url/deletion"
git rm -q a
commit deletion
in_terminal 100 "$new" push "$url/deletion"
check "only deletion: exit code" 0 $status
check "only deletion: file is gone" "b" "$(ls "$work/root/deletion")"
check "only deletion: no progress line" 0 "$(progress_states | wc -l)"

# Uploads, a deletion and a submodule in one push
new_repo mixed
git init -q sub
(cd sub && echo 1 > one && git add . && git commit -q -m one)
git -c protocol.file.allow=always submodule -q add ./sub sub > /dev/null
echo 1 > gone
commit files
"$new" init -n -u test -p secret "$url/mixed"
(cd sub && echo 2 > two && git add . && git commit -q -m two)
git rm -q gone
echo 1 > x
echo 1 > y
commit changes
in_terminal 100 "$new" push "$url/mixed"
check "mixed push: exit code" 0 $status
check "mixed push: files on the server" "$(printf 'sub\nx\ny')" "$(ls "$work/root/mixed")"
check "mixed push: file of the submodule" 2 "$(cat "$work/root/mixed/sub/two")"
check "mixed push: only the two files counted" 1 "$(last_state | grep -c '100%  2/2')"

# 6. No progress line where it is not wanted
new_repo same
for i in 1 2 3; do echo $i > "file$i#"; done
commit files
# $1 - git-ftp, $2 - remote directory, $3... - options. Masks what always differs.
plain_run() {
	local tool="$1" remote="$2"
	shift 2
	"$tool" init "$@" -u test -p secret "$url/$remote" 2>&1 |
		sed -e "s/$remote/REMOTE/g" -e 's/^.*[0-9][0-9]:[0-9][0-9]:[0-9][0-9][^:]*: //'
	echo "exit ${PIPESTATUS[0]}"
}
for mode in '' -v -n --dry-run; do
	piped="$(plain_run "$new" "pipe$mode-new" $mode)"
	check "to a pipe, option '$mode': exit code" 1 "$(grep -c '^exit 0$' <<< "$piped")"
	check "to a pipe, option '$mode': no progress line" 0 "$(grep -c 'MB' <<< "$piped")"
	[ -z "$original" ] || check "to a pipe, option '$mode': same as original" \
		"$(plain_run "$original" "pipe$mode" $mode)" "$piped"
done
"$new" init -u test -p secret "$url/tofile" > "$work/output" 2>&1
check "to a file: no progress line" "0 0" "$? $(grep -c 'MB' "$work/output")"
for mode in -v -n --dry-run; do
	in_terminal 100 "$new" init $mode "$url/t$mode-new"
	check "terminal, option '$mode': no progress line" "0 0" "$status $(grep -c 'MB' <<< "$output")"
	[ -n "$original" ] || continue
	actual="$(sed -e "s/t$mode-new/REMOTE/g" -e 's/^.*[0-9][0-9]:[0-9][0-9]:[0-9][0-9][^:]*: //' <<< "$output")"
	in_terminal 100 "$original" init $mode "$url/t$mode"
	check "terminal, option '$mode': same as original" \
		"$(sed -e "s/t$mode/REMOTE/g" -e 's/^.*[0-9][0-9]:[0-9][0-9]:[0-9][0-9][^:]*: //' <<< "$output")" "$actual"
done

# An old curl does not know the variables for the progress line
mkdir "$work/bin"
printf '#!/bin/sh\n[ "$1" != --version ] || { %s --version | sed "1s/^curl [0-9.]*/curl 7.74.0/"; exit; }\nexec %s "$@"\n' \
	"$(command -v curl)" "$(command -v curl)" > "$work/bin/curl"
chmod +x "$work/bin/curl"
PATH="$work/bin:$PATH" in_terminal 100 "$new" init "$url/oldcurl"
check "old curl: uploads without a progress line" "0 0 3" \
	"$status $(grep -c 'MB' <<< "$output") $(ls "$work/root/oldcurl" | wc -l)"

# 7. Width. Python knows the real width of the characters.
new_repo width
mkdir -p a/very/long/directory/name/that/does/not/fit
for name in style.css 'árvíztűrő_tükörfúrógép.css' '日本語のとても長いファイル名日本語.css'; do
	echo 1 > "a/very/long/directory/name/that/does/not/fit/$name"
done
commit width
for columns in 200 80 50 30 10; do
	in_terminal $columns "$new" init --all "$url/width$columns"
	check "$columns columns: exit code" 0 $status
	widest="$(progress_states | grep MB | PYTHONUTF8=1 python3 -c '
import sys, unicodedata
print(max(sum(2 if unicodedata.east_asian_width(c) in "WF" else 1 for c in l.rstrip("\n")) for l in sys.stdin))' 2> /dev/null)"
	[ $columns -eq 10 ] && widest="$(progress_states | grep '%' | awk '{ if (length($0) > m) m = length($0) } END { print m }')"
	check "$columns columns: line fits (widest: $widest)" 1 $((widest > 0 && widest < columns))
	[ $columns -eq 10 ] || last_state
done

# 8. Time
if [ -n "$original" ]; then
	new_repo time
	for i in {1..500}; do echo "$i" > "$i.txt"; done
	commit files
	run=0
	for tool in "$original" "$new" "$original" "$new" "$original" "$new"; do
		run=$((run + 1))
		start=$(date +%s%N)
		in_terminal 100 "$tool" init "$url/time$run"
		echo "time    $((($(date +%s%N) - start) / 1000000)) ms, exit $status, $tool"
	done
fi

cd "$here" || exit 1
echo "$failures failures"
[ $failures -eq 0 ]
