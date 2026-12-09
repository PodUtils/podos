# T-062 work in progress

* filter.c: a draft of the host seccomp filter of the ptrace stub (not in a patch yet, not built).
* kernels/linux/boot/check.sh: a draft check of the Seccomp line of the stub.

Next: make filter.c a kernel patch (0026) for uml.env, rename its PT_ macros (they clash with the glibc PT_ macros), build uml, run the boot check, prove an injected remap_file_pages kills the stub.
