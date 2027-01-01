/*
* SPDX-FileCopyrightText: (c) 2026-2027 Ashwani Kumar Kamal <ashwanikamal.im421@gmail.com>
* SPDX-License-Identifier: MIT OR GPL-2.0-only
*/

/***
* Linux Traffic Control (TC) integration.
* This library allows Lua scripts to interact with the kernel's TC subsystem.
* It enables TC/eBPF programs to call Lua functions for packet processing,
* traffic shaping, filtering, and policy enforcement, providing a flexible
* way to implement custom networking logic in Lua at the ingress and egress
* layers of network stack.
*
* The primary mechanism involves a TC program calling the `bpf_luatc_run`
* kfunc, which in turn invokes a Lua callback function previously registered
* using `tc.attach()`.
*
* The module registers its kfunc through BTF: it needs a kernel built with `CONFIG_DEBUG_INFO_BTF`
* and a build made after `make btf_install`. Without the module BTF it loads with its kfunc
* unregistered, logging `missing module BTF`, and an eBPF program that calls the kfunc fails to
* load. An eBPF program written in C is loaded apart, with bpftool, as a SCHED_CLS (`classifier`)
* program that declares `bpf_luatc_run` as a `__ksym`; a
* [program file](https://luainkernel.github.io/luaebpf/topics/08-luaebpf.md.html#calls-into-a-kernel-lua-runtime)
* calls it through `lunatik.runtime(script):run(...)`, and `lunatik run --dev` loads and attaches it
* beside the runtime, as
* [examples/sniclassify](https://github.com/luainkernel/lunatik/blob/master/examples/sniclassify) does.
* @module tc
*/

#define pr_fmt(fmt) KBUILD_MODNAME ": " fmt
#include <linux/bpf.h>
#include <linux/btf.h>
#include <linux/btf_ids.h>
#include <net/pkt_cls.h>

#include <lunatik.h>

#include "luadata.h"
#include "luakfunc.h"
#include "luaskb.h"

LUAKFUNC_START();

typedef struct luatc_ctx_s {
	struct __sk_buff *skb;
	void             *arg;
	size_t            arg__sz;
	lunatik_object_t *skb_obj;
	lunatik_object_t *argument;
	int              cb;
} luatc_ctx_t;

static const lunatik_class_t luatc_class;

LUNATIK_PRIVATECHECKER(luatc_ctx_check, luatc_ctx_t *, &luatc_class,
	luaL_argcheck(L, private->skb != NULL, ix, "ctx is not set");
);

/***
* TC callback context, valid only while the callback runs.
* It is handed to the callback registered with `tc.attach`; its methods raise
* once the callback returns.
* @type tc_ctx
*/

/***
* Returns the packet object for the current TC context.
* @function tc_ctx:skb
* @treturn skb
*/
static int luatc_skb(lua_State *L)
{
	luatc_ctx_t *ctx = luatc_ctx_check(L, 1);
	lunatik_getregistry(L, ctx->skb_obj);
	return 1;
}

/***
* Returns the argument data buffer passed from eBPF.
* @function tc_ctx:argument
* @treturn data argument buffer
*/
static int luatc_argument(lua_State *L)
{
	luatc_ctx_t *ctx = luatc_ctx_check(L, 1);
	lunatik_getregistry(L, ctx->argument);
	return 1;
}

static const luaL_Reg luatc_mt[] = {
	{"__gc", lunatik_deleteobject},
	{"skb", luatc_skb},
	{"argument", luatc_argument},
	{NULL, NULL}
};

static void luatc_release(void *private)
{
	luatc_ctx_t *lctx = (luatc_ctx_t *)private;
	if (lctx->skb_obj)
		luaskb_close(lctx->skb_obj);
	if (lctx->argument)
		luadata_close(lctx->argument);
}

static const lunatik_class_t luatc_class = {
	.name    = "tc.ctx",
	.methods = luatc_mt,
	.release = luatc_release,
	.opt     = LUNATIK_OPT_SOFTIRQ | LUNATIK_OPT_SINGLE,
	.owner   = THIS_MODULE,
};

static inline void luatc_handler_cleanup(luatc_ctx_t *lctx)
{
	luaskb_clear(lctx->skb_obj);
	luadata_clear(lctx->argument);
	lctx->skb = NULL;
}

static int luatc_handler(lua_State *L, luatc_ctx_t *ctx)
{
	luatc_ctx_t *lctx = luakfunc_getctx(L);
	int ret = 0;

	if (lctx == NULL)
		return -1;

	struct sk_buff *skb = (struct sk_buff *)ctx->skb;

	luaskb_reset(lctx->skb_obj, skb);

	lctx->skb     = ctx->skb;
	lctx->arg     = ctx->arg;
	lctx->arg__sz = ctx->arg__sz;
	luadata_reset(lctx->argument, lctx->arg, lctx->arg__sz, LUADATA_OPT_KEEP);

	ret = luakfunc_action(L, lctx->cb, TC_ACT_UNSPEC, TC_ACT_VALUE_MAX);
	luatc_handler_cleanup(lctx);
	return ret;
}

__bpf_kfunc int bpf_luatc_run(char *key, size_t key__sz, struct __sk_buff *skb, void *arg__nullable, size_t arg__sz)
{
	int action = -1;

	luatc_ctx_t ctx = {
		.skb     = skb,
		.arg     = arg__nullable,
		.arg__sz = arg__nullable != NULL ? arg__sz : 0, /* the verifier checks no size beside a NULL */
	};

	LUAKFUNC_RUN(key, key__sz, luatc_handler, action, &ctx);
	return action;
}

LUAKFUNC_END();

LUAKFUNC_DEFINE_SET(tc, bpf_luatc_run);

/***
* Unregisters the Lua callback function associated with the current Lunatik runtime.
* After calling this, `bpf_luatc_run` calls targeting this runtime invoke no Lua function:
* they log `no callback attached`, return `-1` and leave the verdict to the eBPF program.
* It may be called from the callback, whose verdict still applies to the packet at hand.
* @function detach
* @treturn nil
* @usage
*   tc.detach()
* @within tc
*/
static int luatc_detach(lua_State *L)
{
	luatc_ctx_t *lctx = luakfunc_findctx(L);

	if (lctx == NULL)
		return 0;

	luakfunc_unbind(L, &lctx->cb);
	luakfunc_detach(L, lctx, skb_obj);
	luakfunc_detach(L, lctx, argument);
	return 0;
}

/***
* Registers a Lua callback function to be invoked by a TC/eBPF program.
* When a TC program calls the `bpf_luatc_run` kfunc, Lunatik will execute
* the registered Lua `callback` associated with the current Lunatik runtime.
* The runtime must be softirq, `lunatik run -c softirq <script>`.
*
* The `bpf_luatc_run` kfunc is called from an eBPF program with the following signature:
* `int bpf_luatc_run(char *key, size_t key__sz, struct __sk_buff *sk_buff, void *arg, size_t arg__sz)`
*
* - `key`: A string identifying the Lunatik runtime: the script path under `/lib/modules/lua`
*   without its `.lua` extension, as given to `lunatik run` (e.g. "examples/sniclassify/sni").
*   This key is used to look up the runtime in Lunatik's internal table of active runtimes.
* - `key_sz`: Length of the key string (including the null terminator).
* - `sk_buff`: The TC metadata context (`struct __sk_buff *`).
* - `arg`: A pointer to arbitrary data passed from eBPF to Lua. NULL, whatever `arg_sz`, gives the
*   callback an empty argument.
* - `arg_sz`: The size of the `arg` data.
*
* In the callback, a packet is never linearized: the verifier keeps the program's packet pointers
* across a kfunc, and linearizing can move the packet out from under them. Of a non-linear one, such
* as a locally sent TCP segment or a GRO-merged one, `skb:data()` returns a read only view of a copy,
* and `skb:copy()`, `skb:resize()` and `skb:checksum()`, which would linearize it, raise instead. A
* program whose callback writes, copies, resizes or sums it calls `bpf_skb_pull_data(skb, skb->len)`
* before `bpf_luatc_run`, after which the verifier has it reload its packet pointers. For the same
* reason a packet whose head a clone shares, as a packet socket's on ingress, is not unshared:
* `skb:data()` returns a read only view of it, and `skb:resize()` and `skb:checksum()` raise "skb is
* not writable". The same `bpf_skb_pull_data` gives the packet a head of its own.
*
* A `skb:resize()` in the callback moves the packet's end, and `skb->data_end` reads the new one from
* then on. The verifier keeps the program's registers across a kfunc, so a packet pointer or a bounds
* check from before `bpf_luatc_run` still holds the old end: after the call, the program reads
* `skb->data` and `skb->data_end` again.
*
* @function attach
* @tparam function callback Lua function to call. It receives one argument:
*
*   `ctx`: A `tc_ctx` context object used to inspect the packet.
*
*   It returns the verdict, a value of `linux.tc.action`, which `bpf_luatc_run`
*   returns to the eBPF program. When it returns nothing or nil, or raises,
*   `bpf_luatc_run` returns `-1` and the verdict is left to the eBPF program; a value
*   that is not a TC action is logged as `invalid action` and answered the same way.
*   `bpf_luatc_run` also returns `-1` whenever the callback does not run, as when no script
*   runs under `key`, or the script is still loading, is stopping or is already running
*   on the program's CPU.
* @treturn nil
* @raise `runtime context mismatch` outside a softirq runtime; `not allowed while the runtime
*   closes` from a finalizer that runs at its close; or if internal setup fails.
* @usage
*   -- Lua script my_tc_handler.lua, run with `lunatik run -c softirq my_tc_handler`
*   local tc = require("tc")
*   local action = require("linux.tc").action
*
*   local function my_traffic_shaper(ctx)
*     local skb = ctx:skb()
*     print("Packet received, size:", #skb)
*     return action.OK
*   end
*   tc.attach(my_traffic_shaper)
*
*   -- In eBPF C code, to call the above Lua function:
*   -- char rt_key[] = "my_tc_handler"; // the script name without .lua
*   -- int verdict = bpf_luatc_run(rt_key, sizeof(rt_key), skb, NULL, 0);
* @see skb
* @see data
* @within tc
*/
static int luatc_attach(lua_State *L)
{
	lunatik_checkruntime(L, luatc_class.name, LUNATIK_OPT_SOFTIRQ);
	luaL_checktype(L, 1, LUA_TFUNCTION); /* callback */
	luatc_detach(L); /* re-attaching replaces the previous callback */

	lunatik_object_t *object = lunatik_newobject(L, &luatc_class, sizeof(luatc_ctx_t), LUNATIK_OPT_NONE);
	luatc_ctx_t *ctx = (luatc_ctx_t *)object->private;

	luakfunc_attach(L, ctx, skb_obj, luaskb_attach, true);
	luakfunc_attach(L, ctx, argument, luadata_new, LUNATIK_OPT_SINGLE);

	luakfunc_bind(L, 1, &ctx->cb);
	return 0;
}

static const luaL_Reg luatc_lib[] = {
	{"attach", luatc_attach},
	{"detach", luatc_detach},
	{NULL, NULL}
};

LUAKFUNC_NEWLIB(tc, luatc_lib, &luatc_class);

LUAKFUNC_INIT(tc, BPF_PROG_TYPE_SCHED_CLS);

LUAKFUNC_EXIT(tc);

module_init(luatc_init);
module_exit(luatc_exit);
MODULE_LICENSE("Dual MIT/GPL");
MODULE_VERSION(LUNATIK_RELEASE);
MODULE_AUTHOR("Ashwani Kumar Kamal <ashwanikamal.im421@gmail.com>");
MODULE_DESCRIPTION("Lunatik interface to Traffic Control");

