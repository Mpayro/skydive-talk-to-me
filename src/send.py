"""Send one stdin line to the explicitly enabled local background receiver."""

import argparse
import os
from pathlib import Path
import socket
import stat
import sys
import unicodedata


def main(args=None, stream=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--directory", type=Path, default=Path.home() / ".skydive-talk")
    options = parser.parse_args(args)
    stream = sys.stdin if stream is None else stream
    try:
        line = stream.readline(4098)
        if line.endswith("\n"):
            line = line[:-1]
            if line.endswith("\r"):
                line = line[:-1]
        if not line.strip() or len(line) > 700 or any(
            unicodedata.category(char) == "Cc" for char in line
        ):
            raise ValueError("Use one line with at most 350 text characters plus tags")
        data = line.encode("utf-8")
        path = options.directory / "text.sock"
        if len(data) > 4096 or len(os.fsencode(path)) >= 104:
            raise ValueError("The sentence or local socket path is too long")
        folder_info = options.directory.lstat()
        socket_info = path.lstat()
        if (not stat.S_ISDIR(folder_info.st_mode) or folder_info.st_uid != os.getuid()
                or stat.S_IMODE(folder_info.st_mode) != 0o700
                or not stat.S_ISSOCK(socket_info.st_mode) or socket_info.st_uid != os.getuid()
                or stat.S_IMODE(socket_info.st_mode) != 0o600):
            raise ValueError("The local delivery folder or socket has unsafe permissions")
        with socket.socket(socket.AF_UNIX, socket.SOCK_DGRAM) as sender:
            sender.settimeout(1)
            sender.sendto(data, str(path))
        return 0
    except (OSError, ValueError) as error:
        message = str(error) if isinstance(error, ValueError) else "Background delivery is unavailable; enable it in the app"
        print(message, file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
