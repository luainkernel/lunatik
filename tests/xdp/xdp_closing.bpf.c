/*
* SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
* SPDX-License-Identifier: MIT OR GPL-2.0-only
*/

#include "vmlinux.h"
#include <bpf/bpf_helpers.h>

extern int bpf_luaxdp_run(char *key, size_t key__sz, struct xdp_md *ctx,
		void *arg, size_t arg__sz) __ksym;

static char runtime[] = "tests/xdp/closing";

SEC("xdp")
int test_xdp_closing(struct xdp_md *ctx)
{
	__u32 arg = 0;
	int ret = bpf_luaxdp_run(runtime, sizeof(runtime), ctx, &arg, sizeof(arg));
	/* any other negative value passes, so an errno the kfunc let through answers the ping */
	return ret == -1 ? XDP_DROP : XDP_PASS;
}

char _license[] SEC("license") = "Dual MIT/GPL";

