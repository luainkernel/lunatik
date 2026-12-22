/*
* SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
* SPDX-License-Identifier: MIT OR GPL-2.0-only
*/

#include "vmlinux.h"
#include <bpf/bpf_helpers.h>

extern int bpf_luaxdp_run(char *key, size_t key__sz, struct xdp_md *ctx,
		void *arg, size_t arg__sz) __ksym;

static char runtime[] = "tests/xdp/kept";

SEC("xdp")
int test_xdp_kept(struct xdp_md *ctx)
{
	__u32 arg = 0; /* Linux 7.0 refuses a program that passes the kfunc NULL */
	int ret = bpf_luaxdp_run(runtime, sizeof(runtime), ctx, &arg, sizeof(arg));
	return ret < 0 ? XDP_PASS : ret;
}

char _license[] SEC("license") = "Dual MIT/GPL";

