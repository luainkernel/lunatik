/*
* SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
* SPDX-License-Identifier: MIT OR GPL-2.0-only
*/

#include "vmlinux.h"
#include <bpf/bpf_helpers.h>

extern int bpf_luatc_run(char *key, size_t key__sz, struct __sk_buff *skb,
		void *arg, size_t arg__sz) __ksym;

static char runtime[] = "tests/tc/resend";

int const TC_ACT_OK = 0;
int const TC_ACT_SHOT = 2;

SEC("classifier")
int test_tc_resend(struct __sk_buff *skb)
{
	__u32 arg = 0;
	int ret = bpf_luatc_run(runtime, sizeof(runtime), skb, &arg, sizeof(arg));

	if (ret == -1)
		return TC_ACT_OK;
	/* cls_bpf reads a code it does not know as TC_ACT_UNSPEC, which lets the frame out */
	return ret < 0 ? TC_ACT_SHOT : ret;
}

char _license[] SEC("license") = "Dual MIT/GPL";

