#!/usr/bin/python3 -I
import ctypes as c
import datetime
import errno
import os
import signal
import struct
import sys
import time

ROOT = '/Applications/Claude.app/'
MAIN = ROOT + 'Contents/MacOS/Claude'
LOG = os.path.expanduser('~/Library/Logs/claude-sleep-guard.log')
uid = os.getuid()
lib = c.CDLL('/usr/lib/libproc.dylib', use_errno=True)
bsd = struct.Struct('=12I48s6IQQ')  # Darwin proc_bsdinfo
clock = time.monotonic

def log(message):
    stamp = datetime.datetime.now().astimezone().isoformat(timespec='milliseconds')
    with open(LOG, 'a') as out:
        print(f'[{stamp}] run={os.getpid()} {message}', file=out)

def info(pid):
    buf = c.create_string_buffer(bsd.size)
    c.set_errno(0)
    n = lib.proc_pidinfo(pid, 3, c.c_uint64(0), buf, len(buf))
    if n != len(buf):
        if not n and c.get_errno() == errno.ESRCH:
            return None
        raise OSError(c.get_errno() or errno.EIO, f'proc_pidinfo pid={pid} size={n}')
    data = bsd.unpack(buf.raw)
    if data[3] != pid or data[5] != uid or data[1] == 5:  # zombie
        return None
    return data[-2:]

def identity(pid):
    start = info(pid)
    if not start:
        return None
    buf = c.create_string_buffer(4096)
    c.set_errno(0)
    if lib.proc_pidpath(pid, buf, len(buf)) <= 0:
        code = c.get_errno()
        if code == errno.ESRCH or info(pid) != start:
            return None
        raise OSError(code or errno.EIO, f'proc_pidpath pid={pid}')
    path = os.fsdecode(buf.value)
    if path.startswith(ROOT) and os.path.realpath(path).startswith(ROOT) and info(pid) == start:
        return start, path

def scan():
    pids = (c.c_int * 65536)()
    c.set_errno(0)
    n = lib.proc_listpids(4, uid, pids, c.sizeof(pids))
    if n <= 0 or n >= c.sizeof(pids) or n % 4 or os.getpid() not in pids[:n//4]:
        raise OSError(c.get_errno() or errno.EIO, 'incomplete PID enumeration')
    found = {}
    for pid in pids[:n//4]:
        if pid > 1:
            item = identity(pid)
            if item:
                found[pid] = item
    return found

def send(pid, item, sig):
    if identity(pid) != item:
        log(f'SKIP changed or gone pid={pid}')
        return
    try:
        os.kill(pid, sig)
    except OSError as exc:
        log(f'{sig.name} failed pid={pid} errno={exc.errno}')
    else:
        log(f'{sig.name} sent pid={pid}')

def wait_until(deadline):
    while True:
        left = scan()
        delay = deadline - clock()
        if not left or delay <= 0:
            return left
        time.sleep(min(.10, delay))

def main():
    begin = clock()
    log('SLEEP hook entered')
    group = scan()
    if not group:
        log('IDLE Claude not running remaining=0')
        return 0
    mains = [pid for pid, item in group.items() if item[1] == MAIN]
    log(f'MAIN={mains} all={sorted(group)}')
    deadline = clock() + 3
    for pid in mains:
        send(pid, group[pid], signal.SIGTERM)
    for pid, item in wait_until(deadline).items():
        send(pid, item, signal.SIGKILL)
    left = wait_until(clock() + .6)
    if not left:
        time.sleep(.08)
        left = scan()
    if left:
        log(f'FAILED remaining={sorted(left)} exit=1 errno={errno.EBUSY}')
        return 1
    log(f'SUCCESS remaining=0 elapsed_ms={int((clock()-begin)*1000)}')
    return 0

if __name__ == '__main__':
    try:
        sys.exit(main())
    except Exception as exc:
        log(f'ERROR unverified exit=2 {exc!r}')
        sys.exit(2)
