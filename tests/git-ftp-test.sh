#!/bin/sh
#
# Usage: git-ftp-test.sh
#
# You can define environment variables to choose the FTP server to test on.
#
# Example:
#     export GIT_FTP_ROOT='localhost/git-ftp-tests'
#     export GIT_FTP_USER='git-ftp-test'
#     export GIT_FTP_PASSWD='s3cr3t'
#     ./git-ftp-test.sh
#
# You can choose test cases as well:
#     export TEST_CASES='test_displays_usage test_prints_version'
#     ./git-ftp-test.sh
#
# Or you can write it in one line:
#     TEST_CASES='test_displays_usage' GIT_FTP_PASSWD='s3cr3t' ./git-ftp-test.sh

readonly VERSION='1.8.1'

# ------------------------------------------------------------
# Constant Exit Error Codes
# ------------------------------------------------------------
readonly ERROR_USAGE=2
readonly ERROR_MISSING_ARGUMENTS=3
readonly ERROR_UPLOAD=4
readonly ERROR_DOWNLOAD=5
readonly ERROR_UNKNOWN_PROTOCOL=6
readonly ERROR_REMOTE_LOCKED=7
readonly ERROR_GIT=8
readonly ERROR_HOOK=9
readonly ERROR_FILESYSTEM=10

suite() {
	for testcase in ${TEST_CASES}; do
		suite_addTest "$testcase"
	done
}

oneTimeSetUp() {
	GIT_FTP_CMD="$(dirname "$TESTDIR")/git-ftp"

	: ${GIT_FTP_USER=ftp}
	: ${GIT_FTP_PASSWD=}
	: ${GIT_FTP_HOST=localhost}
	: ${GIT_FTP_PORT=:21}
	: ${GIT_FTP_ROOT=}

	START=$(date +%s)
}

oneTimeTearDown() {
	END=$(date +%s)
	DIFF=$(( $END - $START ))
	echo "It took $DIFF seconds"
}

setUp() {
	if command -v mktemp > /dev/null 2>&1; then
		GIT_PROJECT_PATH="$(mktemp -d -t git-ftp-XXXX)"
	else
		GIT_PROJECT_PATH="git-ftp-test-repo-$(date | md5sum | cut -d ' ' -f1)"
		mkdir -p "$GIT_PROJECT_PATH"
	fi
	GIT_PROJECT_NAME="$(basename $GIT_PROJECT_PATH)"

	REMOTE_BASE_URL="ftp://$GIT_FTP_HOST$GIT_FTP_PORT"
	REMOTE_PATH="$GIT_FTP_ROOT/$GIT_PROJECT_NAME"
	GIT_FTP_URL="$REMOTE_BASE_URL/$REMOTE_PATH"

	[ -n "$GIT_FTP_USER" ] && CURL_ARGS=" -u $GIT_FTP_USER:$GIT_FTP_PASSWD"
	CURL="curl $CURL_ARGS"
	CURL_URL="$GIT_FTP_URL"

	[ -n "$GIT_FTP_USER" ] && GIT_FTP_USER_ARG="-u $GIT_FTP_USER"
	[ -n "$GIT_FTP_PASSWD" ] && GIT_FTP_PASSWD_ARG="-p $GIT_FTP_PASSWD"
	GIT_FTP="$GIT_FTP_CMD $GIT_FTP_USER_ARG $GIT_FTP_PASSWD_ARG $GIT_FTP_URL"

	cd $GIT_PROJECT_PATH

	# make some content
	for i in 1 2 3 4 5
	do
		echo "$i" >> ./"test $i.txt"
		mkdir -p "dir $i"
		echo "$i" >> "dir $i/test $i.txt"
	done;

	# git them
	git init > /dev/null 2>&1
	git add . > /dev/null 2>&1
	git commit -a -m "init" > /dev/null 2>&1
}

tearDown() {
	tmpfiles=$(ls .git-ftp*-tmp 2> /dev/null)
	assertEquals '' "$tmpfiles"
	rm -rf $GIT_PROJECT_PATH
	# delete project from server
	GIT_FTP_PARENT_URL="$REMOTE_BASE_URL/$GIT_FTP_ROOT"
	command -v lftp >/dev/null 2>&1 && {
		lftp -u "$GIT_FTP_USER,$GIT_FTP_PASSWD" "$GIT_FTP_PARENT_URL" -e "set ftp:list-options -a; rm -rf '$GIT_PROJECT_NAME'; exit" > /dev/null 2>&1
	}
}

test_displays_usage() {
	usage=$($GIT_FTP_CMD 2>&1)
	assertEquals "git-ftp <action> [<options>] [<url>]" "$usage"
}

test_prints_version() {
	version=$($GIT_FTP_CMD 2>&1 --version)
	assertEquals "git-ftp version $VERSION" "$version"
}

test_unknown_protocol() {
	output="$($GIT_FTP_CMD init badProtocol://localhost/ 2>&1)"
	assertEquals $ERROR_UNKNOWN_PROTOCOL $?
	assertEquals "fatal: Protocol unknown 'badProtocol://'." "$output"
}

test_supported_protocol_ftp() {
	output="$($GIT_FTP_CMD init ftp://localhost/ 2>&1)"
	status=$?
	assertNotEquals 6 $status
	assertNotEquals "fatal: Protocol unknown 'ftp://'." "$output"
	assertNotEquals "fatal: Protocol 'ftp' not supported by curl, exiting..." "$output"
}

test_supported_protocol_ftpes() {
	output="$($GIT_FTP_CMD init ftpes://localhost/ 2>&1)"
	status=$?
	assertNotEquals 6 $status
	assertNotEquals "fatal: Protocol unknown 'ftpes://'." "$output"
	assertNotEquals "fatal: Protocol 'ftpes' not supported by curl, exiting..." "$output"
}

test_inits() {
	init=$($GIT_FTP init)
	assertEquals 0 $?
	assertTrue 'file does not exist' "remote_file_exists 'test 1.txt'"
	assertTrue 'file differs' "remote_file_equals 'test 1.txt'"
}

test_init_fails() {
	init=$($GIT_FTP_CMD -v -u wrong_user -p wrong_passwd $GIT_FTP_URL init 2>&1)
	assertEquals $ERROR_UPLOAD $?
	# Not all servers respond correctly
	#error_count=$(echo "$init" | grep -F 'Access denied' | wc -l)
	#assertEquals 1 $error_count
}

test_init_invalid_password() {
	REMOTE_BASE_URL_DISPLAY="ftp://$GIT_FTP_USER:***@$GIT_FTP_HOST$GIT_FTP_PORT"
	init="$($GIT_FTP_CMD init -u $GIT_FTP_USER -p wrongPassword $GIT_FTP_URL 2>&1)"
	rtrn=$?
	assertEquals "fatal:  Can't access remote '$REMOTE_BASE_URL_DISPLAY'. Failed to log in. Correct user and password? exiting..." "$init"
	assertEquals $ERROR_UPLOAD $rtrn
}

test_init_invalid_user() {
	REMOTE_BASE_URL_DISPLAY="ftp://invalidUser:***@$GIT_FTP_HOST$GIT_FTP_PORT"
	init="$($GIT_FTP_CMD init -u invalidUser -p $GIT_FTP_PASSWD $GIT_FTP_URL 2>&1)"
	rtrn=$?
	assertEquals "fatal:  Can't access remote '$REMOTE_BASE_URL_DISPLAY'. Failed to log in. Correct user and password? exiting..." "$init"
	assertEquals $ERROR_UPLOAD $rtrn
}

test_init_password_command_cli() {
	git config git-ftp.url "$GIT_FTP_URL"
	git config git-ftp.user "$GIT_FTP_USER"
	init="$($GIT_FTP_CMD init --password-command "echo '$GIT_FTP_PASSWD'")"
	rtrn=$?
	assertEquals 0 $rtrn
	assertTrue 'file does not exist' "remote_file_exists 'test 1.txt'"
	assertTrue 'file differs' "remote_file_equals 'test 1.txt'"
}

test_init_invalid_password_command_cli() {
	REMOTE_BASE_URL_DISPLAY="ftp://$GIT_FTP_USER:***@$GIT_FTP_HOST$GIT_FTP_PORT"
	git config git-ftp.url "$GIT_FTP_URL"
	git config git-ftp.user "$GIT_FTP_USER"
	init="$($GIT_FTP_CMD init --password-command "echo 'wrong-$GIT_FTP_PASSWD'" 2>&1)"
	rtrn=$?
	assertEquals "fatal:  Can't access remote '$REMOTE_BASE_URL_DISPLAY'. Failed to log in. Correct user and password? exiting..." "$init"
	assertEquals $ERROR_UPLOAD $rtrn
}

test_init_password_command_config() {
	git config git-ftp.url "$GIT_FTP_URL"
	git config git-ftp.user "$GIT_FTP_USER"
	git config git-ftp.password-command "echo '$GIT_FTP_PASSWD'"
	init="$($GIT_FTP_CMD init)"
	rtrn=$?
	assertEquals 0 $rtrn
	assertTrue 'file does not exist' "remote_file_exists 'test 1.txt'"
	assertTrue 'file differs' "remote_file_equals 'test 1.txt'"
}

test_init_invalid_password_command_config() {
	REMOTE_BASE_URL_DISPLAY="ftp://$GIT_FTP_USER:***@$GIT_FTP_HOST$GIT_FTP_PORT"
	git config git-ftp.url "$GIT_FTP_URL"
	git config git-ftp.user "$GIT_FTP_USER"
	git config git-ftp.password-command "echo 'wrong-$GIT_FTP_PASSWD'"
	init="$($GIT_FTP_CMD init 2>&1)"
	rtrn=$?
	assertEquals "fatal:  Can't access remote '$REMOTE_BASE_URL_DISPLAY'. Failed to log in. Correct user and password? exiting..." "$init"
	assertEquals $ERROR_UPLOAD $rtrn
}

test_init_password_command_cli_takes_precedence() {
	git config git-ftp.url "$GIT_FTP_URL"
	git config git-ftp.user "$GIT_FTP_USER"
	git config git-ftp.password-command "echo 'wrong-$GIT_FTP_PASSWD'"
	init="$($GIT_FTP_CMD init --password-command "echo '$GIT_FTP_PASSWD'")"
	rtrn=$?
	assertEquals 0 $rtrn
	assertTrue 'file does not exist' "remote_file_exists 'test 1.txt'"
	assertTrue 'file differs' "remote_file_equals 'test 1.txt'"
}

test_inits_and_pushes() {

	# this should pass
	init=$($GIT_FTP init)
	rtrn=$?
	assertEquals 0 $rtrn

	# this should fail
	init2=$($GIT_FTP init 2>&1)
	rtrn=$?
	assertEquals $ERROR_USAGE $rtrn
	assertEquals "fatal: Commit found, use 'git ftp push' to sync. Exiting..." "$init2"

	# make some changes
	echo "1" >> "./test 1.txt"
	git commit -a -m "change" > /dev/null 2>&1

	# this should pass
	push=$($GIT_FTP push)
	rtrn=$?
	assertEquals 0 $rtrn
}

test_auto_init() {
	push="$($GIT_FTP push --auto-init)"
	assertEquals 0 $?
	assertTrue ' upload "test 1.txt"' "remote_file_equals 'test 1.txt'"

	init2="$($GIT_FTP init 2>&1)"
	assertEquals $ERROR_USAGE $?
	assertEquals "fatal: Commit found, use 'git ftp push' to sync. Exiting..." "$init2"

	# make some changes
	echo "1" >> "./test 1.txt"
	git commit -a -m "change" > /dev/null 2>&1

	push="$($GIT_FTP push --auto-init)"
	assertEquals 0 $?
	assertTrue ' upload "test 1.txt"' "remote_file_equals 'test 1.txt'"
}

test_pushes_and_fails() {
	push="$($GIT_FTP push 2>&1)"
	rtrn=$?
	assertEquals "fatal: Could not get last commit. Use 'git ftp init' for the initial push. Access to resource denied. This usually means that the file or directory does not exist. Wrong path? exiting..." "$push"
	assertEquals $ERROR_DOWNLOAD $rtrn
}

test_push_invalid_password() {
	REMOTE_BASE_URL_DISPLAY="ftp://$GIT_FTP_USER:***@$GIT_FTP_HOST$GIT_FTP_PORT"
	$GIT_FTP init -n
	push=$($GIT_FTP push)
	init="$($GIT_FTP_CMD push -u $GIT_FTP_USER -p wrongPassword $GIT_FTP_URL 2>&1)"
	rtrn=$?
	assertEquals "fatal: Could not get last commit. Use 'git ftp init' for the initial push. Can't access remote '$REMOTE_BASE_URL_DISPLAY'. Failed to log in. Correct user and password? exiting..." "$init"
	assertEquals $ERROR_DOWNLOAD $rtrn
}

test_push_invalid_user() {
	REMOTE_BASE_URL_DISPLAY="ftp://invalidUser:***@$GIT_FTP_HOST$GIT_FTP_PORT"
	$GIT_FTP init -n
	init="$($GIT_FTP_CMD push -u invalidUser -p $GIT_FTP_PASSWD $GIT_FTP_URL 2>&1)"
	rtrn=$?
	assertEquals "fatal: Could not get last commit. Use 'git ftp init' for the initial push. Can't access remote '$REMOTE_BASE_URL_DISPLAY'. Failed to log in. Correct user and password? exiting..." "$init"
	assertEquals $ERROR_DOWNLOAD $rtrn
}

test_push_nothing() {
	init=$($GIT_FTP init)
	# make some changes
	echo "1" >> "./test 1.txt"
	git commit -a -m "change" > /dev/null 2>&1
	push=$($GIT_FTP push --dry-run)
	assertEquals 0 $?
	assertTrue "$push" "echo \"$push\" | grep '1 file to sync:'"
	echo 'test 1.txt' >> .git-ftp-ignore
	push=$($GIT_FTP push)
	assertEquals 0 $?
	firstline=$(echo "$push" | head -n 1)
	assertEquals 'There are no files to sync.' "$firstline"
}

test_push_added() {
	init=$($GIT_FTP init)
	# add a file
	file='newfile.txt'
	echo "1" > "./$file"
	git add $file
	git commit -m "change" > /dev/null 2>&1
	push=$($GIT_FTP push)
	assertEquals 0 $? || echo "Push: $push"
	assertEquals "1" "$($CURL -s $CURL_URL/$file)"
}

test_push_twice() {
	init=$($GIT_FTP init)
	# make some changes
	echo "1" >> "./test 1.txt"
	git commit -a -m "change" > /dev/null 2>&1
	push=$($GIT_FTP push)
	assertEquals 0 $? || echo "First push: $push"
	push=$($GIT_FTP push)
	assertEquals 0 $? || echo "Second push: $push"
	assertTrue "$push" "echo \"$push\" | grep 'Everything up-to-date.'"
}

test_push_different_branches() {
	init="$($GIT_FTP init)"
	git checkout master -b branch1 -q
	echo "1" >> "test 1.txt"
	git commit -a -m "change 1" -q
	push="$($GIT_FTP push)"
	git checkout master -b branch2 -q
	echo "2" >> "test 2.txt"
	git commit -a -m "change 2" -q
	push="$($GIT_FTP push)"
	assertTrue "$push" "echo \"$push\" | grep '2 files to sync:'"
	assertTrue ' test 1.txt uploaded' "remote_file_equals 'test 1.txt'"
	assertTrue ' test 2.txt uploaded' "remote_file_equals 'test 2.txt'"
}

test_push_unknown_commit_say_nothing() {
	$GIT_FTP init > /dev/null

	# change remote SHA1
	echo '000000000' | $CURL -s -T - $CURL_URL/.git-ftp.log

	# make some changes
	echo "1" >> "./test 1.txt"
	git commit -a -m "change" > /dev/null 2>&1

	push="$(echo '' | $GIT_FTP push)"
	assertEquals $ERROR_USAGE $?
	assertContains 'Unknown SHA1 object' "$push"
	assertContains 'Do you want to ignore' "$push"
	assertFalse ' test 1.txt uploaded' "remote_file_equals 'test 1.txt'"
}

test_push_unknown_commit_say_no() {
	$GIT_FTP init > /dev/null

	# change remote SHA1
	echo '000000000' | $CURL -s -T - $CURL_URL/.git-ftp.log

	# make some changes
	echo "1" >> "./test 1.txt"
	git commit -a -m "change" > /dev/null 2>&1

	push="$(echo 'N' | $GIT_FTP push)"
	assertEquals 0 $?
	assertContains 'Unknown SHA1 object' "$push"
	assertContains 'Do you want to ignore' "$push"
	assertFalse ' test 1.txt uploaded' "remote_file_equals 'test 1.txt'"
}

test_push_unknown_commit_say_yes() {
	$GIT_FTP init > /dev/null

	# change remote SHA1
	echo '000000000' | $CURL -s -T - $CURL_URL/.git-ftp.log

	# make some changes
	echo "1" >> "./test 1.txt"
	git commit -a -m "change" > /dev/null 2>&1

	push="$(echo 'Y' | $GIT_FTP push)"
	assertEquals 0 $?
	assertContains 'Unknown SHA1 object' "$push"
	assertContains 'Do you want to ignore' "$push"
	assertTrue ' test 1.txt uploaded' "remote_file_equals 'test 1.txt'"
}

test_catchup_invalid_credentials() {
	REMOTE_BASE_URL_DISPLAY="ftp://$GIT_FTP_USER:***@$GIT_FTP_HOST$GIT_FTP_PORT"
	$GIT_FTP init -n
	push=$($GIT_FTP push)
	init="$($GIT_FTP_CMD catchup -u $GIT_FTP_USER -p wrongPassword $GIT_FTP_URL 2>&1)"
	rtrn=$?
	assertEquals "fatal: Could not upload. Can't access remote '$REMOTE_BASE_URL_DISPLAY'. Failed to log in. Correct user and password? exiting..." "$init"
	assertEquals $ERROR_UPLOAD $rtrn
}

test_defaults() {
	git config git-ftp.user $GIT_FTP_USER
	git config git-ftp.password $GIT_FTP_PASSWD
	git config git-ftp.url $GIT_FTP_URL

	init=$($GIT_FTP_CMD init)
	rtrn=$?
	assertEquals 0 $rtrn
}

test_defaults_uses_url_by_cli() {
	git config git-ftp.user $GIT_FTP_USER
	git config git-ftp.password $GIT_FTP_PASSWD
	git config git-ftp.url notexisits

	init=$($GIT_FTP_CMD init $GIT_FTP_URL)
	rtrn=$?
	assertEquals 0 $rtrn
}

test_defaults_uses_user_by_cli() {
	[ -z "$GIT_FTP_USER" ] && startSkipping
	git config git-ftp.user johndoe
	git config git-ftp.password $GIT_FTP_PASSWD
	git config git-ftp.url $GIT_FTP_URL

	init=$($GIT_FTP_CMD init $GIT_FTP_USER_ARG)
	rtrn=$?
	assertEquals 0 $rtrn
}

test_defaults_uses_password_by_cli() {
	[ -z "$GIT_FTP_PASSWD" ] && startSkipping
	git config git-ftp.user $GIT_FTP_USER
	git config git-ftp.password wrongpasswd
	git config git-ftp.url $GIT_FTP_URL

	init=$($GIT_FTP_CMD init $GIT_FTP_PASSWD_ARG)
	rtrn=$?
	assertEquals 0 $rtrn
}

test_deployedsha1file_rename() {
	local file='git-ftp.txt'
	git config git-ftp.deployedsha1file "$file"
	init=$($GIT_FTP init)
	assertEquals 0 $?
	assertTrue " '$file' does not exist" "remote_file_exists '$file'"
	assertFalse " '.git-ftp.log' does exist" "remote_file_exists '.git-ftp.log'"
}

test_scopes() {
	git config git-ftp.user $GIT_FTP_USER
	git config git-ftp.password wrongpasswd
	git config git-ftp.url $GIT_FTP_URL

	git config git-ftp.testing.password $GIT_FTP_PASSWD

	init=$($GIT_FTP_CMD init -s testing)
	rtrn=$?
	assertEquals 0 $rtrn
}

test_invalid_scope_name() {
	out=$($GIT_FTP_CMD init -s invalid:scope 2>&1)
	assertEquals $ERROR_USAGE $?
	assertEquals "fatal: Invalid scope name 'invalid:scope'." "$out"

	out=$($GIT_FTP_CMD add-scope invalid:scope 2>&1)
	assertEquals $ERROR_USAGE $?
	assertEquals 'fatal: Invalid scope name. Only these characters are allowed: 0-9 a-z A-Z - _ /' "$out"
}

test_scopes_using_branchname_as_scope() {
	git config git-ftp.production.user $GIT_FTP_USER
	git config git-ftp.production.password $GIT_FTP_PASSWD
	git config git-ftp.production.url $GIT_FTP_URL
	git checkout -b production > /dev/null 2>&1

	init=$($GIT_FTP_CMD init -s)
	rtrn=$?
	assertEquals 0 $rtrn
}

test_scopes_using_nested_branchname() {
	add=$($GIT_FTP_CMD add-scope nested/branch ftp://localhost/ 2>&1)
	assertEquals 0 $?

	git config git-ftp.nested/branch.user $GIT_FTP_USER
	git config git-ftp.nested/branch.password $GIT_FTP_PASSWD
	git config git-ftp.nested/branch.url $GIT_FTP_URL
	git checkout -b nested/branch > /dev/null 2>&1

	init=$($GIT_FTP_CMD init -s)
	rtrn=$?
	assertEquals 0 $rtrn
}

test_overwrite_defaults_by_scopes_emtpy_string() {
	git config git-ftp.user $GIT_FTP_USER
	git config git-ftp.password $GIT_FTP_PASSWD
	git config git-ftp.url $GIT_FTP_URL

	git config git-ftp.testing.url ''

	init=$($GIT_FTP_CMD init -s testing 2>/dev/null)
	rtrn=$?
	assertEquals $ERROR_MISSING_ARGUMENTS $rtrn
}

test_scopes_uses_password_by_cli() {
	git config git-ftp.user $GIT_FTP_USER
	git config git-ftp.password wrongpasswd
	git config git-ftp.url $GIT_FTP_URL

	git config git-ftp.testing.password wrongpasswdtoo

	init=$($GIT_FTP_CMD init -s testing $GIT_FTP_PASSWD_ARG)
	rtrn=$?
	assertEquals 0 $rtrn
}

test_scopes_add() {
	add=$($GIT_FTP_CMD add-scope xyz ftpes://user:password@ftp.example.com/xyz)
	assertEquals 0 $?
	assertFalse 'Does not display warning with valid URL' "echo $add | grep ^Warning -q"
	add=$($GIT_FTP_CMD add-scope xyz ftpes://user:pass:word@ftp.example.com/xyz)
	assertEquals 0 $?
	assertTrue 'Does display warning invalid URL' "echo $add | grep ^Warning -q"
}

test_delete() {

	init=$($GIT_FTP init)

	assertTrue 'test failed: file does not exist' "remote_file_exists 'test 1.txt'"

	git rm "test 1.txt" > /dev/null 2>&1
	git commit -a -m "delete file" > /dev/null 2>&1

	push=$($GIT_FTP push)
	rtrn=$?
	assertEquals 0 $rtrn

	assertFalse 'test failed: file still exists' "remote_file_exists 'test 1.txt'"
	assertTrue 'test failed: file does not exist' "remote_file_exists 'dir 1/test 1.txt'"

	git rm -r "dir 1" > /dev/null 2>&1
	git commit -a -m "delete dir" > /dev/null 2>&1

	push=$($GIT_FTP push)

	assertFalse 'test failed: dir and file still exists' "remote_file_exists 'dir 1/test 1.txt'"
# See https://github.com/git-ftp/git-ftp/issues/168
#	assertFalse 'test failed: dir still exists' "remote_file_exists 'dir 1/'"
}

test_ignore_single_file() {
	echo "test 1.txt" > .git-ftp-ignore

	init=$($GIT_FTP init)

	assertFalse 'test failed: file was not ignored' "remote_file_exists 'test 1.txt'"
}

test_ignore_single_file_force_unknown_commit() {
	init=$($GIT_FTP init)
	local file='ignored.txt'
	touch $file
	echo $file > .git-ftp-ignore
	git add .
	git commit -m 'added new file that should be ignored' -q
	echo '000000000' | $CURL -s -T - $CURL_URL/.git-ftp.log
	push=$($GIT_FTP push -f)
	assertFalse 'test failed: file was not ignored' "remote_file_exists '$file'"
}

test_ignore_dir() {
	echo "dir 1/*" > .git-ftp-ignore

	init=$($GIT_FTP init)

	assertFalse 'test failed: dir was not ignored' "remote_file_exists 'dir 1/test 1.txt'"
	assertTrue 'test failed: wrong dir was ignored' "remote_file_exists 'dir 2/test 2.txt'"
}

test_ignore_pattern() {
	echo "test*" > .git-ftp-ignore

	init=$($GIT_FTP init)

	for i in 1 2 3 4 5
	do
		assertFalse 'test failed: was not ignored' "remote_file_exists 'test $i.txt'"
	done;
}

test_ignore_pattern_single() {
	echo 'test' > 'test'
	echo 'test' > .git-ftp-ignore
	git add .
	git commit -m 'adding file that should not be uploaded' > /dev/null

	init=$($GIT_FTP init)

	assertFalse 'test failed: was not ignored' "remote_file_exists 'test'"
	for i in 1 2 3 4 5
	do
		assertTrue 'test failed: was ignored' "remote_file_exists 'test $i.txt'"
	done;
}

test_ignore_wildcard_files() {
	echo "test *.txt" > .git-ftp-ignore

	init=$($GIT_FTP init)

	for i in 1 2 3 4 5
	do
		assertFalse 'test failed: was not ignored' "remote_file_exists 'test $i.txt'"
	done;
}

test_ignore_git_files() {
	echo ".gitignore" >> .git-ftp-ignore
	echo "*/.gitkeep" >> .git-ftp-ignore
	echo ".git-ftp-ignore" >> .git-ftp-ignore

	echo "Please keep this directory." > "dir 1/.gitkeep"

	git add .
	git commit -m "Ignoring Git files" -q

	init="$($GIT_FTP init)"

	assertRemoteFileMissing ".git-ftp-ignore"
	assertRemoteFileMissing "dir 1/.gitkeep"
}

test_include_init() {
	echo 'unversioned' > unversioned.txt
	echo 'unversioned.txt' >> .gitignore
	echo 'unversioned.txt:test 1.txt' > .git-ftp-include
	git add .
	git commit -m 'unversioned file unversioned.txt should be uploaded with test 1.txt' > /dev/null
	init=$($GIT_FTP init)
	assertTrue 'unversioned.txt was not uploaded' "remote_file_exists 'unversioned.txt'"
}

test_include_directory() {
	mkdir unversioned
	touch unversioned/file.txt
	echo 'unversioned/:test 1.txt' > .git-ftp-include
	mkdir unversioned-not-included
	touch unversioned-not-included/file.txt
	init=$($GIT_FTP init)
	assertTrue 'unversioned/file.txt was not uploaded' "remote_file_exists 'unversioned/file.txt'"
	assertFalse 'unversioned-not-included/file.txt was uploaded' "remote_file_exists 'unversioned-not-included/file.txt'"
}

test_include_directory_always() {
	mkdir unversioned
	touch unversioned/file.txt
	echo '!unversioned/' > .git-ftp-include
	mkdir unversioned-not-included
	touch unversioned-not-included/file.txt
	init=$($GIT_FTP init)
	assertTrue 'unversioned/file.txt was not uploaded' "remote_file_exists 'unversioned/file.txt'"
	assertFalse 'unversioned-not-included/file.txt was uploaded' "remote_file_exists 'unversioned-not-included/file.txt'"
}

assert_output_contains() {
	assertTrue "'$2' not found in: $1" "[ '$(echo "$1" | grep -c -F "$2")' -gt 0 ]"
}

# Creates an ignored vendor folder that is uploaded with composer.lock
setup_vendor() {
	mkdir -p vendor/a vendor/b
	echo 'a1' > vendor/a/a.php
	echo 'b1' > vendor/b/b.php
	echo 'b1' > 'vendor/b/with space é.php'
	echo 'lock 1' > composer.lock
	echo 'vendor/:composer.lock' > .git-ftp-include
	printf 'vendor/\n.git-ftp-include.log\n' > .gitignore
	git add .
	git commit -m 'vendor setup' -q
}

change_lock() {
	echo "lock $1" > composer.lock
	git commit -a -m "lock $1" -q
}

test_include_uploads_only_changed_files() {
	setup_vendor
	$GIT_FTP init -n
	echo 'a2' > vendor/a/a.php
	echo 'new' > vendor/b/new.php
	change_lock 2
	push="$($GIT_FTP push)"
	assert_output_contains "$push" 'Skipping 2 unchanged included files.'
	assert_output_contains "$push" '3 files to sync:'
	assertEquals 'a2' "$(remote_content 'vendor/a/a.php')"
	assertEquals 'new' "$(remote_content 'vendor/b/new.php')"
	# A push without the trigger keeps the log usable
	echo 'other' > 'test 1.txt'
	git commit -a -m 'other' -q
	$GIT_FTP push -n
	change_lock 3
	assert_output_contains "$($GIT_FTP push)" 'Skipping 4 unchanged included files.'
	assertEquals 'URL in the log' 0 "$(grep -c "$GIT_PROJECT_NAME" .git-ftp-include.log)"
}

test_include_takes_all_files_if_server_has_other_commit() {
	setup_vendor
	$GIT_FTP init -n
	git commit --allow-empty -m 'deployed by somebody else' -q
	$GIT_FTP catchup -n
	change_lock 2
	assert_output_contains "$($GIT_FTP push)" '4 files to sync:'
}

test_include_takes_all_files_with_all_and_for_other_remotes() {
	setup_vendor
	$GIT_FTP init -n
	change_lock 2
	assertEquals 'skipped with --all' 0 "$($GIT_FTP push --all | grep -c Skipping)"
	change_lock 3
	assertEquals 'skipped for a new remote' 0 "$($GIT_FTP/other init | grep -c Skipping)"
	assertEquals 'b1' "$(remote_content 'other/vendor/b/b.php')"
	assert_output_contains "$($GIT_FTP push)" 'Skipping 3 unchanged included files.'
}

# After a failure, nobody knows which content the server has. Going back to the
# old content must upload the file again.
test_include_uploads_again_after_failure() {
	skip_without_local_server
	setup_vendor
	$GIT_FTP init -n
	echo 'a2' > vendor/a/a.php
	echo 'x' > vendor/b/denied.php
	change_lock 2
	$GIT_FTP push -n > /dev/null 2>&1
	assertEquals 4 $?
	assertEquals 'a2' "$(remote_content 'vendor/a/a.php')"
	rm vendor/b/denied.php
	echo 'a1' > vendor/a/a.php
	change_lock 3
	assert_output_contains "$($GIT_FTP push)" 'Skipping 2 unchanged included files.'
	assertEquals 'a1' "$(remote_content 'vendor/a/a.php')"
}

test_include_dry_run_keeps_log() {
	setup_vendor
	$GIT_FTP init -n
	before="$(cat .git-ftp-include.log)"
	echo 'a2' > vendor/a/a.php
	change_lock 2
	assert_output_contains "$($GIT_FTP push --dry-run)" 'Skipping 2 unchanged included files.'
	assertEquals 'log changed' "$before" "$(cat .git-ftp-include.log)"
	$GIT_FTP push -n
	assertEquals 'a2' "$(remote_content 'vendor/a/a.php')"
}

# The log is untracked if it is not in .gitignore
test_include_log_does_not_make_repository_dirty() {
	add_submodule 'sub'
	cd sub
	setup_vendor
	echo 'vendor/' > .gitignore
	git commit -a -m 'log not ignored' -q
	cd ..
	git commit -a -m 'submodule' -q
	$GIT_FTP init -n
	assertTrue 'no log' "[ -f sub/.git-ftp-include.log ]"
	git commit --allow-empty -m 'next' -q
	$GIT_FTP push -n
	assertEquals 'push failed' 0 $?
	skip_without lftp
	cd sub
	$GIT_FTP/sub download -n
	assertEquals 'download failed' 0 $?
	assertTrue 'log deleted' "[ -f .git-ftp-include.log ]"
	cd ..
}

test_include_whitespace_init() {
	echo 'unversioned' > unversioned.txt
	echo 'unversioned.txt' >> .gitignore
	echo 'unversioned.txt:test X.txt' > .git-ftp-include
	git add .
	git commit -m 'unversioned file unversioned.txt should not be uploaded. test X.txt does not exist.' > /dev/null
	init=$($GIT_FTP init)
	assertFalse 'unversioned.txt was uploaded' "remote_file_exists 'unversioned.txt'"
}

test_include_push() {
	init=$($GIT_FTP init)
	echo 'unversioned' > unversioned.txt
	echo 'unversioned.txt' >> .gitignore
	echo 'unversioned.txt:test 1.txt' > .git-ftp-include
	echo 'new content' >> 'test 1.txt'
	git add .
	git commit -m 'unversioned file unversioned.txt should be uploaded with test 1.txt' > /dev/null
	push=$($GIT_FTP push)
	assertTrue 'unversioned.txt was not uploaded' "remote_file_exists 'unversioned.txt'"
}

test_include_push_delete() {
	echo 'unversioned' > unversioned.txt
	echo 'unversioned.txt' >> .gitignore
	echo 'unversioned.txt:test 1.txt' > .git-ftp-include
	echo 'unversioned.txt:test 2.txt' >> .git-ftp-include
	echo 'new content' >> 'test 1.txt'
	git add .
	git commit -m 'unversioned file unversioned.txt should be uploaded with test 1.txt' -q
	init=$($GIT_FTP init)
	git rm 'test 1.txt' -q
	git commit -m 'the trigger file of unversioned.txt is deleted which deletes the target file' -q
	push=$($GIT_FTP push)
	assertTrue 'unversioned.txt was deleted' "remote_file_exists 'unversioned.txt'"
	echo 'new content' >> 'test 2.txt'
	rm 'unversioned.txt'
	git commit -a -m 'the local deletion of unversioned.txt should delete remote file' -q
	push=$($GIT_FTP push)
	assertFalse 'unversioned.txt was not deleted' "remote_file_exists 'unversioned.txt'"
}

test_include_ignore_init() {
	echo 'htaccess' > .htaccess
	echo 'htaccess.prod' > .htaccess.prod
	echo '.htaccess:.htaccess.prod' > .git-ftp-include
	echo '.htaccess.prod' > .gitignore
	git add .
	git commit -m 'htaccess setup' > /dev/null
	init=$($GIT_FTP init)
	assertTrue ' .htaccess was ignored' "remote_file_exists '.htaccess'"
	assertFalse ' .htaccess.prod was uploaded' "remote_file_exists '.htaccess.prod'"
}

test_include_ignore_push() {
	init=$($GIT_FTP init)
	echo 'htaccess' > .htaccess
	echo 'htaccess.prod' > .htaccess.prod
	echo '.htaccess:.htaccess.prod' > .git-ftp-include
	echo '.htaccess.prod' > .gitignore
	git add .
	git commit -m 'htaccess setup' > /dev/null
	push=$($GIT_FTP push)
	assertTrue ' .htaccess was ignored' "remote_file_exists '.htaccess'"
	assertFalse ' .htaccess.prod was uploaded' "remote_file_exists '.htaccess.prod'"
}

# Testing GitHub issue #245
test_include_ignore_all_push() {
	init=$($GIT_FTP init)
	echo 'always include me' > untracked.txt
	echo '!untracked.txt' > .git-ftp-include
	git commit --allow-empty -m 'There are no changed files in this commit.' -q
	push=$($GIT_FTP push)
	assertTrue ' include file always' "remote_file_exists 'untracked.txt'"
}

test_include_ftp_ignore_init() {
	echo 'htaccess' > .htaccess
	echo 'htaccess.prod' > .htaccess.prod
	echo '.htaccess:.htaccess.prod' > .git-ftp-include
	echo '.htaccess.prod' > .git-ftp-ignore
	git add .
	git commit -m 'htaccess setup' > /dev/null
	init=$($GIT_FTP init)
	assertTrue ' .htaccess was ignored' "remote_file_exists '.htaccess'"
	assertFalse ' .htaccess.prod was uploaded' "remote_file_exists '.htaccess.prod'"
}

test_include_ftp_ignore_push() {
	init=$($GIT_FTP init)
	echo 'htaccess' > .htaccess
	echo 'htaccess.prod' > .htaccess.prod
	echo '.htaccess:.htaccess.prod' > .git-ftp-include
	echo '.htaccess.prod' > .git-ftp-ignore
	git add .
	git commit -m 'htaccess setup' > /dev/null
	push=$($GIT_FTP push)
	assertTrue ' .htaccess was ignored' "remote_file_exists '.htaccess'"
	assertFalse ' .htaccess.prod was uploaded' "remote_file_exists '.htaccess.prod'"
}

test_include_always_syncroot_push() {
	init=$($GIT_FTP init)
	mkdir "public_html"
	echo "public_html" > .gitignore
	echo "content" > "public_html/always.html"
	echo "!public_html/always.html" > .git-ftp-include
	git add .
	git commit -m "setup" > /dev/null
	push="$($GIT_FTP push --syncroot "public_html")"
	assertTrue " upload always.html" "remote_file_exists 'always.html'"
}

test_include_syncroot_push() {
	init=$($GIT_FTP init)
	mkdir "public_html"
	echo "content" > "public_html/style.sass"
	echo "content" > "public_html/style.css"
	echo "public_html/style.css" > .gitignore
	echo "public_html/style.css:style.sass" > .git-ftp-include
	git add .
	git commit -m "setup" > /dev/null
	push="$($GIT_FTP push --syncroot "public_html")"
	assertTrue " upload style.css" "remote_file_exists 'style.css'"
}

# addresses issue #41
test_include_similar() {
	echo 'unversioned' > foo.html
	echo '/foo.html' >> .gitignore
	echo 'foo.html:templates/foo.html' > .git-ftp-include
	mkdir templates
	echo 'new content' >> 'templates/foo.html'
	git add .
	git commit -m 'unversioned file foo.html should be uploaded with templates/foo.html' > /dev/null
	init=$($GIT_FTP init)
	assertTrue 'foo.html was not uploaded' "remote_file_exists 'foo.html'"
	assertTrue 'templates/foo.html was not uploaded' "remote_file_exists 'templates/foo.html'"
}

# resolves issue #245
test_include_syncroot() {
	source1="main.scss"
	source2="other.scss"
	source3="three.scss"
	targetfile1="main.css"
	targetfile2="other.css"
	targetfile3="three.css"
	syncroot="dist"
	target1="$syncroot/$targetfile1"
	target2="$syncroot/$targetfile2"
	target3="$syncroot/$targetfile3"
	touch "$source1" "$source2" "$source3"
	mkdir "$syncroot"
	touch "$target1" "$target2" "$target3"
	echo "$syncroot" > ".gitignore"
	echo "$target1:/$source1" >> ".git-ftp-include"
	git add .
	git commit -a -m "no dist files included" -q
	init="$($GIT_FTP init --syncroot "$syncroot")"
	assertTrue "remote file '$targetfile1'" "remote_file_exists '$targetfile1'"
	assertFalse "remote file '$targetfile2'" "remote_file_exists '$targetfile2'"
	assertFalse "remote file '$targetfile3'" "remote_file_exists '$targetfile3'"

	# push no files
	echo "$target2:/$source2" >> ".git-ftp-include"
	echo "$target3:/$source3" >> ".git-ftp-include"
	git add .
	git commit -a -m "test not uploading dist files" -q
	push="$($GIT_FTP push --syncroot "$syncroot")"
	assertTrue "remote file '$targetfile1'" "remote_file_exists '$targetfile1'"
	assertFalse "remote file '$targetfile2'" "remote_file_exists '$targetfile2'"
	assertFalse "remote file '$targetfile3'" "remote_file_exists '$targetfile3'"

	# push no files
	echo "content" >> "$source2"
	git add .
	git commit -a -m "test uploading some dist files" -q
	push="$($GIT_FTP push --syncroot "$syncroot")"
	assertTrue "remote file '$targetfile1'" "remote_file_exists '$targetfile1'"
	assertTrue "remote file '$targetfile2'" "remote_file_exists '$targetfile2'"
	assertFalse "remote file '$targetfile3'" "remote_file_exists '$targetfile3'"
}

test_hidden_file_only() {
	echo "test" > .htaccess
	git add . > /dev/null 2>&1
	git commit -a -m "init" > /dev/null 2>&1
	init=$($GIT_FTP init)
	assertTrue 'test failed: .htaccess not uploaded' "remote_file_exists '.htaccess'"
}


# issue #23
test_file_with_nonchar() {
	file1='#4253-Release Contest.md'
	file1enc='%234253-Release%20Contest.md'
	file2='v1.2.0 #8950 - Custom Partner Player.md'
	file2enc='v1.2.0%20%238950%20-%20Custom%20Partner%20Player.md'
	echo 'content1' > "$file1"
	echo 'content2' > "$file2"
	git add .
	git commit -a -m 'added special filenames' -q
	init=$($GIT_FTP init)
	assertTrue " file $file1 not uploaded" "remote_file_equals '$file1' '$file1enc'"
	assertTrue " file $file2 not uploaded" "remote_file_equals '$file2' '$file2enc'"
	git rm "$file1" -q
	git rm "$file2" -q
	git commit -m 'delete' -q
	push=$($GIT_FTP push)
	assertFalse "file $file1 still exists in $CURL_URL" "remote_file_exists '$file1enc'"
	assertFalse "file $file2 still exists in $CURL_URL" "remote_file_exists '$file2enc'"
}

# issue #209
test_file_with_unicode() {
	supports_unicode || startSkipping
	# TODO: Get this working on MacOS if possible with curl
	[ "$TRAVIS_OS_NAME" = "osx" ] && startSkipping
	file1='umlaut_ä.md'
	file1enc='umlaut_%C3%A4.md'
	echo 'content' > "$file1"
	git add .
	git commit -a -m 'added special filenames' -q
	init=$($GIT_FTP init)
	assertTrue " file $file1 not uploaded" "remote_file_equals '$file1' '$file1enc'"
	git rm "$file1" -q
	git commit -m 'delete' -q
	push=$($GIT_FTP push)
	assertFalse "file $file1 still exists in $CURL_URL" "remote_file_exists '$file1enc'"
}

# issue #259
test_file_with_dash() {
	dir='-dashdir'
	file='-dash'
	mkdir -- "$dir"
	echo 'content' > "$file"
	echo 'content' > "$dir/$file"
	git add .
	git commit -a -m 'added special filenames' -q
	init="$($GIT_FTP init)"
	assertTrue " file $file not uploaded" "remote_file_equals '$file'"
	assertTrue " file $dir/$file not uploaded" "remote_file_equals '$dir/$file'"
	git rm -q -- "$file"
	git rm -q -- "$dir/$file"
	git commit -m 'delete' -q
	push="$($GIT_FTP push)"
	assertFalse "file $file still exists in $CURL_URL" "remote_file_exists '$file'"
	assertFalse "file $dir/$file still exists in $CURL_URL" "remote_file_exists '$dir/$file'"
}

# issue #633
test_file_with_spaces() {
	init=$($GIT_FTP init)
	# add a file
	file='file with spaces in filename.txt'
	echo "1" > "./$file"
	git add "$file"
	git commit -m "change" > /dev/null 2>&1
	push=$($GIT_FTP push)
	rtrn=$?
	assertEquals 0 $rtrn
}

test_syncroot() {
	syncroot='foo bar'
	mkdir "$syncroot" && echo "test" > "$syncroot/syncroot.txt"
	git add . > /dev/null 2>&1
	git commit -a -m "syncroot test" > /dev/null 2>&1
	init=$($GIT_FTP init --syncroot "$syncroot")
	assertTrue 'test failed: syncroot.txt not there as expected' "remote_file_exists 'syncroot.txt'"
}

test_syncroot_config() {
	syncroot='foo bar'
	mkdir "$syncroot" && echo "test" > "$syncroot/syncroot.txt"
	git add . > /dev/null 2>&1
	git commit -a -m "syncroot test" > /dev/null 2>&1
	git config git-ftp.syncroot "$syncroot"
	init="$($GIT_FTP init)"
	assertTrue 'test failed: syncroot.txt not there as expected' "remote_file_exists 'syncroot.txt'"
}

test_download() {
	skip_without lftp
	$GIT_FTP init > /dev/null
	echo 'foreign content' > external.txt
	$CURL -T external.txt $CURL_URL/ 2> /dev/null
	rtrn=$?
	assertEquals 0 $rtrn
	rm external.txt
	$GIT_FTP download > /dev/null 2>&1
	rtrn=$?
	assertEquals 0 $rtrn
	assertTrue ' external file not downloaded' "[ -r 'external.txt' ]"
}

test_download_insecure() {
	skip_without lftp
	$GIT_FTP init > /dev/null
	echo 'foreign content' > external.txt
	$CURL -T external.txt $CURL_URL/ 2> /dev/null
	rtrn=$?
	assertEquals 0 $rtrn
	rm external.txt
	$GIT_FTP download --insecure  > /dev/null 2>&1
	rtrn=$?
	assertEquals 0 $rtrn
	assertTrue ' external file not downloaded' "[ -r 'external.txt' ]"
}

test_download_untracked() {
	skip_without lftp
	$GIT_FTP init > /dev/null
	echo 'foreign content' | $CURL -T - $CURL_URL/external.txt 2> /dev/null
	touch 'untracked.file'
	$GIT_FTP download > /dev/null 2>&1
	assertEquals $ERROR_GIT $?
	assertFalse ' external file downloaded' "[ -f 'external.txt' ]"
	assertTrue ' untracked file deleted' "[ -r 'untracked.file' ]"
}

test_download_syncroot() {
	skip_without lftp
	mkdir foobar && echo "test" > foobar/syncroot.txt
	git add . > /dev/null 2>&1
	git commit -a -m "syncroot test" > /dev/null 2>&1
	init=$($GIT_FTP init --syncroot foobar)
	echo 'foreign content' > external.txt
	$CURL -T external.txt $CURL_URL/ 2> /dev/null
	rm external.txt
	$GIT_FTP download --syncroot foobar/ > /dev/null 2>&1
	rtrn=$?
	assertEquals 0 $rtrn
	assertFalse ' external file downloaded to git root' "[ -r 'external.txt' ]"
	assertTrue ' external file not downloaded to syncroot' "[ -r 'foobar/external.txt' ]"
}

test_download_dry_run() {
	skip_without lftp
	$GIT_FTP init > /dev/null
	echo 'foreign content' | $CURL -T - $CURL_URL/external.txt 2> /dev/null
	$GIT_FTP download --dry-run > /dev/null 2>&1
	assertEquals 0 $?
	assertTrue ' external file downloaded' "[ ! -e 'external.txt' ]"
}

test_pull() {
	skip_without lftp
	$GIT_FTP init > /dev/null
	echo 'foreign content' > external.txt
	$CURL -T external.txt $CURL_URL/ 2> /dev/null
	rm external.txt
	echo 'own content' > internal.txt
	git add . > /dev/null 2>&1
	git commit -a -m "local modification" > /dev/null 2>&1
	$GIT_FTP pull > /dev/null 2>&1
	rtrn=$?
	assertEquals 0 $rtrn
	assertTrue ' external file not downloaded' "[ -r 'external.txt' ]"
	assertTrue ' external file not listed in commit message' "git log | grep 'external.txt'"
}

test_pull_nothing() {
	skip_without lftp
	$GIT_FTP init > /dev/null
	$GIT_FTP pull > /dev/null 2>&1
	assertEquals 0 $?
}

test_pull_branch() {
	skip_without lftp
	$GIT_FTP init > /dev/null
	echo 'foreign content' > external.txt
	$CURL -T external.txt $CURL_URL/ 2> /dev/null
	rm external.txt
	echo 'own content' > internal.txt
	git add . > /dev/null 2>&1
	git commit -a -m "local modification" > /dev/null 2>&1
	git checkout -b deploy-branch > /dev/null 2>&1
	echo '1' > version.txt
	git add -A .
	git commit -m 'branch modification' > /dev/null 2>&1
	$GIT_FTP pull > /dev/null 2>&1
	rtrn=$?
	assertEquals 0 $rtrn
	assertTrue ' external file not downloaded' "[ -r 'external.txt' ]"
	assertTrue ' version.txt of deploy-branch not found' "[ -r 'version.txt' ]"
	assertEquals '## deploy-branch' "$(git status -sb)"
}

test_pull_no_commit() {
	skip_without lftp
	$GIT_FTP init > /dev/null
	echo 'foreign content' > external.txt
	$CURL -T external.txt $CURL_URL/ 2> /dev/null
	rm external.txt
	echo 'own content' > internal.txt
	git add . > /dev/null 2>&1
	git commit -a -m "local modification" > /dev/null 2>&1
	LOCAL_SHA1=$(git log -n 1 --pretty=format:%H)
	$GIT_FTP pull --no-commit > /dev/null 2>&1
	rtrn=$?
	assertEquals 0 $rtrn
	assertTrue ' external file not downloaded' "[ -r 'external.txt' ]"
	assertEquals $LOCAL_SHA1 $(git log -n 1 --pretty=format:%H)
}

test_pull_no_commit_config() {
	git config git-ftp.no-commit true
	skip_without lftp
	$GIT_FTP init > /dev/null
	echo 'foreign content' > external.txt
	$CURL -T external.txt $CURL_URL/ 2> /dev/null
	rm external.txt
	echo 'own content' > internal.txt
	git add . > /dev/null 2>&1
	git commit -a -m "local modification" > /dev/null 2>&1
	LOCAL_SHA1=$(git log -n 1 --pretty=format:%H)
	$GIT_FTP pull > /dev/null 2>&1
	rtrn=$?
	assertEquals 0 $rtrn
	assertTrue ' external file not downloaded' "[ -r 'external.txt' ]"
	assertEquals $LOCAL_SHA1 $(git log -n 1 --pretty=format:%H)
}

test_pull_no_commit_external_only() {
	skip_without lftp
	$GIT_FTP init > /dev/null
	echo 'foreign content' > external.txt
	$CURL -T external.txt $CURL_URL/ 2> /dev/null
	rm external.txt
	LOCAL_SHA1=$(git log -n 1 --pretty=format:%H)
	out="$($GIT_FTP pull --no-commit 2>&1)"
	rtrn=$?
	assertEquals 0 $rtrn
	assertTrue ' external file not downloaded' "[ -r 'external.txt' ]"
	assertEquals $LOCAL_SHA1 $(git log -n 1 --pretty=format:%H)
	echo "$out" | grep --quiet "Fast-forward"
	assertEquals "Fast-forward commit was performed." 1 $?
}

test_pull_dry_run() {
	skip_without lftp
	$GIT_FTP init > /dev/null
	echo 'foreign content' | $CURL -T - $CURL_URL/external.txt 2> /dev/null
	echo 'own content' > internal.txt
	git add . > /dev/null 2>&1
	git commit -a -m "local modification" > /dev/null 2>&1
	pull=$($GIT_FTP pull --dry-run 2> /dev/null)
	assertEquals 0 $?
	assertTrue ' external file downloaded' "[ ! -e 'external.txt' ]"
	assertFalse "$pull" "echo \"$pull\" | grep 'Last deployment changed to '"
	# TODO: idea: really download files and show `git diff` and `git diff --stat`, then reset
}

test_pull_untracked() {
	skip_without lftp
	$GIT_FTP init > /dev/null
	echo 'foreign content' | $CURL -T - $CURL_URL/external.txt 2> /dev/null
	echo 'own content' > internal.txt
	echo 'internal.txt' >> .gitignore
	git add . > /dev/null 2>&1
	git commit -a -m "ignore some file" > /dev/null 2>&1
	pull=$($GIT_FTP pull 2> /dev/null)
	assertEquals 0 $?
	assertTrue 'internal.txt is missing' "[ -f internal.txt ]"
	assertEquals '' "$(git log -- 'internal.txt')"
}

test_pull_stash() {
	skip_without lftp
	$GIT_FTP init > /dev/null
	echo 'foreign content' | $CURL -T - $CURL_URL/external.txt 2> /dev/null
	echo 'own content' > internal.txt
	git stash -u -q
	pull=$($GIT_FTP pull 2> /dev/null)
	assertEquals 0 $?
	stash_count="$(git stash list | wc -l)"
	stash_count=$((stash_count+0)) # trims whitespaces produced by wc on OSX
	assertEquals 1 "$stash_count"
	assertFalse 'internal.txt appeared' "[ -f internal.txt ]"
	assertEquals '' "$(git log -- 'internal.txt')"
}

test_pull_changedonly() {
	skip_without lftp
	echo 'foreign content' > external.txt
	curl -T external.txt "$CURL_URL/" 2> /dev/null
	rm external.txt
	echo 'own content' > not_modified.txt
	echo 'own content' > locally_modified.txt
	echo 'own content' > locallyremotely_modified.txt
	git add . > /dev/null 2>&1
	git commit -a -m "init" -q
	$GIT_FTP init -n
	echo 'own content local modification' > locally_modified.txt
	echo 'own content\nforeign content' > locallyremotely_modified.txt
	$CURL -s -T "locallyremotely_modified.txt" "$CURL_URL/"
	echo 'local modification\nown content' > locallyremotely_modified.txt
	git add . > /dev/null 2>&1
	git commit -a -m "local modification" -q
	$GIT_FTP pull --changed-only > /dev/null 2>&1
	assertEquals 0 $?
	assertFalse ' external file downloaded' "[ -r 'external.txt' ]"
	assertFalse ' external file listed in commit message' "git log | grep 'external.txt'"
	assertFalse ' not_modified file listed in commit message' "git log | grep 'not_modified.txt'"
	assertFalse ' locally_modified file listed in commit message' "git log | grep 'locally_modified.txt'"
	assertTrue ' locallyremotely_modified file not listed in commit message' "git log | grep 'locallyremotely_modified.txt'"
	lines="$(wc -l < locallyremotely_modified.txt | tr -d ' ')"
	assertEquals ' locallremotely_modified not correctly merged' 3 "$lines"
}

test_snapshot_fail() {
	skip_without lftp
	$GIT_FTP init -n
	$GIT_FTP snapshot -n
	assertEquals $ERROR_USAGE $?
}

test_snapshot() {
	skip_without lftp
	$GIT_FTP init -n
	$CURL -s -Q "-*DELE $REMOTE_PATH/.git-ftp.log" "$REMOTE_BASE_URL" > /dev/null
	$GIT_FTP snapshot -n
	assertEquals 0 $?
}

test_submodule() {
	submodule='sub'
	file='file.txt'
	mkdir "$submodule"
	cd "$submodule"
	touch "$file"
	git init -q
	git add .
	git commit -m 'initial submodule commit' -q
	cd ..
	git submodule -q add "/$submodule" > /dev/null
	git commit -m 'adding submodule' -q
	init=$($GIT_FTP init)
	assertTrue "test failed: $file not there as expected" "remote_file_exists '$submodule/$file'"
}

test_submodule_netrc() {
	submodule='sub'
	file='file.txt'
	mkdir "$submodule"
	cd "$submodule"
	touch "$file"
	git init -q
	git add .
	git commit -m 'initial submodule commit' -q
	cd ..
	git submodule -q add "/$submodule" > /dev/null
	echo "machine $GIT_FTP_HOST login $GIT_FTP_USER password $GIT_FTP_PASSWD" > .netrc
	chmod 600 .netrc
	git add .
	git commit -m 'adding submodule' -q
	# Setting $HOME to look for .netrc file
	init="$(HOME="$(pwd)" $GIT_FTP_CMD init "$GIT_FTP_URL")"
	assertTrue "test failed: $file not there as expected" "remote_file_exists '$submodule/$file'"
}

test_submodule_catchup() {
	submodule='sub'
	file='file.txt'
	mkdir "$submodule"
	cd "$submodule"
	touch "$file"
	git init -q
	git add .
	git commit -m 'initial submodule commit' -q
	cd ..
	git submodule -q add "/$submodule" > /dev/null
	git commit -m 'adding submodule' -q
	catchup=$($GIT_FTP catchup)
	assertTrue "test failed: $submodule/.git-ftp.log not there as expected" "remote_file_exists '$submodule/.git-ftp.log'"
}

test_submodule_syncroot() {
	syncroot='dist'
	submodule="sub"
	submodule_path="$syncroot/sub"
	file='file.txt'
	mkdir -p "$submodule_path"
	cd "$submodule_path"
	touch "$file"
	git init -q
	git add .
	git commit -m 'initial submodule commit' -q
	cd - > /dev/null
	git submodule -q add "./$submodule_path" "$submodule_path" > /dev/null
	git commit -m 'adding submodule' -q
	init="$($GIT_FTP init --syncroot "$syncroot")"
	assertTrue "test failed: $file not there as expected" "remote_file_exists '$submodule/$file'"
}

test_pre_push() {
	# init
	hook=".git/hooks/pre-ftp-push"
	message="pre-ftp-push executed."
	echo "echo '$message'" > "$hook"
	chmod +x "$hook"
	out="$($GIT_FTP init)"
	firstline="$(echo "$out" | head -n 1)"
	assertEquals "$message" "$firstline"

	# push
	echo 'new content' >> 'test 1.txt'
	git rm 'test 2.txt' -q
	git commit -a -m 'new content' -q
	echo 'while read -r -d "" status file; do echo "$status - $file"; done' > "$hook"
	out="$($GIT_FTP push -n)"
	firstline="$(echo "$out" | head -n 1)"
	lastline="$(echo "$out" | tail -n 1)"
	assertEquals "A - test 1.txt" "$firstline"
	assertEquals "D - test 2.txt" "$lastline"

	# push fail
	echo 'new content' >> 'test 1.txt'
	git commit -a -m 'new content' -q
	echo 'exit 1' > "$hook"
	out="$($GIT_FTP push -n)"
	assertEquals $ERROR_HOOK $?
	assertEquals "" "$out"

	# ignore hook
	out="$($GIT_FTP push -n --no-verify)"
	assertEquals 0 $?
	assertEquals "" "$out"
}

test_post_push() {
	# init
	hook=".git/hooks/post-ftp-push"
	message="post-ftp-push executed."
	echo "echo '$message'" > "$hook"
	chmod +x "$hook"
	out="$($GIT_FTP init -n)"
	assertEquals "$message" "$out"
}

test_insecure_defaults_value() {
	out="$($GIT_FTP init -v 2>/dev/null)"
	echo "$out" | grep --quiet "Insecure is '0'"
	assertEquals 0 $?
}

test_insecure_from_config() {
	git config git-ftp.insecure 1
	out="$($GIT_FTP init -v 2>/dev/null)"
	echo "$out" | grep --quiet "Insecure is '1'"
	assertEquals 0 $?
}

test_insecure_from_config_false() {
	git config git-ftp.insecure 0
	out="$($GIT_FTP init -v 2>/dev/null)"
	echo "$out" | grep --quiet "Insecure is '0'"
	assertEquals 0 $?
}

test_insecure_from_config_boolean() {
	git config git-ftp.insecure true
	out="$($GIT_FTP init -v 2>/dev/null)"
	echo "$out" | grep --quiet "Insecure is '1'"
	assertEquals 0 $?
}

test_insecure_from_config_boolean_false() {
	git config git-ftp.insecure false
	out="$($GIT_FTP init -v 2>/dev/null)"
	echo "$out" | grep --quiet "Insecure is '0'"
	assertEquals 0 $?
}

test_insecure_options() {
	out="$($GIT_FTP --insecure init -v 2>/dev/null)"
	echo "$out" | grep --quiet "Insecure is '1'"
	assertEquals 0 $?
}

test_insecure_submodule() {
	submodule='sub'
	file='file.txt'
	mkdir "$submodule"
	cd "$submodule"
	touch "$file"
	git init -q
	git add .
	git commit -m 'initial submodule commit' -q
	cd ..
	git submodule -q add "/$submodule" > /dev/null
	git commit -m 'adding submodule' -q
	out="$($GIT_FTP init --insecure -v 2>/dev/null)"
	echo "$out" | grep --quiet "Insecure is '1'"
	assertEquals 0 $?
	count=$(echo "$out" | grep --count "Insecure is '1'")
	assertEquals 2 $count
}

test_epsv_defaults_value() {
	out="$($GIT_FTP init -v 2>/dev/null)"
	echo "$out" | grep --quiet "Disabling EPSV."
	assertEquals 1 $?
}

test_epsv_from_config() {
	git config git-ftp.disable-epsv 1
	out="$($GIT_FTP init -v 2>/dev/null)"
	echo "$out" | grep --quiet "Disable EPSV is '1'."
	assertEquals 0 $?
}

test_epsv_from_config_false() {
	git config git-ftp.disable-epsv 0
	out="$($GIT_FTP init -v 2>/dev/null)"
	echo "$out" | grep --quiet "Disable EPSV is '1'."
	assertEquals 1 $?
}

test_epsv_from_config_boolean() {
	git config git-ftp.disable-epsv true
	out="$($GIT_FTP init -v 2>/dev/null)"
	echo "$out" | grep --quiet "Disable EPSV is '1'."
	assertEquals 0 $?
}

test_epsv_from_config_boolean_false() {
	git config git-ftp.disable-epsv false
	out="$($GIT_FTP init -v 2>/dev/null)"
	echo "$out" | grep --quiet "Disable EPSV is '1'."
	assertEquals 1 $?
}

test_epsv_options() {
	out="$($GIT_FTP --disable-epsv init -v 2>/dev/null)"
	echo "$out" | grep --quiet "Disable EPSV is '1'."
	assertEquals 0 $?
}

test_post_push_arguments_first() {
	hook=".git/hooks/post-ftp-push"
	echo 'echo "arguments: $1 $2 $3 $4"' > "$hook"
	scope="$GIT_FTP_HOST$GIT_FTP_PORT"
	url="ftp://$GIT_FTP_USER:***@$GIT_FTP_HOST$GIT_FTP_PORT/$REMOTE_PATH/"
	local_commit="$(git log -n 1 --pretty=format:%H)"
	remote_commit=""
	expected="arguments: $scope $url $local_commit $remote_commit"
	chmod +x "$hook"
	out="$($GIT_FTP init -n)"
	rtrn=$?
	assertEquals 0 $rtrn
	assertEquals "$expected" "$out"
}

test_post_push_arguments_repeated() {
	first_commit="$(git log -n 1 --pretty=format:%H)"
	$GIT_FTP init -n
	touch newfile
	git add . > /dev/null 2>&1
	git commit -m 'Second commit' -q
	hook=".git/hooks/post-ftp-push"
	echo 'echo "arguments: $1 $2 $3 $4"' > "$hook"
	scope="$GIT_FTP_HOST$GIT_FTP_PORT"
	url="ftp://$GIT_FTP_USER:***@$GIT_FTP_HOST$GIT_FTP_PORT/$REMOTE_PATH/"
	local_commit="$(git log -n 1 --pretty=format:%H)"
	remote_commit="$first_commit"
	expected="arguments: $scope $url $local_commit $remote_commit"
	chmod +x "$hook"
	out="$($GIT_FTP push -n)"
	rtrn=$?
	assertEquals 0 $rtrn
	assertEquals "$expected" "$out"
}

test_post_push_no_fail() {
	hook=".git/hooks/post-ftp-push"
	echo 'exit 99' > "$hook"
	chmod +x "$hook"
	$GIT_FTP init -n
	rtrn=$?
	assertEquals 0 $rtrn
}

# hostname and date of macOS do not know long options
test_lock_message_without_gnu_tools() {
	skip_without_local_server
	for tool in hostname date; do
		stub_command $tool "case \"\$*\" in *--*) echo 'illegal option -- -' >&2; exit 1 ;; esac; exec $(command -v $tool) \"\$@\""
	done
	echo 'new' > 'denied.txt'
	git add .
	git commit -m 'upload fails and leaves the lock' -q
	out="$(with_stubs $GIT_FTP init -n --lock 2>&1)"
	assertEquals 'errors' 0 "$(echo "$out" | grep -c 'illegal option')"
	lock="$(remote_content git-ftp.lck | tail -n 1)"
	assertTrue "lock message: $lock" "echo '$lock' | grep -qE '@[^ ]+ on [0-9]{4}-[0-9]{2}-[0-9]{2} [0-9:]{8} UTC$'"
}

test_file_becomes_folder() {
	mkdir -p dist/sub
	echo 'file' > 'dist/my thing'
	echo 'file' > dist/sub/deep
	echo 'file' > dist/other
	git add .
	git commit -m 'files' -q
	$GIT_FTP init -n --syncroot dist
	git rm -q 'dist/my thing' dist/sub/deep dist/other
	mkdir -p 'dist/my thing' dist/sub/deep/er
	echo 'new 1' > 'dist/my thing/file'
	echo 'new 2' > dist/sub/deep/er/file
	git add .
	git commit -m 'folders' -q
	push="$($GIT_FTP push --syncroot dist)"
	assertEquals 0 $?
	assertEquals 'new 1' "$(remote_content 'my thing/file')"
	assertEquals 'new 2' "$(remote_content 'sub/deep/er/file')"
	assertFalse 'other file not deleted' "remote_file_exists 'other'"
	assert_output_contains "$push" "[5 of 5] Buffered for delete 'dist/other'."
	# Only the conflicts are deleted before the upload
	assertEquals 'Deleting Uploading Deleting' "$(echo "$push" | grep -o '^Deleting\|^Uploading' | tr '\n' ' ' | sed 's/ $//')"
}

test_unknown_option() {
	git config git-ftp.url "$GIT_FTP_URL"
	for option in --wrong-option --wrong=value -w; do
		out="$($GIT_FTP_CMD init $GIT_FTP_USER_ARG $GIT_FTP_PASSWD_ARG $option 2>&1)"
		assertEquals "$option" $ERROR_MISSING_ARGUMENTS $?
		assertEquals "fatal: Unrecognised option: $option" "$out"
		out="$($GIT_FTP_CMD init $GIT_FTP_USER_ARG $GIT_FTP_PASSWD_ARG $option "$GIT_FTP_URL" 2>&1)"
		assertEquals "$option before the URL" "fatal: Unrecognised option: $option" "$out"
	done
}

test_post_push_not_on_dry_run() {
	printf '#!/bin/sh\necho "post hook"\n' > .git/hooks/post-ftp-push
	chmod +x .git/hooks/post-ftp-push
	assertEquals 'hook called on dry run' 0 "$($GIT_FTP init --dry-run | grep -c 'post hook')"
	assertEquals 'hook not called' 1 "$($GIT_FTP init | grep -c 'post hook')"
}

test_post_push_fail() {
	hook=".git/hooks/post-ftp-push"
	echo 'exit 99' > "$hook"
	chmod +x "$hook"
	$GIT_FTP init -n --enable-post-errors
	rtrn=$?
	assertEquals $ERROR_HOOK $rtrn
}

test_failed_upload_before_successful_one() {
	skip_without_local_server
	$GIT_FTP init -n
	deployed="$(remote_content .git-ftp.log)"
	echo 'new' > 'a denied file.txt'
	echo 'new' > 'z last file.txt'
	git add .
	git commit -m 'two new files' -q
	$GIT_FTP push > /dev/null 2>&1
	assertEquals $ERROR_UPLOAD $?
	assertEquals "$deployed" "$(remote_content .git-ftp.log)"
}

test_hook_options_keep_next_argument() {
	for option in --no-verify --no-post-hooks --enable-post-errors; do
		$GIT_FTP init -n $option --dry-run
		assertEquals "$option" 0 $?
		assertRemoteFileMissing 'test 1.txt'
	done
}

test_branch_option() {
	git checkout -q -b other
	echo 'other' > other.txt
	git add .
	git commit -m 'other branch' -q
	git checkout -q master
	$GIT_FTP init -n --branch=other
	assertRemoteFileExists 'other.txt'
	assertEquals '## master' "$(git status -sb)"
	$GIT_FTP push -n -b master
	assertRemoteFileMissing 'other.txt'
}

# Creates a fake command that is found before the real one.
#
# $1 - command name
# $2 - shell code to run instead
stub_command() {
	mkdir -p "$GIT_PROJECT_PATH/.git/stubs"
	printf '#!/usr/bin/env bash\n%s\n' "$2" > "$GIT_PROJECT_PATH/.git/stubs/$1"
	chmod +x "$GIT_PROJECT_PATH/.git/stubs/$1"
}

with_stubs() {
	PATH="$GIT_PROJECT_PATH/.git/stubs:$PATH" "$@"
}

test_uninstall_man_keeps_other_pages() {
	stub_command mandb 'exit 0'
	mkdir man1
	touch man1/git-ftp.1 man1/other.1
	with_stubs make -s -C "$(dirname "$TESTDIR")" uninstall-man mandir="$GIT_PROJECT_PATH/man1"
	assertEquals 0 $?
	assertFalse 'git-ftp.1 still exists' "[ -e man1/git-ftp.1 ]"
	assertTrue 'other.1 was deleted' "[ -e man1/other.1 ]"
}

test_ftpes_requires_encryption() {
	skip_without_local_server
	user="ftpes-$GIT_PROJECT_NAME"
	$GIT_FTP_CMD init -u "$user" -p secret "ftpes://$GIT_FTP_HOST$GIT_FTP_PORT/$REMOTE_PATH" > /dev/null 2>&1
	assertEquals $ERROR_UPLOAD $?
	assertFalse 'login sent without encryption' "grep '$user' '$GIT_FTP_SERVER_LOG'"
}

test_deployed_sha1_is_no_git_option() {
	target="$GIT_PROJECT_PATH/.git/written-by-server"
	echo "--output=$target" | $CURL -s --ftp-create-dirs -T - "$CURL_URL/.git-ftp.log"
	for action in 'push -f' show log pull; do
		$GIT_FTP $action > /dev/null 2>&1
		assertEquals "$action" $ERROR_DOWNLOAD $?
		assertFalse "$action wrote a file" "[ -e '$target' ]"
	done
}

# A translated Git prints another message if there is nothing to stash.
test_pull_keeps_old_stash_with_translated_git() {
	skip_without lftp
	stub_command git "
		if [ \"\$1 \$2\" = 'stash -u' ] && [ \"\$LC_ALL\" != C ]; then
			$(command -v git) \"\$@\" | sed 's/No local changes to save/Keine lokalen Aenderungen/'
			exit
		fi
		exec $(command -v git) \"\$@\""
	$GIT_FTP init -n
	echo 'old work' > old.txt
	git stash -u -q
	with_stubs $GIT_FTP pull > /dev/null 2>&1
	assertEquals 0 $?
	assertFalse 'old stash was applied' "[ -e old.txt ]"
	assertEquals 1 "$(git stash list | wc -l | tr -d ' ')"
}

test_pull_unknown_commit() {
	skip_without lftp
	unknown='1234567890123456789012345678901234567890'
	echo "$unknown" | $CURL -s --ftp-create-dirs -T - "$CURL_URL/.git-ftp.log"
	$GIT_FTP pull > /dev/null 2>&1
	assertEquals $ERROR_GIT $?
	assertTrue 'local file deleted' "[ -e 'test 1.txt' ]"
	assertEquals 'commit added' 1 "$(git log --oneline | wc -l | tr -d ' ')"
	assertEquals "$unknown" "$(remote_content .git-ftp.log)"
}

test_failed_download() {
	skip_without lftp
	stub_command lftp 'echo partial > partial.txt; exit 1'
	$GIT_FTP init -n
	deployed="$(remote_content .git-ftp.log)"
	git commit --allow-empty -m 'not deployed' -q
	echo 'mine' > untracked.txt
	with_stubs $GIT_FTP pull > /dev/null 2>&1
	assertEquals pull $ERROR_DOWNLOAD $?
	assertEquals "$deployed" "$(remote_content .git-ftp.log)"
	assertEquals '## master ?? untracked.txt' "$(echo $(git status -sb))"
	assertEquals '' "$(git stash list)"
	rm untracked.txt
	with_stubs $GIT_FTP download > /dev/null 2>&1
	assertEquals download $ERROR_DOWNLOAD $?
	git clean -qfd
	$GIT_FTP download --remote-root missing > /dev/null 2>&1
	assertEquals 'missing remote folder' $ERROR_DOWNLOAD $?
	assertTrue 'local file deleted' "[ -e 'test 1.txt' ]"
	$CURL -s -Q "-*DELE $REMOTE_PATH/.git-ftp.log" "$REMOTE_BASE_URL" > /dev/null
	with_stubs $GIT_FTP snapshot > /dev/null 2>&1
	assertEquals snapshot $ERROR_DOWNLOAD $?
}

# There is no SFTP server for the tests. This checks the commands for curl.
test_sftp_delete_command() {
	stub_command curl "
		[ \"\$1\" = --version ] && exec $(command -v curl) --version
		while [ \$# -gt 0 ]; do
			[ \"\$1\" = -K ] && grep -e -Q \"\$2\" >> '$GIT_PROJECT_PATH/.git/commands'
			[ \"\$1\" = -Q ] && echo \"\$2\" >> '$GIT_PROJECT_PATH/.git/commands'
			shift
		done"
	$CURL --version | grep '^Protocols:' | grep -qw sftp || startSkipping
	git rm -q 'test 1.txt'
	git commit -m 'delete' -q
	with_stubs $GIT_FTP_CMD push -n -l -u me -p secret -c HEAD~1 "sftp://example.invalid/www" > /dev/null
	assertEquals 0 $?
	assertEquals '-Q "*rm \"/www/test 1.txt\""
*rm "/www/git-ftp.lck"' "$(cat .git/commands)"
}

test_lock_allows_retry_of_same_commit() {
	skip_without_local_server
	echo 'new' > 'denied.txt'
	git add .
	git commit -m 'upload fails' -q
	$GIT_FTP init -n --lock > /dev/null 2>&1
	assertEquals 'first try' $ERROR_UPLOAD $?
	$GIT_FTP init -n --lock > /dev/null 2>&1
	assertEquals 'second try' $ERROR_UPLOAD $?

	git rm -q denied.txt
	git commit -m 'another commit' -q
	$GIT_FTP init -n --lock > /dev/null 2>&1
	assertEquals 'another commit' $ERROR_REMOTE_LOCKED $?
}

test_file_with_url_and_quote_characters() {
	mkdir special
	for name in '50%20off.txt' '100%.txt' 'what?.txt' 'say "hi".txt' 'back\slash.txt' 'a[1]{b}.txt'; do
		echo 'content' > "special/$name"
	done
	git add .
	git commit -m 'special names' -q
	$GIT_FTP init -n
	assertEquals 0 $?
	assertEquals "$(ls -A special)" "$($CURL -s -l "$CURL_URL/special/" | tr -d '\r')"
	git rm -q -r special
	git commit -m 'delete' -q
	$GIT_FTP push -n
	assertEquals '' "$($CURL -s -l "$CURL_URL/special/")"
}

test_password_with_special_characters() {
	skip_without_local_server
	password="$GIT_PROJECT_NAME é€ \\n%"
	LC_ALL=C.UTF-8 $GIT_FTP_CMD init -u test -p "$password" "$GIT_FTP_URL" > /dev/null 2>&1
	assertTrue 'option' "grep -qxF 'PASS $password' '$GIT_FTP_SERVER_LOG'"
	password="ask $password"
	printf '%s\n' "$password" | LC_ALL=C.UTF-8 $GIT_FTP_CMD init -u test -P "$GIT_FTP_URL" > /dev/null 2>&1
	assertTrue 'prompt' "grep -qxF 'PASS $password' '$GIT_FTP_SERVER_LOG'"
}

# $1 - path of the new submodule
add_submodule() {
	mkdir -p "$1"
	(
		cd "$1"
		echo 'content' > file.txt
		git init -q
		git add .
		git commit -m 'initial submodule commit' -q
	)
	git submodule -q add "./$1" "$1" > /dev/null
	git commit -m "adding submodule $1" -q
}

test_several_submodules() {
	add_submodule 'dist/one'
	add_submodule 'dist/my lib'
	$GIT_FTP catchup -n --syncroot dist
	assertEquals 0 $?
	assertRemoteFileExists 'one/.git-ftp.log'
	assertRemoteFileExists 'my lib/.git-ftp.log'

	(cd 'dist/my lib' && echo 'new' > new.txt && git add . && git commit -m 'new file' -q)
	git commit -a -m 'update submodule' -q
	$GIT_FTP push -n --syncroot dist
	assertEquals 0 $?
	assertRemoteFileExists 'my lib/new.txt'
}

test_failure_restores_branch() {
	git checkout -q -b other
	echo 'new' > denied.txt
	git add .
	git commit -m 'upload fails' -q
	git checkout -q master

	$GIT_FTP init -n -b missing-branch 2> /dev/null
	assertEquals 'missing branch' $ERROR_GIT $?

	echo 'exit 1' > .git/hooks/pre-ftp-push
	chmod +x .git/hooks/pre-ftp-push
	$GIT_FTP init -n -b other
	assertEquals 'hook' $ERROR_HOOK $?
	assertEquals 'hook' '## master' "$(git status -sb)"
	rm .git/hooks/pre-ftp-push

	skip_without_local_server
	mkdir .git/tmp
	TMPDIR="$GIT_PROJECT_PATH/.git/tmp" $GIT_FTP init -n -b other > /dev/null 2>&1
	assertEquals 'upload' $ERROR_UPLOAD $?
	assertEquals 'upload' '## master' "$(git status -sb)"
	assertEquals 'temporary files' '' "$(ls .git/tmp)"
}

test_run_from_subdirectory() {
	add_submodule 'dist/lib'
	git config -f .git-ftp-config git-ftp.syncroot dist
	git config -f .git-ftp-config git-ftp.deployedsha1file deployed.txt
	git add .
	git commit -m 'config file' -q
	cd 'dir 1'
	$GIT_FTP init -n
	assertEquals 0 $?
	cd ..
	assertRemoteFileExists 'deployed.txt'
	assertRemoteFileExists 'lib/file.txt'
	assertRemoteFileMissing 'test 1.txt'
}

test_password_not_in_process_list() {
	skip_without lftp
	for tool in curl lftp; do
		stub_command $tool "
			ps -ww -eo args= | grep '$GIT_PROJECT_NAME' | grep '[:, ]$GIT_FTP_PASSWD' >> '$GIT_PROJECT_PATH/.git/leaks'
			echo $tool >> '$GIT_PROJECT_PATH/.git/calls'
			exec $(command -v $tool) \"\$@\""
	done
	git config git-ftp.user "$GIT_FTP_USER"
	git config git-ftp.password "$GIT_FTP_PASSWD"
	add_submodule 'sub'
	for action in 'init --lock' catchup show pull; do
		with_stubs $GIT_FTP_CMD $action "$GIT_FTP_URL" > /dev/null 2>&1
		assertEquals "$action" 0 $?
	done
	git rm -q 'test 1.txt'
	git commit -m 'delete' -q
	with_stubs $GIT_FTP_CMD push -n "$GIT_FTP_URL"
	assertEquals 'curl lftp' "$(echo $(sort -u .git/calls))"
	assertEquals '' "$(cat .git/leaks)"
}

test_interrupt_removes_temporary_files() {
	stub_command curl "
		[ \"\$1\" = --version ] && exec $(command -v curl) --version
		ls '$GIT_PROJECT_PATH/.git/tmp' >> '$GIT_PROJECT_PATH/.git/seen'
		kill -s \$SIGNAL \$PPID"
	mkdir .git/tmp
	for SIGNAL in INT TERM; do
		export SIGNAL
		TMPDIR="$GIT_PROJECT_PATH/.git/tmp" with_stubs $GIT_FTP show > /dev/null 2>&1
		assertTrue "$SIGNAL: no temporary files seen" "[ -s .git/seen ]"
		assertEquals "$SIGNAL" '' "$(ls .git/tmp)"
		rm .git/seen
	done
}

test_push_link_replaced_by_file() {
	ln -s 'test 1.txt' page.txt
	git add .
	git commit -m 'link' -q
	$GIT_FTP init -n
	rm page.txt
	echo 'a real file' > page.txt
	git add .
	git commit -m 'file' -q
	$GIT_FTP push -n
	assertEquals 'a real file' "$(remote_content page.txt)"
}

test_options_with_value() {
	for option in -b --branch --syncroot -c --commit -p --passwd --password-command --cacert --key --pubkey --remote-root -x --proxy; do
		$GIT_FTP_CMD init $option 2> /dev/null
		assertEquals "$option without value" $ERROR_MISSING_ARGUMENTS $?
		$GIT_FTP_CMD init $option --dry-run 2> /dev/null
		assertEquals "$option before another option" $ERROR_MISSING_ARGUMENTS $?
	done
	$GIT_FTP_CMD init -n --user="$GIT_FTP_USER" --passwd="$GIT_FTP_PASSWD" --key=a=b --pubkey=c \
		--cacert=d --syncroot='dir 1' --remote-root="$REMOTE_PATH" "$REMOTE_BASE_URL"
	assertEquals 0 $?
	assertRemoteFileExists 'test 1.txt'
	assertRemoteFileMissing 'test 2.txt'
}

test_keychain_option() {
	stub_command uname 'echo Darwin'
	stub_command security "echo \"\$@\" > '$GIT_PROJECT_PATH/.git/security'; echo 'password: \"$GIT_FTP_PASSWD\"' >&2"
	with_stubs $GIT_FTP_CMD init -n -u "$GIT_FTP_USER" -k account@keyhost "$GIT_FTP_URL"
	assertEquals 0 $?
	assertEquals 'find-internet-password -a account -s keyhost -g' "$(cat .git/security)"
}

test_options_override_boolean_config() {
	git config git-ftp.insecure 0
	git config git-ftp.disable-epsv 0
	out="$($GIT_FTP init -v --insecure --disable-epsv 2> /dev/null)"
	assertTrue 'insecure' "echo \"$out\" | grep -q \"Insecure is '1'\""
	assertTrue 'disable-epsv' "echo \"$out\" | grep -q \"Disable EPSV is '1'\""
}

test_add_scope_without_protocol() {
	$GIT_FTP_CMD add-scope testing 'john:pw@example.com/www'
	assertEquals 'example.com/www' "$(git config git-ftp.testing.url)"
	assertEquals 'john' "$(git config git-ftp.testing.user)"
	assertEquals 'pw' "$(git config git-ftp.testing.password)"
}

disabled_test_file_named_dash() {
	echo "foobar" > -
	assertTrue 'test failed: file named - not there as expected' "[ -f '$GIT_PROJECT_PATH/-' ]"
	git add . > /dev/null 2>&1
	git commit -a -m "file named - test" > /dev/null 2>&1
	init=$($GIT_FTP init)
	rtrn=$?
	assertEquals 0 $rtrn
}

remote_file_exists() {
	local file="$1"
	$CURL "$CURL_URL/$(encode_spaces "$file")" --head > /dev/null
}

remote_content() {
	$CURL -s "$CURL_URL/$(encode_spaces "$1")"
}

# Some tests need the faults or the command log of tests/ftpserver.py
skip_without_local_server() {
	[ -n "$GIT_FTP_SERVER_LOG" ] || startSkipping
}

encode_spaces() {
	echo "$1" | sed 's/ /%20/g'
}

remote_file_equals() {
	local file="$1"
	local remote="$2"
	[ -z "$remote" ] && remote="$file"
	$CURL -s "$CURL_URL/$(encode_spaces "$remote")" | diff - -- "$file" > /dev/null
}

assertRemoteFileExists() {
	local file="$1"
	assertTrue " File '$file' does not exist on remote." "remote_file_exists '$file'"
}

assertRemoteFileMissing() {
	local file="$1"
	assertFalse " File '$file' exists on remote." "remote_file_exists '$file'"
}

assertContains() {
	assertTrue "Could not find expression: $1\nTested: $2" "echo \"$2\" | grep '$1'"
}

skip_without() {
	command -v $1 > /dev/null || startSkipping
}

# Git for Windows running with Wine doesn't handle unicode well.
# Unicode filenames don't work on Windows at the moment.
# - `sort -u` thinks that 'a' equals 'ä' and therefore omits 'ä'.
# - `curl` fails to open files with unicode in their name bagder/curl#345
supports_unicode() {
	count="$(printf 'a\nä\n' | sort -u | wc -l)"
	count=$((count+0)) # trims whitespaces produced by wc on OSX
	test "$count" = "2"
}

abs_dirname() {
	# Some systems don't know the `realpath` command and `readlink -f` doesn't work on OSX ...
	# use workaround from http://stackoverflow.com/a/3572105
	(cd "$(dirname "$1")" && echo "$PWD")
}

# load and run shUnit2
TESTDIR="$(abs_dirname "$0")"
. $TESTDIR/shunit2-2.1.6/src/shunit2
