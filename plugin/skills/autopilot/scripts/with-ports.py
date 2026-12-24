#!/usr/bin/env python3
"""Run a command with 19 TCP ports protected by a guard listener."""
import os
import random
import signal
import socket
import subprocess
import sys


def ephemeral_range():
    if sys.platform == "darwin":
        output = subprocess.check_output([
            "/usr/sbin/sysctl", "-n", "net.inet.ip.portrange.first", "net.inet.ip.portrange.last"])
    else:
        with open("/proc/sys/net/ipv4/ip_local_port_range") as ranges:
            output = ranges.read()
    return sorted(map(int, output.split()))


def candidates(low, high):
    # Avoid Chromium-blocked ports, common services and Docker's random host ports.
    guards = [p for start, end in ((10100, 32767), (61000, 65535))
              for p in range(start, end + 1 - 19, 20)
              if p + 19 < low or p > high]
    random.shuffle(guards)
    return guards


def reserve(guards):
    for port in guards:
        guard = socket.socket()
        try:
            guard.bind(("127.0.0.1", port))
            guard.listen()
            for number in range(port + 1, port + 20):
                for address in ("127.0.0.1", "0.0.0.0"):
                    with socket.socket() as probe:
                        probe.bind((address, number))
            return guard
        except OSError:
            guard.close()
    raise OSError("no free block of 19 ports")


def main():
    try:
        guard = reserve(candidates(*ephemeral_range()))
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        print("ERROR environment: with-ports:", error, file=sys.stderr)
        return 125

    with guard:
        os.environ["ALICE_PORT_BASE"] = str(guard.getsockname()[1] + 1)
        try:
            child = subprocess.Popen(sys.argv[1:], close_fds=True)
        except OSError as error:
            print("with-ports:", error, file=sys.stderr)
            return 127 if isinstance(error, FileNotFoundError) else 126
        for sig in (signal.SIGTERM, signal.SIGINT, signal.SIGHUP, signal.SIGQUIT):
            signal.signal(sig, lambda number, frame: child.send_signal(number))
        status = child.wait()
        return status if status >= 0 else 128 - status


if __name__ == "__main__":
    sys.exit(main())
