#!/usr/bin/env python3
"""Run a command with 19 TCP ports protected by a guard listener."""
import os
import random
import re
import shutil
import signal
import socket
import struct
import subprocess
import sys


def ephemeral_range():
    if sys.platform == "darwin":
        output = subprocess.check_output([
            "/usr/sbin/sysctl", "-n", "net.inet.ip.portrange.first", "net.inet.ip.portrange.last"])
    elif sys.platform == "win32":
        # The labels are localized. The last two numbers are the first port and the port count.
        output = subprocess.check_output(["netsh", "int", "ipv4", "show", "dynamicport", "tcp"])
        first, count = map(int, re.findall(rb"\d+", output)[-2:])
        return [first, first + count - 1]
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


def stop_descendants_on_exit():
    """Windows has no process group signals. Join a job that stops every descendant when this process ends."""
    import ctypes
    from ctypes import wintypes

    kernel32 = ctypes.WinDLL("kernel32", use_last_error=True)
    kernel32.CreateJobObjectW.restype = kernel32.GetCurrentProcess.restype = wintypes.HANDLE
    job = wintypes.HANDLE(kernel32.CreateJobObjectW(None, None))
    limits = bytearray(144)  # JOBOBJECT_EXTENDED_LIMIT_INFORMATION on 64-bit Windows
    struct.pack_into("<I", limits, 16, 0x2000)  # LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE
    # The system closes the only job handle when this process ends, however it ends.
    if not (job and kernel32.SetInformationJobObject(job, 9, (ctypes.c_char * 144).from_buffer(limits), 144)
            and kernel32.AssignProcessToJobObject(job, wintypes.HANDLE(kernel32.GetCurrentProcess()))):
        raise ctypes.WinError(ctypes.get_last_error())


def main():
    try:
        if sys.platform == "win32":
            stop_descendants_on_exit()
        guard = reserve(candidates(*ephemeral_range()))
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        print("ERROR environment: with-ports:", error, file=sys.stderr)
        return 125

    with guard:
        os.environ["ALICE_PORT_BASE"] = str(guard.getsockname()[1] + 1)
        try:
            # Windows would search System32, which can hold the WSL bash, before PATH.
            child = subprocess.Popen(sys.argv[1:], executable=shutil.which(sys.argv[1]) if sys.platform == "win32" else None, close_fds=True)
        except OSError as error:
            print("with-ports:", error, file=sys.stderr)
            return 127 if isinstance(error, FileNotFoundError) else 126
        if sys.platform != "win32":
            for sig in (signal.SIGTERM, signal.SIGINT, signal.SIGHUP, signal.SIGQUIT):
                signal.signal(sig, lambda number, frame: child.send_signal(number))
        status = child.wait()
        return status if status >= 0 else 128 - status


if __name__ == "__main__":
    sys.exit(main())
