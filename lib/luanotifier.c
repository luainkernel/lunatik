/*
* SPDX-FileCopyrightText: (c) 2023-2027 Ring Zero Desenvolvimento de Software LTDA
* SPDX-License-Identifier: MIT OR GPL-2.0-only
*/

/***
* Notifier chain mechanism.
* This library allows Lua scripts to register callback functions that are
* invoked when specific kernel events occur, such as keyboard input,
* network device status changes, or virtual terminal events.
* A callback returns a `linux.notify` code. No value, a callback that raises,
* which is logged, and an event that reaches a runtime not ready to take it, or
* that the runtime's own code raises from under its lock, count as
* `notify.DONE`, and so does any other value, which is logged as `invalid notify
* code`.
*
* @module notifier
*/

#define pr_fmt(fmt) KBUILD_MODNAME ": " fmt
#include <linux/netdevice.h>
#include <linux/sched.h>
#ifdef CONFIG_VT
#include <linux/keyboard.h>
#include <linux/vt_kern.h>
#include <linux/vt.h>
#endif

#include <lunatik.h>

typedef int (*luanotifier_register_t)(struct notifier_block *nb);
typedef int (*luanotifier_handler_t)(lua_State *L, unsigned long event, void *data);

/***
* Represents a kernel notifier object.
* This is a userdata object returned by functions like `notifier.keyboard()`,
* `notifier.netdevice()`, or `notifier.vt()`. It encapsulates a
* `struct notifier_block` and the associated Lua callback.
* @type notifier
*/

typedef struct luanotifier_s {
	struct notifier_block nb;
	lunatik_object_t *runtime;
	luanotifier_handler_t handler;
	luanotifier_register_t unregister;
	struct task_struct *registrant;
} luanotifier_t;

static const lunatik_class_t luanotifier_softirq_class;
static const lunatik_class_t luanotifier_hardirq_class;

LUNATIK_PRIVATECHECKERS(luanotifier_check, luanotifier_t *, "notifier", &luanotifier_softirq_class,
	&luanotifier_hardirq_class);

typedef struct luanotifier_ctx_s {
	luanotifier_t *notifier;
	unsigned long event;
	void *data;
	int ret;
} luanotifier_ctx_t;

#define luanotifier_iscode(r)	(((r) >= NOTIFY_DONE && (r) <= NOTIFY_OK) || \
				 ((r) >= NOTIFY_STOP_MASK && (r) <= NOTIFY_BAD))

static int luanotifier_docall(lua_State *L)
{
	luanotifier_ctx_t *ctx = lua_touserdata(L, 1);
	luanotifier_t *notifier = ctx->notifier;

	if (lunatik_getregistry(L, notifier) != LUA_TFUNCTION)
		return 0; /* callback removed by stop() — silent no-op */

	lua_pushinteger(L, (lua_Integer)ctx->event);

	int nargs = notifier->handler(L, ctx->event, ctx->data);
	lua_call(L, nargs + 1, 1); /* callback(event, ...) */
	lua_Integer ret = lua_tointeger(L, -1);
	if (lua_type(L, -1) == LUA_TNUMBER && luanotifier_iscode(ret))
		ctx->ret = (int)ret;
	else if (!lua_isnil(L, -1))
		pr_err_ratelimited("invalid notify code\n");
	return 0;
}

static int luanotifier_call(struct notifier_block *nb, unsigned long event, void *data)
{
	luanotifier_t *notifier = container_of(nb, luanotifier_t, nb);
	luanotifier_ctx_t ctx = {.notifier = notifier, .event = event, .data = data, .ret = NOTIFY_DONE};
	int ret;

	lunatik_runcallback(notifier->registrant, notifier->runtime, lunatik_catch, ret, luanotifier_docall, &ctx,
		"callback");

	(void)ret; /* not ready, under its own lock or raised: the callback returned nothing */
	return ctx.ret;
}

static void luanotifier_release(void *private)
{
	luanotifier_t *notifier = (luanotifier_t *)private;

	/* release runs from lua_close, in process context, where unregister may sleep */
	if (notifier->unregister)
		notifier->unregister(&notifier->nb);
	if (notifier->runtime) /* NULL if checkruntime errored in init */
		lunatik_putobject(notifier->runtime);
}

/***
* Stops event delivery to the Lua callback.
* After `stop()`, the underlying `notifier_block` remains registered in the
* kernel chain until the owning runtime is torn down, but firings become
* silent no-ops. This keeps `stop()` safe in any context (including hardirq)
* since it performs no sleeping operations; the real unregistration happens
* in `release`, which always runs in process context. A to-be-closed variable
* holding the notifier stops it the same way.
* @function stop
* @treturn nil
* @usage my_notifier:stop()
*/
static int luanotifier_stop(lua_State *L)
{
	luanotifier_t *notifier = luanotifier_check(L, 1);

	lunatik_unregister(L, notifier); /* clear callback; handler becomes no-op */
	return 0;
}

static int luanotifier_new(lua_State *, luanotifier_register_t, luanotifier_register_t,
	luanotifier_handler_t, notifier_fn_t, const lunatik_class_t *);

#define LUANOTIFIER_NEWCHAIN(name, class)					\
static int luanotifier_##name(lua_State *L)					\
{										\
	return luanotifier_new(L, register_##name##_notifier,			\
		unregister_##name##_notifier, luanotifier_##name##_handler,	\
		luanotifier_call, (class));					\
}

static int luanotifier_netdevice_handler(lua_State *L, unsigned long event, void *data)
{
	struct net_device *dev = netdev_notifier_info_to_dev(data);

	lua_pushstring(L, dev->name);
	lua_pushinteger(L, dev_net(dev)->ns.inum);
	return 2;
}

static int luanotifier_netdevice_call(struct notifier_block *nb, unsigned long event, void *data)
{
	struct task_struct *holder = READ_ONCE(lunatik_rtnl);
	lunatik_setrtnl(current); /* the chain and the replays of (un)registration run under RTNL */
	int ret = luanotifier_call(nb, event, data);
	lunatik_setrtnl(holder);
	return ret;
}

/***
* Registers a network-device notifier. Must be called from a `softirq` runtime,
* `lunatik run --context=softirq <script>`: the callback runs under RTNL, where nothing it reaches
* may wait on RTNL, and a softirq runtime takes no call that sleeps once it is armed. The devices
* of every network namespace are reported, each with the inode number of its namespace:
* `linux.ifindex` resolves a name in the initial namespace only, so a script keeps the devices that
* name resolves by comparing that number with `linux.netns()`.
*
* @function netdevice
* @tparam function callback invoked as `callback(event, name, netns)` — `event`
*   is a `linux.netdev.cmd` code, `name` is the device name (e.g. `"eth0"`) and
*   `netns` the inode number of its network namespace, as `linux.netns` gives it.
*   The registration itself delivers, inside this call, a `REGISTER` for each
*   device every namespace already has, and an `UP` for each of those that is
*   up; a script that means the devices appearing afterwards tells them apart
*   with a flag it clears once this call returns, since no live event reaches
*   the callback before the script body ends. Returns a `linux.notify` status
*   code. Do not return `notify.STOP`, and return `notify.BAD` only to refuse a
*   change, on `PRE_UP`, `REGISTER`, `POST_INIT`, `CHANGENAME`, `PRECHANGEMTU`,
*   `CHANGEMTU`, `PRE_CHANGEADDR`, `CHANGE_TX_QUEUE_LEN`, `PRECHANGEUPPER`,
*   `CHANGEUPPER` or `PRE_TYPE_CHANGE`. Either code hides the event from the
*   kernel's own notifiers after this one, and hiding it without refusing a change
*   can hang or crash the machine: on `UNREGISTER`, the kernel then waits forever
*   for a device those notifiers still hold. `notify.STOP` never refuses a change,
*   and `notify.BAD` does not when a device leaves its upper device or moves to
*   another network namespace, which reach the callback under the same events.
* @treturn notifier the notifier, which this call keeps for its runtime: dropping it
*   stops nothing, and the callback runs until `stop` or the end of the runtime
* @raise if called from a percpu runtime, or under RTNL: from a netdevice
*   callback, the replay this call delivers included, and from any coroutine the callback runs;
*   `runtime context mismatch` outside a softirq runtime; `not allowed once the runtime is armed`
*   past the script body, since the registration sleeps; `not allowed while the runtime closes`
*   from a finalizer that runs at its close; the kernel's errno when it refuses the registration,
*   `EPERM` when the callback returns `notify.BAD` for a replayed `REGISTER`
* @within notifier
*/
static int luanotifier_netdevice(lua_State *L)
{
	lunatik_checkarmed(L);

	return luanotifier_new(L, register_netdevice_notifier, unregister_netdevice_notifier,
		luanotifier_netdevice_handler, luanotifier_netdevice_call, &luanotifier_softirq_class);
}

#ifdef CONFIG_VT
static int luanotifier_keyboard_handler(lua_State *L, unsigned long event, void *data)
{
	struct keyboard_notifier_param *param = (struct keyboard_notifier_param *)data;

	lua_pushboolean(L, param->down);
	lua_pushboolean(L, param->shift);
	lua_pushinteger(L, (lua_Integer)(param->value));
	return 3;
}

/***
* Registers a keyboard-event notifier. Must be called from a `hardirq` runtime.
*
* @function keyboard
* @tparam function callback invoked as `callback(event, down, shift, value)`
*   — `event` is a `linux.kbd` code, `down` is a boolean (key pressed),
*   `shift` is a boolean (modifier held), and `value` is the keycode for
*   `KEYCODE` and `UNBOUND_KEYCODE`, the Unicode code point for `UNICODE` and
*   the keysym for `KEYSYM` and `POST_KEYSYM`. A keysym holds a `linux.kbd.type`
*   code in bits 8 to 11 and an index within that type in its low byte, which is
*   the character itself only for `LATIN`, `LETTER` and `META`. Bits 12 to
*   15 are set, so `value & 0xFFF` is what compares with a `linux.kbd.key`,
*   except under Caps Lock: a letter whose other case the keymap holds as a code
*   point, as the Turkish `İ`, gives that code point, below 0xF000.
*   Returns a `linux.notify` status code.
* @treturn notifier the notifier, which this call keeps for its runtime: dropping it
*   stops nothing, and the callback runs until `stop` or the end of the runtime
* @raise `EOPNOTSUPP` on a kernel built without `CONFIG_VT`;
*   if called from a percpu runtime; `runtime context mismatch` outside a hardirq runtime;
*   `not allowed while the runtime closes` from a finalizer that runs at its close;
*   the kernel's errno when it refuses the registration
* @usage
*   local kbd = require("linux.kbd")
*
*   notifier.keyboard(function(event, down, shift, value)
*     if down and event == kbd.KEYSYM then
*       local kind, index = value >> 8 & 0xF, value & 0xFF
*       if kind == kbd.type.LATIN or kind == kbd.type.LETTER then
*         print(string.char(index))
*       end
*     end
*   end)
* @within notifier
*/
LUANOTIFIER_NEWCHAIN(keyboard,  &luanotifier_hardirq_class);

/* vc_allocate and vc_deallocate leave c uninitialized */
#define luanotifier_iswrite(event)	((event) == VT_WRITE || (event) == VT_PREWRITE)

static int luanotifier_vt_handler(lua_State *L, unsigned long event, void *data)
{
	struct vt_notifier_param *param = data;

	lunatik_pushoptinteger(L, luanotifier_iswrite(event), param->c);
	lua_pushinteger(L, param->vc->vc_num);
	return 2;
}

/***
* Registers a virtual-terminal notifier. Must be called from a `hardirq` runtime.
*
* @function vt
* @tparam function callback invoked as `callback(event, c, vc_num)` —
*   `event` is a `linux.vt.event` code, `c` is the character value a `WRITE` or
*   `PREWRITE` carries and nil for any other event, and `vc_num` is the
*   virtual console number. Returns a `linux.notify` status code.
* @treturn notifier the notifier, which this call keeps for its runtime: dropping it
*   stops nothing, and the callback runs until `stop` or the end of the runtime
* @raise `EOPNOTSUPP` on a kernel built without `CONFIG_VT`;
*   if called from a percpu runtime; `runtime context mismatch` outside a hardirq runtime;
*   `not allowed while the runtime closes` from a finalizer that runs at its close;
*   the kernel's errno when it refuses the registration
* @within notifier
*/
LUANOTIFIER_NEWCHAIN(vt, &luanotifier_hardirq_class);
#else
#define luanotifier_keyboard	lunatik_unsupported
#define luanotifier_vt		lunatik_unsupported
#endif

static const luaL_Reg luanotifier_lib[] = {
	{"netdevice", luanotifier_netdevice},
	{"keyboard", luanotifier_keyboard},
	{"vt", luanotifier_vt},
	{NULL, NULL}
};

static const luaL_Reg luanotifier_mt[] = {
	{"__gc", lunatik_deleteobject},
	{"__close", luanotifier_stop},
	{"stop", luanotifier_stop},
	{NULL, NULL}
};

static const lunatik_class_t luanotifier_softirq_class = {
	.name = "notifier",
	.methods = luanotifier_mt,
	.release = luanotifier_release,
	.opt = LUNATIK_OPT_SOFTIRQ | LUNATIK_OPT_SINGLE,
	.owner = THIS_MODULE,
};

static const lunatik_class_t luanotifier_hardirq_class = {
	.name = "notifier",
	.methods = luanotifier_mt,
	.release = luanotifier_release,
	.opt = LUNATIK_OPT_HARDIRQ | LUNATIK_OPT_SINGLE,
	.owner = THIS_MODULE,
};

static int luanotifier_new(lua_State *L, luanotifier_register_t register_fn, luanotifier_register_t unregister_fn,
	luanotifier_handler_t handler_fn, notifier_fn_t call_fn, const lunatik_class_t *class)
{
	lunatik_checkpercpu(L);
	luaL_checktype(L, 1, LUA_TFUNCTION); /* callback */

	lunatik_object_t *object = lunatik_newobject(L, class, sizeof(luanotifier_t), LUNATIK_OPT_NONE);
	luanotifier_t *notifier = (luanotifier_t *)object->private;

	notifier->runtime = lunatik_checkruntime(L, class->name, class->opt);
	lunatik_getobject(notifier->runtime);

	notifier->nb.notifier_call = call_fn;
	notifier->handler = handler_fn;

	lunatik_registerobject(L, 1, object);

	int err;
	lunatik_registering(notifier->registrant, err = register_fn(&notifier->nb));
	if (err != 0) {
		lunatik_unregisterobject(L, object);
		lunatik_throw(L, err);
	}

	notifier->unregister = unregister_fn; /* release skips a block register_fn did not take */
	return 1; /* object */
}

LUNATIK_CLASSES(notifier, &luanotifier_softirq_class, &luanotifier_hardirq_class);
LUNATIK_NEWLIB(notifier, luanotifier_lib, luanotifier_classes);

static int __init luanotifier_init(void)
{
	return 0;
}

static void __exit luanotifier_exit(void)
{
}

module_init(luanotifier_init);
module_exit(luanotifier_exit);
MODULE_LICENSE("Dual MIT/GPL");
MODULE_VERSION(LUNATIK_RELEASE);
MODULE_AUTHOR("Lourival Vieira Neto <lourival.neto@ringzero.com.br>");
MODULE_DESCRIPTION("Lunatik interface to notifier chains");

