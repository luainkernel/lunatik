/*
* SPDX-FileCopyrightText: (c) 2024-2026 Ring Zero Desenvolvimento de Software LTDA
* SPDX-License-Identifier: MIT OR GPL-2.0-only
*/

/***
* eXpress Data Path (XDP) integration.
* This library allows Lua scripts to interact with the kernel's XDP subsystem.
* It enables XDP/eBPF programs to call Lua functions for packet processing,
* providing a flexible way to implement custom packet handling logic in Lua
* at a very early stage in the network stack.
*
* The primary mechanism involves an XDP program calling the `bpf_luaxdp_run`
* kfunc, which in turn invokes a Lua callback function previously registered
* using `xdp.attach`.
*
* The module registers its kfunc through BTF: it needs a kernel built with `CONFIG_DEBUG_INFO_BTF`
* and a build made after `make btf_install`. Without the module BTF it loads with its kfunc
* unregistered, logging `missing module BTF`, and an eBPF program that calls the kfunc fails to
* load. An eBPF program written in C is loaded apart, with bpftool, as an XDP program that declares
* `bpf_luaxdp_run` as a `__ksym`; a
* [program file](https://luainkernel.github.io/luaebpf/topics/08-luaebpf.md.html#calls-into-a-kernel-lua-runtime)
* calls it through `lunatik.runtime(script):run(...)`, and `lunatik run --dev` loads and attaches it
* beside the runtime, as
* [examples/filter](https://github.com/luainkernel/lunatik/blob/master/examples/filter) does.
* @module xdp
*/

#define pr_fmt(fmt) KBUILD_MODNAME ": " fmt
#include <linux/bpf.h>
#include <linux/btf.h>
#include <linux/btf_ids.h>
#include <net/xdp.h>

#include <lunatik.h>

#include "luadata.h"
#include "luakfunc.h"

LUAKFUNC_START();

typedef struct luaxdp_ctx_s {
	struct xdp_buff  *xdp;
	void             *arg;
	size_t            arg__sz;
	lunatik_object_t *packet;
	lunatik_object_t *argument;
	int              cb;
} luaxdp_ctx_t;

static const lunatik_class_t luaxdp_class;

LUNATIK_PRIVATECHECKER(luaxdp_ctx_check, luaxdp_ctx_t *, &luaxdp_class,
	luaL_argcheck(L, private->xdp != NULL, ix, "ctx is not set");
);

/***
* XDP callback context, valid only while the callback runs.
* It is handed to the callback registered with `xdp.attach`; its methods raise
* once the callback returns.
* @type xdp_ctx
*/

/***
* Returns the packet data buffer for the current XDP context.
* @function xdp_ctx:packet
* @treturn data packet buffer
*/
static int luaxdp_packet(lua_State *L)
{
	luaxdp_ctx_t *ctx = luaxdp_ctx_check(L, 1);
	lunatik_getregistry(L, ctx->packet);
	return 1;
}

/***
* Returns the argument data buffer passed from eBPF.
* @function xdp_ctx:argument
* @treturn data argument buffer
*/
static int luaxdp_argument(lua_State *L)
{
	luaxdp_ctx_t *ctx = luaxdp_ctx_check(L, 1);
	lunatik_getregistry(L, ctx->argument);
	return 1;
}

/***
* Returns the index of the device the packet arrived on, the `ingress_ifindex` of `struct xdp_md`.
* @function xdp_ctx:ingress
* @treturn integer network interface index
*/
LUNATIK_INTEGERGETTER(luaxdp_ingress, luaxdp_ctx_check, private->xdp->rxq->dev->ifindex);

/***
* Returns the index of the receive queue the packet arrived on, the `rx_queue_index` of `struct xdp_md`.
* @function xdp_ctx:queue
* @treturn integer receive queue index
*/
LUNATIK_INTEGERGETTER(luaxdp_queue, luaxdp_ctx_check, private->xdp->rxq->queue_index);

static const luaL_Reg luaxdp_mt[] = {
	{"__gc", lunatik_deleteobject},
	{"packet", luaxdp_packet},
	{"argument", luaxdp_argument},
	{"ingress", luaxdp_ingress},
	{"queue", luaxdp_queue},
	{NULL, NULL}
};

static void luaxdp_release(void *private)
{
	luaxdp_ctx_t *lctx = (luaxdp_ctx_t *)private;
	if (lctx->packet)
		luadata_close(lctx->packet);
	if (lctx->argument)
		luadata_close(lctx->argument);
}

static const lunatik_class_t luaxdp_class = {
	.name    = "xdp.ctx",
	.methods = luaxdp_mt,
	.release = luaxdp_release,
	.opt     = LUNATIK_OPT_SOFTIRQ | LUNATIK_OPT_SINGLE,
	.owner   = THIS_MODULE,
};

static inline void luaxdp_handler_cleanup(luaxdp_ctx_t *lctx)
{
	luadata_clear(lctx->packet);
	luadata_clear(lctx->argument);
	lctx->xdp = NULL;
}

static int luaxdp_handler(lua_State *L, luaxdp_ctx_t *ctx)
{
	luaxdp_ctx_t *lctx = luakfunc_getctx(L);
	int ret = 0;

	if (lctx == NULL)
		return -1;

	lctx->xdp     = ctx->xdp;
	lctx->arg     = ctx->arg;
	lctx->arg__sz = ctx->arg__sz;
	luadata_reset(lctx->packet, lctx->xdp->data, lctx->xdp->data_end - lctx->xdp->data, LUADATA_OPT_KEEP);
	luadata_reset(lctx->argument, lctx->arg, lctx->arg__sz, LUADATA_OPT_KEEP);

	ret = luakfunc_action(L, lctx->cb, XDP_ABORTED, XDP_REDIRECT);
	luaxdp_handler_cleanup(lctx);
	return ret;
}

__bpf_kfunc int bpf_luaxdp_run(char *key, size_t key__sz, struct xdp_md *xdp_ctx, void *arg__nullable, size_t arg__sz)
{
	int action = -1;

	luaxdp_ctx_t ctx = {
		.xdp     = (struct xdp_buff *)xdp_ctx,
		.arg     = arg__nullable,
		.arg__sz = arg__nullable != NULL ? arg__sz : 0, /* the verifier checks no size beside a NULL */
	};

	LUAKFUNC_RUN(key, key__sz, luaxdp_handler, action, &ctx);
	return action;
}

LUAKFUNC_END();

LUAKFUNC_DEFINE_SET(xdp, bpf_luaxdp_run);

/***
* Unregisters the Lua callback function associated with the current Lunatik runtime.
* After calling this, `bpf_luaxdp_run` calls targeting this runtime invoke no Lua function:
* they log `no callback attached`, return `-1` and leave the verdict to the eBPF program.
* It may be called from the callback, whose verdict still applies to the packet at hand.
* @function detach
* @treturn nil
* @usage
*   xdp.detach()
* @within xdp
*/
static int luaxdp_detach(lua_State *L)
{
	luaxdp_ctx_t *lctx = luakfunc_findctx(L);

	if (lctx == NULL)
		return 0;

	luakfunc_unbind(L, &lctx->cb);
	luakfunc_detach(L, lctx, packet);
	luakfunc_detach(L, lctx, argument);
	return 0;
}

/***
* Registers a Lua callback function to be invoked by an XDP/eBPF program.
* When an XDP program calls the `bpf_luaxdp_run` kfunc, Lunatik will execute
* the registered Lua `callback` associated with the current Lunatik runtime.
* The runtime must be softirq, `lunatik run -c softirq <script>`.
*
* The `bpf_luaxdp_run` kfunc is called from an eBPF program with the following signature:
* `int bpf_luaxdp_run(char *key, size_t key_sz, struct xdp_md *xdp_md, void *arg, size_t arg_sz)`
*
* - `key`: A string identifying the Lunatik runtime: the script path under `/lib/modules/lua`
*   without its `.lua` extension, as given to `lunatik run` (e.g. "examples/filter/sni").
*   This key is used to look up the runtime in Lunatik's internal table of active runtimes.
* - `key_sz`: Length of the key string (including the null terminator).
* - `xdp_md`: The XDP metadata context (`struct xdp_md *`).
* - `arg`: A pointer to arbitrary data passed from eBPF to Lua. NULL, whatever `arg_sz`, gives the
*   callback an empty argument.
* - `arg_sz`: The size of the `arg` data.
*
* @function attach
* @tparam function callback Lua function to call. It receives one argument:
*
*   `ctx`: An `xdp_ctx` context object used to inspect the packet.
*
*   It returns the verdict, a value of `linux.xdp.action`, which `bpf_luaxdp_run`
*   returns to the eBPF program. When it returns nothing or nil, or raises,
*   `bpf_luaxdp_run` returns `-1` and the verdict is left to the eBPF program; a value
*   that is not an XDP action is logged as `invalid action` and answered the same way.
*   `bpf_luaxdp_run` also returns `-1` whenever the callback does not run, as when no script
*   runs under `key`, or the script is still loading, is stopping or is already running
*   on the program's CPU.
* @treturn nil
* @raise `runtime context mismatch` outside a softirq runtime; `not allowed while the runtime
*   closes` from a finalizer that runs at its close; or if internal setup fails.
* @usage
*   -- Lua script my_xdp_handler.lua, run with `lunatik run -c softirq my_xdp_handler`
*   local xdp = require("xdp")
*   local action = require("linux.xdp").action
*
*   local function my_packet_processor(ctx)
*     local pkt = ctx:packet()
*     print("Packet received, size:", #pkt)
*     return action.PASS
*   end
*   xdp.attach(my_packet_processor)
*
*   -- In eBPF C code, to call the above Lua function:
*   -- char rt_key[] = "my_xdp_handler"; // the script name without .lua
*   -- int verdict = bpf_luaxdp_run(rt_key, sizeof(rt_key), ctx, NULL, 0);
* @see data
* @within xdp
*/
static int luaxdp_attach(lua_State *L)
{
	lunatik_checkruntime(L, luaxdp_class.name, LUNATIK_OPT_SOFTIRQ);
	luaL_checktype(L, 1, LUA_TFUNCTION); /* callback */
	luaxdp_detach(L); /* re-attaching replaces the previous callback */

	lunatik_object_t *object = lunatik_newobject(L, &luaxdp_class, sizeof(luaxdp_ctx_t), LUNATIK_OPT_NONE);
	luaxdp_ctx_t *ctx = (luaxdp_ctx_t *)object->private;

	luakfunc_attach(L, ctx, packet, luadata_new, LUNATIK_OPT_SINGLE);
	luakfunc_attach(L, ctx, argument, luadata_new, LUNATIK_OPT_SINGLE);

	luakfunc_bind(L, 1, &ctx->cb);
	return 0;
}

static const luaL_Reg luaxdp_lib[] = {
	{"attach", luaxdp_attach},
	{"detach", luaxdp_detach},
	{NULL, NULL}
};

LUAKFUNC_NEWLIB(xdp, luaxdp_lib, &luaxdp_class);

LUAKFUNC_INIT(xdp, BPF_PROG_TYPE_XDP);

LUAKFUNC_EXIT(xdp);

module_init(luaxdp_init);
module_exit(luaxdp_exit);
MODULE_LICENSE("Dual MIT/GPL");
MODULE_VERSION(LUNATIK_RELEASE);
MODULE_AUTHOR("Lourival Vieira Neto <lourival.neto@ringzero.com.br>");
MODULE_DESCRIPTION("Lunatik interface to XDP");

