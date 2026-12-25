// SPDX-License-Identifier: 0BSD
// Lost wake-ups between the CPU of LKL and a virtio device (patches/0004).
//
// The device side is the code of liblkl.a: virtio_process_queue(). The driver
// side is virtqueue_kick_prepare() of drivers/virtio/virtio_ring.c. In each
// round the driver adds a request and reads avail_event, while the device
// writes avail_event and reads the index of the driver again. When neither
// side sees the other, no kick comes and the request waits for ever.
//
//   virtio-race [ROUNDS [weak]]
//
// "weak" gives the driver a barrier for the compiler only, which virtio_mb()
// of LKL was without include/asm/barrier.h of the patch.
// Prints "virtio-race: ROUNDS rounds, N kicks lost".
// Exit codes: 0 none lost, 1 one was lost.
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <lkl.h>
#include <lkl_host.h>
#include <lkl/linux/virtio_ring.h>
#include "virtio.h"

#define NUM 256
// The queue of virtio.c, which keeps the type to itself.
struct queue {
	uint32_t num_max, num, ready, max_merge_len;
	struct lkl_vring_desc *desc;
	struct lkl_vring_avail *avail;
	struct lkl_vring_used *used;
	uint16_t last_avail_idx, last_used_idx_signaled;
};

static struct lkl_vring_desc desc[NUM];
static uint64_t availmem[NUM], usedmem[NUM * 2];
static struct lkl_vring_avail *avail = (void *)availmem;
static struct lkl_vring_used *used = (void *)usedmem;
static struct queue q = { .num_max = NUM, .num = NUM, .ready = 1 };
static char byte;
static volatile unsigned int go_kick, done_kick;

#define rd16(p) __atomic_load_n((uint16_t *)(p), __ATOMIC_RELAXED)
#define wr16(p, v) __atomic_store_n((uint16_t *)(p), v, __ATOMIC_RELAXED)

// Each request is answered at once, as in the devices of LKL.
static int enqueue(struct virtio_dev *dev, int n, struct virtio_req *req)
{
	virtio_req_complete(req, 1);
	return 0;
}
static struct virtio_dev_ops ops = { .enqueue = enqueue };
static struct virtio_dev dev = { .queue = (void *)&q, .ops = &ops };

// The device: it processes the queue when it is told to.
static void *device(void *arg)
{
	unsigned int seen = 0;

	for (;;) {
		unsigned int g;

		while ((g = __atomic_load_n(&go_kick, __ATOMIC_ACQUIRE)) == seen)
			;
		if (g == ~0u)
			return NULL;
		seen = g;
		virtio_process_queue(&dev, 0);
		__atomic_store_n(&done_kick, g, __ATOMIC_RELEASE);
	}
}

int main(int argc, char **argv)
{
	uint16_t *avail_event = (uint16_t *)&used->ring[NUM];
	int weak = argc > 2 && !strcmp(argv[2], "weak");
	long kicks = 0;
	uint16_t idx = 0;
	unsigned int gen = 0;
	pthread_t t;
	long i, rounds;

	rounds = argc > 1 ? atol(argv[1]) : 1000000;
	q.desc = desc, q.avail = avail, q.used = used;
	for (i = 0; i < NUM; i++) {
		desc[i].addr = (uintptr_t)&byte;
		desc[i].len = 1;
		avail->ring[i] = i;
	}
	pthread_create(&t, NULL, device, NULL);
	for (i = 0; i < rounds; i++) {
		volatile int spin;
		uint16_t old;
		int need;

		// One request, and the device starts on it.
		wr16(&avail->idx, ++idx);
		__atomic_store_n(&go_kick, ++gen, __ATOMIC_RELEASE);
		for (spin = i % 200; spin > 0; spin--)
			;
		// A second request beside it.
		old = idx;
		wr16(&avail->idx, ++idx);
		if (weak)
			__asm__ volatile("" ::: "memory");
		else
			__atomic_thread_fence(__ATOMIC_SEQ_CST);
		need = lkl_vring_need_event(rd16(avail_event), idx, old);
		while (__atomic_load_n(&done_kick, __ATOMIC_ACQUIRE) != gen)
			;
		// The device has stopped. A request is left and no kick is due.
		if (rd16(&used->idx) != idx && !need)
			kicks++;
		// Go on with an empty queue.
		if (rd16(&used->idx) != idx) {
			__atomic_store_n(&go_kick, ++gen, __ATOMIC_RELEASE);
			while (__atomic_load_n(&done_kick, __ATOMIC_ACQUIRE) != gen)
				;
		}
	}
	__atomic_store_n(&go_kick, ~0u, __ATOMIC_RELEASE);
	pthread_join(t, NULL);
	printf("virtio-race: %ld rounds, %ld kicks lost\n", rounds, kicks);
	return kicks > 0;
}
