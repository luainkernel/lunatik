/*
* SPDX-FileCopyrightText: (c) 2026-2027 Ring Zero Desenvolvimento de Software LTDA
* SPDX-License-Identifier: MIT OR GPL-2.0-only
*/

#include "vmlinux.h"
#include <bpf/bpf_helpers.h>

extern int bpf_luatc_run(char *key, size_t key__sz, struct __sk_buff *skb,
		void *arg, size_t arg__sz) __ksym;

static char runtime[] = "tests/tc/nonlinear";

int const TC_ACT_OK = 0;
int const TC_ACT_SHOT = 2;

/* tells the callback which call this is: nonlinear.lua lists the same stages in this order */
enum stage { UNPULLED = 1, PULLED, SHRUNK, GROWN };

/* bound is data_end - data as the program reads it for each call */
struct argument {
	__u32 stage;
	__u32 bound;
};

static __always_inline int run(struct __sk_buff *skb, enum stage stage)
{
	struct argument argument = {.stage = stage, .bound = (long)skb->data_end - (long)skb->data};

	return bpf_luatc_run(runtime, sizeof(runtime), skb, &argument, sizeof(argument));
}

SEC("classifier")
int test_tc_nonlinear(struct __sk_buff *skb)
{
	int ret;

	run(skb, UNPULLED);
	if (bpf_skb_pull_data(skb, skb->len) < 0)
		return TC_ACT_OK;

	ret = run(skb, PULLED);
	if (ret == TC_ACT_SHOT) { /* the callback shrank the packet */
		run(skb, SHRUNK); /* the callback grows the packet back */
		run(skb, GROWN);
	}
	return ret < 0 ? TC_ACT_OK : ret;
}

char _license[] SEC("license") = "Dual MIT/GPL";

