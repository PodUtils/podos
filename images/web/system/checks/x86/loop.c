// SPDX-License-Identifier: 0BSD
int run(void)
{
    volatile unsigned value = 1;
    for (unsigned i = 0; i < 500000; ++i)
        value = value * 1664525U + 1013904223U;
    return value == 3544800801U ? 42 : 1;
}
