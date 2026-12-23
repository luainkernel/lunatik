/*
* SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
* SPDX-License-Identifier: MIT OR GPL-2.0-only
*/

#include "vmlinux.h"
#include <bpf/bpf_helpers.h>

extern int bpf_luatc_run(char *key, size_t key__sz, struct __sk_buff *skb,
		void *arg, size_t arg__sz) __ksym;

static char runtime[] = "tests/tc/kept";

int const TC_ACT_OK = 0;

SEC("classifier")
int test_tc_kept(struct __sk_buff *skb)
{
	__u32 arg = 0; /* Linux 7.0 refuses a program that passes the kfunc NULL */
	int ret = bpf_luatc_run(runtime, sizeof(runtime), skb, &arg, sizeof(arg));
	return ret < 0 ? TC_ACT_OK : ret;
}

char _license[] SEC("license") = "Dual MIT/GPL";

