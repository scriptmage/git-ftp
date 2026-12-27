#!/usr/bin/env python3
"""Small FTP server for the tests. Never expose it to a network.

Usage: ftpserver.py ROOT PORT_FILE LOG_FILE

It listens on a free port of 127.0.0.1, writes the port number to PORT_FILE and
every received command to LOG_FILE. The login is test / secret.

Faults are triggered by the name of an uploaded file:
  *denied*    the upload is refused with 553
  *dropconn*  the server cuts the connection in the middle of the upload
TLS is always refused.
"""
import os
import posixpath
import shutil
import socket
import socketserver
import sys
import threading
import time

USER, PASSWORD = "test", "secret"
ROOT, PORT_FILE, LOG_FILE = (os.path.abspath(p) for p in sys.argv[1:4])
LOG_LOCK = threading.Lock()


class Handler(socketserver.StreamRequestHandler):
    # Without this, two short replies in a row take 40 ms
    disable_nagle_algorithm = True

    def reply(self, text):
        self.wfile.write(os.fsencode(text) + b"\r\n")

    def local(self, arg):
        """Map a remote path to a local one; normpath keeps it inside ROOT."""
        self.remote = posixpath.normpath(posixpath.join("/", self.cwd, arg))
        self.remote = "/" + self.remote.lstrip("/")
        return os.path.join(ROOT, self.remote.lstrip("/"))

    def open_data(self):
        conn, _ = self.listener.accept()
        self.listener.close()
        return conn

    def send_data(self, data):
        self.reply("150 go")
        with self.open_data() as conn:
            conn.sendall(data)
        self.reply("226 done")

    def listing(self, path, names_only):
        lines = []
        names = sorted(os.listdir(path)) if os.path.isdir(path) else [path]
        for name in names:
            st = os.stat(os.path.join(path, name))
            is_dir = os.path.isdir(os.path.join(path, name))
            stamp = time.strftime("%b %d %H:%M", time.gmtime(st.st_mtime))
            mode = "drwxr-xr-x" if is_dir else "-rw-r--r--"
            name = os.path.basename(name)
            lines.append(name if names_only else
                         "%s 1 ftp ftp %d %s %s" % (mode, st.st_size, stamp, name))
        return b"".join(os.fsencode(line) + b"\r\n" for line in lines)

    def handle(self):
        self.cwd, self.authenticated, user = "/", False, ""
        self.reply("220 test server")
        for raw in self.rfile:
            line = os.fsdecode(raw).rstrip("\r\n")
            with LOG_LOCK, open(LOG_FILE, "ab") as log:
                log.write(os.fsencode(line) + b"\n")
            cmd, _, arg = line.partition(" ")
            cmd = cmd.upper()
            if cmd == "USER":
                user = arg
                self.reply("331 password please")
            elif cmd == "PASS":
                self.authenticated = (user, arg) == (USER, PASSWORD)
                self.reply("230 ok" if self.authenticated else "530 wrong login")
            elif cmd == "QUIT":
                self.reply("221 bye")
                return
            elif cmd in ("AUTH", "FEAT"):
                self.reply("500 not supported")
            elif not self.authenticated:
                self.reply("530 log in first")
            else:
                try:
                    if self.command(cmd, arg) is False:
                        return
                except OSError as error:
                    self.reply("550 %s" % error.strerror)

    def command(self, cmd, arg):
        if cmd == "PWD":
            self.reply('257 "%s"' % self.cwd)
        elif cmd == "CWD":
            if os.path.isdir(self.local(arg)):
                self.cwd = self.remote
                self.reply("250 ok")
            else:
                self.reply("550 no such directory")
        elif cmd in ("TYPE", "NOOP", "OPTS"):
            self.reply("200 ok")
        elif cmd == "REST":
            self.reply("350 ok" if arg == "0" else "502 not supported")
        elif cmd in ("EPSV", "PASV"):
            self.listener = socket.create_server(("127.0.0.1", 0))
            port = self.listener.getsockname()[1]
            if cmd == "EPSV":
                self.reply("229 ok (|||%d|)" % port)
            else:
                self.reply("227 ok (127,0,0,1,%d,%d)" % divmod(port, 256))
        elif cmd in ("LIST", "NLST"):
            words = [w for w in arg.split(" ") if not w.startswith("-")]
            self.send_data(self.listing(self.local(" ".join(words)), cmd == "NLST"))
        elif cmd == "RETR":
            with open(self.local(arg), "rb") as source:
                self.send_data(source.read())
        elif cmd == "STOR":
            return self.store(arg)
        elif cmd == "SIZE":
            path = self.local(arg)
            if os.path.isdir(path):
                self.reply("550 not a file")
            else:
                self.reply("213 %d" % os.path.getsize(path))
        elif cmd == "MDTM":
            stamp = time.gmtime(os.path.getmtime(self.local(arg)))
            self.reply("213 " + time.strftime("%Y%m%d%H%M%S", stamp))
        elif cmd == "DELE":
            os.remove(self.local(arg))
            self.reply("250 deleted")
        elif cmd == "MKD":
            os.mkdir(self.local(arg))
            self.reply("257 created")
        elif cmd == "RMD":
            os.rmdir(self.local(arg))
            self.reply("250 removed")
        else:
            self.reply("500 unknown command")

    def store(self, arg):
        path = self.local(arg)
        if "denied" in os.path.basename(path):
            self.listener.close()
            self.reply("553 denied")
            return True
        with open(path, "wb") as target:
            self.reply("150 go")
            with self.open_data() as conn:
                if "dropconn" in os.path.basename(path):
                    conn.recv(1)
                    self.connection.shutdown(socket.SHUT_RDWR)
                    return False
                with conn.makefile("rb") as source:
                    shutil.copyfileobj(source, target)
        self.reply("226 done")
        return True


class Server(socketserver.ThreadingTCPServer):
    daemon_threads = True
    request_queue_size = 50


if __name__ == "__main__":
    with Server(("127.0.0.1", 0), Handler) as server:
        with open(PORT_FILE + ".tmp", "w") as port_file:
            port_file.write(str(server.server_address[1]))
        os.rename(PORT_FILE + ".tmp", PORT_FILE)
        server.serve_forever()
