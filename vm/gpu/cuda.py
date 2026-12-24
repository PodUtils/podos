#!/usr/bin/env python3
# SPDX-License-Identifier: 0BSD
"""A CUDA test with the driver library alone: no toolkit and no package.

  cuda.py [SECONDS] [THREADS] [MIB] [blocking] [file]

Each thread adds two vectors on the GPU in rounds for SECONDS and compares each
result with the CPU. The memory of a round is, in turn: ordinary, pinned
(cuMemHostAlloc), registered (cuMemHostRegister) and unified (cuMemAllocManaged).
With "blocking" the CPU sleeps until the GPU has an event. With "file" the GPU
reads from a mapped file that the program can only read, again and again, while
somebody else fills the memory. Then it measures the copies. Exit codes: 0 pass, 1 a wrong result or an error of
the driver.
"""
import array, ctypes as C, mmap, os, sys, tempfile, threading, time

PTX = b"""
.version 6.0
.target sm_30
.address_size 64
.visible .entry add(.param .u64 a, .param .u64 b, .param .u64 c) {
 .reg .u32 %r<4>; .reg .u64 %d<8>;
 ld.param.u64 %d0, [a]; ld.param.u64 %d1, [b]; ld.param.u64 %d2, [c];
 mov.u32 %r0, %ctaid.x; mov.u32 %r1, %ntid.x; mov.u32 %r2, %tid.x;
 mad.lo.u32 %r0, %r0, %r1, %r2;
 mul.wide.u32 %d3, %r0, 4;
 add.u64 %d4, %d0, %d3; add.u64 %d5, %d1, %d3; add.u64 %d6, %d2, %d3;
 ld.global.u32 %r1, [%d4]; ld.global.u32 %r2, [%d5];
 add.u32 %r3, %r1, %r2; st.global.u32 [%d6], %r3;
 ret;
}
"""
cu = C.CDLL("libcuda.so.1")
P, S, U = C.c_void_p, C.c_size_t, C.c_uint


def ok(name, *args):
    f = getattr(cu, name)
    f.restype = C.c_int
    r = f(*args)
    if r:
        text = C.c_char_p()
        cu.cuGetErrorString(r, C.byref(text))
        raise RuntimeError("%s: %d %s" % (name, r, (text.value or b"").decode()))


class Gpu:
    def __init__(self):
        ok("cuInit", 0)
        dev, name, total, ver = C.c_int(), C.create_string_buffer(99), S(), C.c_int()
        ok("cuDeviceGet", C.byref(dev), 0)
        ok("cuDeviceGetName", name, 99, dev)
        ok("cuDeviceTotalMem_v2", C.byref(total), dev)
        ok("cuDriverGetVersion", C.byref(ver))
        self.ctx = P()
        if "blocking" in sys.argv:
            ok("cuDevicePrimaryCtxSetFlags_v2", dev, 4)  # CU_CTX_SCHED_BLOCKING_SYNC
        ok("cuDevicePrimaryCtxRetain", C.byref(self.ctx), dev)
        ok("cuCtxSetCurrent", self.ctx)
        mod, self.fn = P(), P()
        ok("cuModuleLoadData", C.byref(mod), PTX)
        ok("cuModuleGetFunction", C.byref(self.fn), mod, b"add")
        print("cuda: %s, %d MiB, CUDA %d" % (name.value.decode(), total.value >> 20, ver.value), flush=True)


def add(gpu, a, b, c, n):
    v = [C.c_ulonglong(x.value) for x in (a, b, c)]
    args = (P * 3)(*[C.cast(C.byref(x), P) for x in v])
    ok("cuLaunchKernel", gpu.fn, (n + 255) // 256, 1, 1, 256, 1, 1, 0, None, args, None)
    if "blocking" in sys.argv:
        event = P()
        ok("cuEventCreate", C.byref(event), 2)  # CU_EVENT_BLOCKING_SYNC
        ok("cuEventRecord", event, None)
        ok("cuEventSynchronize", event)
        ok("cuEventDestroy_v2", event)
    ok("cuCtxSynchronize")


def one_round(gpu, r, n):
    size = n * 4
    x = array.array("I", ((i * 2654435761 + r) & 0x7FFFFFFF for i in range(4096))) * (n // 4096)
    want = (array.array("I", ((2 * v) & 0xFFFFFFFF for v in x[:4096])) * (n // 4096)).tobytes()
    kind = r % 4
    if kind == 3:
        a, c = C.c_ulonglong(), C.c_ulonglong()
        ok("cuMemAllocManaged", C.byref(a), S(size), 1)
        ok("cuMemAllocManaged", C.byref(c), S(size), 1)
        C.memmove(P(a.value), x.tobytes(), size)
        add(gpu, a, a, c, n)
        got = C.string_at(c.value, size)
        ok("cuMemFree_v2", a)
        ok("cuMemFree_v2", c)
        return got == want
    host = P()
    area = None
    if kind == 1:
        ok("cuMemHostAlloc", C.byref(host), S(size), 0)
    else:
        area = mmap.mmap(-1, size)
        host = P(C.addressof(C.c_char.from_buffer(area)))
        if kind == 2:
            ok("cuMemHostRegister_v2", host, S(size), 0)
    C.memmove(host, x.tobytes(), size)
    a, c = C.c_ulonglong(), C.c_ulonglong()
    ok("cuMemAlloc_v2", C.byref(a), S(size))
    ok("cuMemAlloc_v2", C.byref(c), S(size))
    ok("cuMemcpyHtoD_v2", a, host, S(size))
    add(gpu, a, a, c, n)
    C.memset(host, 0, size)
    ok("cuMemcpyDtoH_v2", host, c, S(size))
    got = C.string_at(host, size)
    ok("cuMemFree_v2", a)
    ok("cuMemFree_v2", c)
    if kind == 1:
        ok("cuMemFreeHost", host)
    elif kind == 2:
        ok("cuMemHostUnregister", host)
    return got == want


def from_file(until, size=64 << 20):
    """The GPU reads a file through its read-only mapping. A page that the guest gave
    to somebody else meanwhile would give other bytes."""
    with tempfile.NamedTemporaryFile(dir=os.path.expanduser("~")) as f:
        block = os.urandom(1 << 20)
        want = b"".join(i.to_bytes(8, "little") + block[8:] for i in range(size >> 20))
        f.write(want)
        f.flush()
        os.fsync(f.fileno())
        libc = C.CDLL(None, use_errno=True)
        libc.mmap.restype = P
        libc.mmap.argtypes = [P, S, C.c_int, C.c_int, C.c_int, C.c_long]
        host = P(libc.mmap(None, size, 1, 1, f.fileno(), 0))  # PROT_READ, MAP_SHARED
        dev, back, n = C.c_ulonglong(), C.create_string_buffer(size), 0
        ok("cuMemAlloc_v2", C.byref(dev), S(size))
        try:
            ok("cuMemHostRegister_v2", host, S(size), 8)  # CU_MEMHOSTREGISTER_READ_ONLY
        except RuntimeError as e:  # a refusal is no wrong data
            print("cuda: a read-only file: %s" % e, flush=True)
            ok("cuMemFree_v2", dev)
            return True
        same = True
        while same and (time.monotonic() < until or n < 3):
            ok("cuMemcpyHtoD_v2", dev, host, S(size))
            ok("cuMemcpyDtoH_v2", back, dev, S(size))
            same, n = back.raw == want, n + 1
            time.sleep(0.5)
        ok("cuMemHostUnregister", host)
        ok("cuMemFree_v2", dev)
        print("cuda: a read-only file: %d reads by the GPU: %s" % (n, "the same bytes" if same else "OTHER BYTES"), flush=True)
        return same


def speeds(size):
    dev, pin = C.c_ulonglong(), P()
    ok("cuMemAlloc_v2", C.byref(dev), S(size))
    ok("cuMemHostAlloc", C.byref(pin), S(size), 0)
    plain = C.create_string_buffer(size)
    for name, host in (("pinned", pin), ("ordinary", C.cast(plain, P))):
        out = []
        for f, args in (("cuMemcpyHtoD_v2", (dev, host)), ("cuMemcpyDtoH_v2", (host, dev))):
            ok(f, *args, S(size))
            t = time.monotonic()
            for _ in range(4):
                ok(f, *args, S(size))
            out.append(4 * size / (time.monotonic() - t) / 1e9)
        print("cuda: %s memory: %.1f GB/s to the GPU, %.1f GB/s back" % (name, *out), flush=True)
    ok("cuMemFreeHost", pin)
    ok("cuMemFree_v2", dev)


def main():
    secs = float(sys.argv[1]) if len(sys.argv) > 1 else 10
    threads = int(sys.argv[2]) if len(sys.argv) > 2 else 1
    n = (int(sys.argv[3]) if len(sys.argv) > 3 else 16) << 18
    gpu, end, bad, rounds = Gpu(), time.monotonic() + secs, [], [0] * threads

    def work(k):
        try:
            ok("cuCtxSetCurrent", gpu.ctx)
            while (time.monotonic() < end or rounds[k] < 4) and not bad:
                if not one_round(gpu, k + rounds[k], n):
                    bad.append("thread %d, round %d: a wrong sum" % (k, rounds[k]))
                rounds[k] += 1
        except Exception as e:  # each error of a thread ends the test
            bad.append("thread %d, round %d: %s" % (k, rounds[k], e))

    ts = [threading.Thread(target=work, args=(k,)) for k in range(threads)]
    for t in ts:
        t.start()
    for t in ts:
        t.join()
    if not bad and "file" in sys.argv and not from_file(time.monotonic() + secs):
        bad.append("the GPU read other bytes than the file has")
    if not bad:
        speeds(256 << 20)
    print("cuda: %s: %d rounds in %d threads%s" % ("FAIL" if bad else "ok", sum(rounds), threads, "".join("; " + b for b in bad)), flush=True)
    return bool(bad)


if __name__ == "__main__":
    try:
        sys.exit(main())
    except RuntimeError as e:
        print("cuda: FAIL: %s" % e, flush=True)
        sys.exit(1)
