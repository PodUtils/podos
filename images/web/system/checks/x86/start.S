// SPDX-License-Identifier: 0BSD
.text
.global _start
_start:
#ifdef __x86_64__
    call run
    mov %eax, %edi
    mov $60, %eax
    syscall
#elif defined(__aarch64__)
    bl run
    mov x8, #93
    svc #0
#else
#error Unsupported target
#endif
