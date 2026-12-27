Testing Environment
===================

The easiest way needs only Python 3. It starts a private FTP server, runs the tests and stops the server:

```sh
./run-local.sh                 # all tests
./run-local.sh test_pull       # only the named tests
TEST_TIMEOUT=10 ./run-local.sh # stop each test after 10 seconds, default 60
```

You can also use another FTP server.
Two binaries for linux and osx are in this directory. The linux binary was compiled on a Debian 7 Wheezy system with:

```sh
wget https://security.appspot.com/downloads/vsftpd-3.0.3.tar.gz
tar xzf vsftpd-3.0.3.tar.gz
cd vsftpd-3.0.3
make
```

The tests need full permissions to create, read and delete directories and files.
You can provide the account data via environment variables.

```sh
GIT_FTP_HOST=localhost
GIT_FTP_PORT=:2121	# the colon `:` is important
GIT_FTP_ROOT=test_dir
GIT_FTP_USER=kate
GIT_FTP_PASSWD=s3cret
export GIT_FTP_HOST
export GIT_FTP_PORT
export GIT_FTP_ROOT
export GIT_FTP_USER
export GIT_FTP_PASSWD
```

Run the unit tests by executing `make`.

```sh
make
```

If you don't have [lftp] installed, the test will leave a bunch of test directories on the server.
They are all named like git-ftp-XXXX.
You should delete them.

[lftp]: http://lftp.yar.ru/
