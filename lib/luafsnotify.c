/*
* SPDX-FileCopyrightText: (c) 2026 Ring Zero Desenvolvimento de Software LTDA
* SPDX-License-Identifier: MIT OR GPL-2.0-only
*/

/***
* Filesystem notification.
* Places marks on filesystem objects and hands the events they report to a Lua
* callback. Event masks are the `linux.fsnotify` bits, named without the `FS_` prefix:
* `ACCESS`, `MODIFY`, `ATTRIB`, `CLOSE_WRITE`, `CLOSE_NOWRITE`, `OPEN`, `MOVED_FROM`,
* `MOVED_TO`, `CREATE`, `DELETE`, `DELETE_SELF`, `MOVE_SELF`, `OPEN_EXEC`, `UNMOUNT`,
* `Q_OVERFLOW`, `ERROR` and `RENAME`; the flags `EVENT_ON_CHILD` and `ISDIR`; and the
* permission events `OPEN_PERM`, `ACCESS_PERM` and `OPEN_EXEC_PERM`.
*
* A mark goes on one inode, on a mount, or on a whole filesystem. The last two
* reach every file they cover, so a mark on the mount or the superblock of `/`
* sends every access on the machine through the callback; mark a scratch
* subtree.
*
* Delivery is synchronous: the callback runs inside the syscall of the process
* performing the access, holding the runtime lock, so every watched access on
* the machine is serialized behind it. That task may also hold the lock of the
* directory the event is about, so `watch:mark`, `watch:find` and `mark:mask`
* called from a callback resolve their path from the directory cache alone.
*
* A permission event parks the syscall in the callback and takes its return
* value as the answer: `fsnotify.action.ALLOW` lets the access happen,
* `fsnotify.action.DENY` fails it with `EPERM`, and any other negative errno
* fails it with that errno, but for the kernel's own, from `ERESTARTSYS` on,
* which no user program is given: those allow and log `invalid errno`.
* Anything else allows, a callback that returns
* nothing or raises included, so a rule that fails, or forgets to answer,
* takes nothing away. An exec asks twice, `OPEN_EXEC_PERM` and then
* `OPEN_PERM`, each through the marks that carry it, and a denial on the
* first ends it there. The kernel asks once the LSMs' open and read hooks have
* allowed the access, and a check an LSM makes later, AppArmor's on an exec
* among them, still applies, so a verdict can refuse what they let through and
* never let through what they refuse.
*
* @module fsnotify
*/

#define pr_fmt(fmt) KBUILD_MODNAME ": " fmt
#include <linux/dcache.h>
#include <linux/err.h>
#include <linux/errno.h>
#include <linux/fsnotify_backend.h>
#include <linux/limits.h>
#include <linux/list.h>
#include <linux/mount.h>
#include <linux/namei.h>
#include <linux/path.h>
#include <linux/pid.h>
#include <linux/string.h>

#include <lunatik.h>

/***
* Watches filesystem objects.
* A userdata returned by `fsnotify.watch()`, owning an `fsnotify` group and
* every mark placed through it.
* @type fsnotify_watch
*/
typedef struct luafsnotify_s {
	struct fsnotify_group *group;
	lunatik_object_t *runtime;
	lunatik_object_t *event;
	struct list_head marks;
} luafsnotify_t;

typedef struct luafsnotify_mark_s {
	struct fsnotify_mark mark;
	lunatik_object_t *object;
	struct list_head entry;
	unsigned int type;
	char pathname[];
} luafsnotify_mark_t;

/* the dispatcher's frame, borrowed by the event object for the length of one call */
typedef struct luafsnotify_event_s {
	const void *data;
	const struct qstr *name;
	struct inode *dir;
	int data_type;
	__u32 mask;
} luafsnotify_event_t;

#define LUAFSNOTIFY_ALLOW	0
#define LUAFSNOTIFY_DENY	(-EPERM)

static const lunatik_class_t luafsnotify_class;
static const lunatik_class_t luafsnotify_event_class;
static const lunatik_class_t luafsnotify_mark_class;

LUNATIK_PRIVATECHECKER(luafsnotify_check, luafsnotify_t *, &luafsnotify_class);

LUNATIK_PRIVATECHECKER(luafsnotify_checkmark, luafsnotify_mark_t *, &luafsnotify_mark_class);

LUNATIK_PRIVATECHECKER(luafsnotify_checkevent, luafsnotify_event_t *, &luafsnotify_event_class);

static const char luafsnotify_incallback;

static inline int luafsnotify_kernpath(lua_State *L, const char *pathname, struct path *path)
{
	unsigned int flags = LOOKUP_FOLLOW;

	if (lunatik_getflag(L, &luafsnotify_incallback))
		flags |= LOOKUP_CACHED; /* the task may hold the directory lock a dcache miss takes */
	return lunatik_kernpath(pathname, flags, path);
}

static inline lunatik_object_t *luafsnotify_pushevent(lua_State *L, luafsnotify_t *watch,
	luafsnotify_event_t *event)
{
	lunatik_object_t *object = watch->event;

	if (lunatik_getregistry(L, object) != LUA_TUSERDATA) {
		pr_err_ratelimited("couldn't find event\n");
		return NULL;
	}

	object->private = event;
	return object;
}

static inline int luafsnotify_toverdict(lua_State *L)
{
	/* lua_tointeger would convert a string, e.g. "-1" */
	lua_Integer verdict = lua_type(L, -1) == LUA_TNUMBER ? lua_tointeger(L, -1) : LUAFSNOTIFY_ALLOW;

	if (lunatik_isinternalerrno(verdict)) {
		pr_err_ratelimited("invalid errno\n");
		return LUAFSNOTIFY_ALLOW;
	}
	return lunatik_iserrno(verdict) ? (int)verdict : LUAFSNOTIFY_ALLOW;
}

static int luafsnotify_callback(lua_State *L, luafsnotify_t *watch, luafsnotify_event_t *event, int *verdict)
{
	lunatik_object_t *object;

	if (lunatik_getregistry(L, watch) != LUA_TFUNCTION)
		return 0; /* callback removed by stop() */

	lua_pushinteger(L, (lua_Integer)event->mask);
	if ((object = luafsnotify_pushevent(L, watch, event)) == NULL)
		return 0;

	lunatik_setflag(L, &luafsnotify_incallback, true);
	if (lua_pcall(L, 2, 1, 0) != LUA_OK) /* callback(mask, event) */
		pr_err_ratelimited("%s\n", lunatik_errmsg(L));
	else if (event->mask & ALL_FSNOTIFY_PERM_EVENTS)
		*verdict = luafsnotify_toverdict(L);
	lunatik_setflag(L, &luafsnotify_incallback, false);

	object->private = NULL; /* the frame it points at goes next: a kept event raises instead */
	return 0;
}

static int luafsnotify_handle(struct fsnotify_group *group, u32 mask, const void *data, int data_type,
	struct inode *dir, const struct qstr *name, u32 cookie, struct fsnotify_iter_info *iter_info)
{
	luafsnotify_t *watch = (luafsnotify_t *)group->private;
	luafsnotify_event_t event = {
		.data = data,
		.name = name,
		.dir = dir,
		.data_type = data_type,
		.mask = mask,
	};
	int verdict = LUAFSNOTIFY_ALLOW;
	int ret;

	lunatik_run(watch->runtime, luafsnotify_callback, ret, watch, &event, &verdict);
	(void)ret; /* not ready, or this task holds its lock: an errno, and the event passes */
	return verdict;
}

static void luafsnotify_freemark(struct fsnotify_mark *mark)
{
	lunatik_free(container_of(mark, luafsnotify_mark_t, mark));
}

static void luafsnotify_freegroup(struct fsnotify_group *group)
{
	luafsnotify_t *watch = (luafsnotify_t *)group->private;

	lunatik_putobject(watch->runtime);
	lunatik_free(watch);
}

static const struct fsnotify_ops luafsnotify_ops = {
	/* not handle_inode_event: only this variant is handed the data event:path() reads */
	.handle_event = luafsnotify_handle,
	.free_mark = luafsnotify_freemark,
	.free_group_priv = luafsnotify_freegroup,
};

static inline void luafsnotify_bind(lunatik_object_t *object, luafsnotify_mark_t *mark)
{
	object->private = mark;
	mark->object = object;
}

static inline void luafsnotify_unbind(lua_State *L, luafsnotify_mark_t *mark)
{
	if (mark->object != NULL) /* NULL once the handle was collected */
		mark->object->private = NULL; /* the record goes with the mark: a stale handle raises */
	if (L != NULL) /* NULL where the state is going away, and in mask(), which keeps the handle's entry */
		lunatik_unregister(L, mark->object);
}

static void luafsnotify_removemark(lua_State *L, luafsnotify_mark_t *mark)
{
	struct fsnotify_group *group = mark->mark.group;

	luafsnotify_unbind(L, mark);
	list_del(&mark->entry);
	fsnotify_destroy_mark(&mark->mark, group);
	fsnotify_put_mark(&mark->mark); /* the reference fsnotify_init_mark left us */
}

static void luafsnotify_release(void *private)
{
	luafsnotify_t *watch = (luafsnotify_t *)private;
	struct fsnotify_group *group = watch->group;
	luafsnotify_mark_t *mark, *next;

	if (watch->event != NULL) /* NULL when attaching one raised */
		lunatik_detach(watch->runtime, watch, event); /* fsnotify_put_group below frees the watch */

	lua_State *L = lunatik_getstate(watch->runtime); /* NULL once the runtime is closing */
	list_for_each_entry_safe(mark, next, &watch->marks, entry)
		luafsnotify_removemark(L, mark);
	fsnotify_put_group(group); /* not destroy_group: it waits for an event blocked on the runtime lock */
}

/* before 6.10 the API takes a connector, and a mount's is behind real_mount(), private to fs/mount.h */
#if (LINUX_VERSION_CODE >= KERNEL_VERSION(6, 10, 0))
#define luafsnotify_findmark(obj, type, group)	fsnotify_find_mark((obj), (type), (group))

static inline void *luafsnotify_object(const struct path *path, unsigned int type)
{
	switch (type) {
	case FSNOTIFY_OBJ_TYPE_VFSMOUNT:
		return path->mnt;
	case FSNOTIFY_OBJ_TYPE_SB:
		return path->mnt->mnt_sb;
	default:
		return d_inode(path->dentry);
	}
}
#else
#define luafsnotify_findmark(obj, type, group)	fsnotify_find_mark((obj), (group))

static inline fsnotify_connp_t *luafsnotify_object(const struct path *path, unsigned int type)
{
	return type == FSNOTIFY_OBJ_TYPE_SB ? &path->mnt->mnt_sb->s_fsnotify_marks :
		&d_inode(path->dentry)->i_fsnotify_marks;
}
#endif

#if (LINUX_VERSION_CODE >= KERNEL_VERSION(6, 8, 0))
#define luafsnotify_addmark(mark, obj, type)	fsnotify_add_mark((mark), (obj), (type), 0)
#else
#define luafsnotify_addmark(mark, obj, type)	fsnotify_add_mark((mark), (obj), (type), 0, NULL) /* no fsid */
#endif

static unsigned int luafsnotify_checkkind(lua_State *L, int ix)
{
	static const char *const kinds[] = {"inode", "mount", "sb", NULL};
	static const unsigned int types[] = {FSNOTIFY_OBJ_TYPE_INODE, FSNOTIFY_OBJ_TYPE_VFSMOUNT, FSNOTIFY_OBJ_TYPE_SB};
	unsigned int type = types[luaL_checkoption(L, ix, "inode", kinds)];

#if (LINUX_VERSION_CODE < KERNEL_VERSION(6, 10, 0))
	luaL_argcheck(L, type != FSNOTIFY_OBJ_TYPE_VFSMOUNT, ix, "\"mount\" needs kernel 6.10 or later");
#endif
	return type;
}

static inline __u32 luafsnotify_checkmask(lua_State *L, int ix)
{
	__u32 mask = (__u32)lunatik_checkinteger(L, ix, 0, U32_MAX);

	/* from 6.8 the permission hooks compile out without the config */
	luaL_argcheck(L, IS_ENABLED(CONFIG_FANOTIFY_ACCESS_PERMISSIONS) || !(mask & ALL_FSNOTIFY_PERM_EVENTS),
		ix, "permission events need CONFIG_FANOTIFY_ACCESS_PERMISSIONS");
	return mask;
}

static inline void luafsnotify_throw(lua_State *L, lunatik_object_t *object, int ret)
{
	lunatik_unregister(L, object);
	lunatik_throw(L, ret);
}

static luafsnotify_mark_t *luafsnotify_newmark(lua_State *L, lunatik_object_t *object, const char *pathname,
	unsigned int type)
{
	size_t len = strlen(pathname);
	size_t size = sizeof(luafsnotify_mark_t) + len + 1;
	luafsnotify_mark_t *mark = (luafsnotify_mark_t *)lunatik_malloc(L, size);

	if (mark == NULL) {
		lunatik_unregister(L, object);
		lunatik_enomem(L);
	}

	memset(mark, 0, size);
	memcpy(mark->pathname, pathname, len);
	mark->type = type;
	return mark;
}

/* the caller registers the handle first, as that insert may raise: a mark that is not placed drops it */
static luafsnotify_mark_t *luafsnotify_attachmark(lua_State *L, luafsnotify_t *watch, lunatik_object_t *object,
	const char *pathname, __u32 mask, __u32 ignore, unsigned int type)
{
	luafsnotify_mark_t *mark = luafsnotify_newmark(L, object, pathname, type);
	struct path path;
	int ret;

	if ((ret = luafsnotify_kernpath(L, pathname, &path)) != 0) {
		lunatik_free(mark);
		luafsnotify_throw(L, object, ret);
	}

	fsnotify_init_mark(&mark->mark, watch->group);
	mark->mark.mask = mask;
	mark->mark.ignore_mask = ignore;
	/* the ignore mask is the script's: the next write to the object must not clear it */
	mark->mark.flags |= FSNOTIFY_MARK_FLAG_IGNORED_SURV_MODIFY;

	ret = luafsnotify_addmark(&mark->mark, luafsnotify_object(&path, type), type);
	path_put(&path);

	if (ret != 0) {
		fsnotify_put_mark(&mark->mark); /* frees through free_mark */
		luafsnotify_throw(L, object, ret);
	}

	list_add(&mark->entry, &watch->marks);
	luafsnotify_bind(object, mark);
	return mark;
}

/***
* Places a mark on a filesystem object.
* Resolves `path` and marks what `kind` names for the events in `mask`: the
* inode it resolves to, the mount it is on, or its whole filesystem. An inode
* mark on a directory reports events on the files directly inside it only when
* `mask` carries `linux.fsnotify.EVENT_ON_CHILD`, and never on anything deeper; a
* mount or superblock mark reports every file it covers without it.
*
* A mount's mark only reports a file or directory being opened, read, written or
* closed. No `CREATE` or `ATTRIB` reaches it, nor the `MODIFY` of a truncate: for
* those, mark the filesystem, or the directory, with `EVENT_ON_CHILD` for a change
* to a file in it.
*
* A directory's mark never reports the `DELETE_SELF` or `MOVE_SELF` of a file or
* directory in it, nor the `ATTRIB` of a file's link count changing, on a link or an
* unlink, even with `EVENT_ON_CHILD`: for those, mark the file itself or the
* filesystem. The directory's mark can report the names in it instead, with
* `CREATE`, `DELETE`, `MOVED_FROM` and `MOVED_TO`. A `DELETE` does not mean that the
* file is gone, as it may have another link or still be open, and a file that a
* rename replaces gets no `DELETE`.
*
* `EVENT_ON_CHILD` reaches a file through its parent in the directory cache. A
* file reached through a disconnected dentry, opened by handle with
* `open_by_handle_at` after the cache dropped its entry, has no parent there:
* its events reach its own inode mark and the mount and superblock marks only,
* never the directory's.
* @function mark
* @tparam string path path of the object to mark
* @tparam integer mask event mask, a combination of `linux.fsnotify` bits
* @tparam[opt] string kind `"inode"` (default), `"mount"` or `"sb"`; `"mount"`
*   needs kernel 6.10 or later
* @treturn fsnotify_mark the mark, which the watch keeps until it is removed
* @raise if `path` does not resolve, `EAGAIN` when it is resolved from a
*   callback and the directory cache alone cannot answer it, if `kind` is not
*   one this kernel offers, if this watch already marks the object, if the
*   watch has been stopped, or if `mask` carries a permission event on a kernel
*   built without `CONFIG_FANOTIFY_ACCESS_PERMISSIONS`; "out of bounds" if
*   `mask` is negative or past 32 bits
* @usage local mark = watch:mark("/tmp/scratch", fs.OPEN | fs.MODIFY, "mount")
*/
static int luafsnotify_mark(lua_State *L)
{
	luafsnotify_t *watch = luafsnotify_check(L, 1);
	const char *pathname = luaL_checkstring(L, 2);
	__u32 mask = luafsnotify_checkmask(L, 3);
	unsigned int type = luafsnotify_checkkind(L, 4);

	lunatik_object_t *object = lunatik_newobject(L, &luafsnotify_mark_class, 0, LUNATIK_OPT_NONE);

	lunatik_register(L, -1, object); /* the handle lives as long as the mark: find() hands it back */
	luafsnotify_attachmark(L, watch, object, pathname, mask, 0, type);
	return 1; /* object */
}

/***
* Finds the mark this watch placed on an object.
* Resolves `path` and asks the kernel, which keys the marks by the object they
* are on, so a script does not have to keep a table of its own.
* @function find
* @tparam string path path of the marked object
* @tparam[opt] string kind `"inode"` (default), `"mount"` or `"sb"`; `"mount"`
*   needs kernel 6.10 or later
* @treturn fsnotify_mark the mark this watch placed there, or `nil` when it has
*   none
* @raise if `path` does not resolve, `EAGAIN` when it is resolved from a
*   callback and the directory cache alone cannot answer it, if `kind` is not
*   one this kernel offers, or if the watch has been stopped
* @usage local mark = watch:find("/tmp/scratch", "mount")
*/
static int luafsnotify_find(lua_State *L)
{
	luafsnotify_t *watch = luafsnotify_check(L, 1);
	const char *pathname = luaL_checkstring(L, 2);
	unsigned int type = luafsnotify_checkkind(L, 3);
	struct fsnotify_mark *found;
	struct path path;

	lunatik_try(L, luafsnotify_kernpath, L, pathname, &path);
	found = luafsnotify_findmark(luafsnotify_object(&path, type), type, watch->group);
	path_put(&path);

	if (found == NULL) {
		lua_pushnil(L);
		return 1;
	}

	lunatik_getregistry(L, container_of(found, luafsnotify_mark_t, mark)->object); /* push the handle */
	fsnotify_put_mark(found); /* the reference fsnotify_find_mark took */
	return 1;
}

/***
* Stops the watch.
* Removes every mark it placed and releases its group, so no further event
* reaches the callback. Calling it again does nothing. A to-be-closed variable
* holding the watch stops it the same way.
* @function stop
* @treturn nil
* @usage watch:stop()
*/
static int luafsnotify_stop(lua_State *L)
{
	lunatik_stopobject(L, lunatik_checkobjectclass(L, 1, &luafsnotify_class));
	return 0;
}

/***
* A mark on a filesystem object.
* A userdata `watch:mark` returns and `watch:find` hands back. The watch owns
* the mark: dropping the handle leaves the mark in place, and `watch:stop`
* removes every mark the watch placed. A handle whose mark is gone raises,
* but for `fsnotify_mark:stop`.
* @type fsnotify_mark
*/

/***
* Reads the mark's event mask, or sets it.
* Setting it removes the mark and adds it again, because the mask an object is
* watched for is a sum over its marks that only the kernel's own add
* recalculates: `path` is resolved once more, and an event in between is not
* reported. The handle stays the same.
* @function mask
* @tparam[opt] integer mask the new event mask, a combination of `linux.fsnotify` bits
* @treturn integer the mark's event mask
* @raise if the mark has been removed, "out of bounds" if `mask` is negative or
*   past 32 bits, if `mask` carries a permission event on a kernel built
*   without `CONFIG_FANOTIFY_ACCESS_PERMISSIONS`, or if the mark
*   cannot be added again, because the path no longer resolves, `EAGAIN` when a
*   callback resolving it finds the directory cache alone cannot answer it, or
*   the kernel refuses it, which leaves the mark removed
* @usage mark:mask(mark:mask() | fs.MODIFY)
*/
static int luafsnotify_mask(lua_State *L)
{
	luafsnotify_mark_t *mark = luafsnotify_checkmark(L, 1);

	if (!lua_isnoneornil(L, 2)) {
		__u32 mask = luafsnotify_checkmask(L, 2);
		luafsnotify_t *watch = (luafsnotify_t *)mark->mark.group->private; /* the mark holds the group */
		lunatik_object_t *object = mark->object;
		__u32 ignore = mark->mark.ignore_mask;
		unsigned int type = mark->type;

		const char *pathname = lua_pushstring(L, mark->pathname); /* the record goes with the mark */

		luafsnotify_removemark(NULL, mark);
		mark = luafsnotify_attachmark(L, watch, object, pathname, mask, ignore, type);
	}

	lua_pushinteger(L, (lua_Integer)mark->mark.mask);
	return 1;
}

/***
* Reads the mark's ignore mask, or sets it.
* An event that reaches this mark and is in its ignore mask is not reported,
* whatever the event masks of this mark and of the watch's other marks carry: a
* mark on a file that ignores `OPEN` exempts that file from the watch's mark on
* its directory, its mount or its filesystem. An event that does not reach this
* mark is not ignored: no `CREATE` reaches a mount's mark, so the watch's mark on
* a directory still reports it. The marks of another watch are not affected. The
* ignore mask a script sets holds until it sets another: a write to the object
* does not clear it.
*
* An event on a file directly inside a directory reaches the directory's mark
* only when that mark's event mask carries `linux.fsnotify.EVENT_ON_CHILD`. Of
* those events the mark is certain to ignore only the ones its event mask carries
* as well: any other may still be reported through the watch's other marks.
* @function ignore
* @tparam[opt] integer mask the events to ignore, a combination of `linux.fsnotify` bits
* @treturn integer the mark's ignore mask
* @raise if the mark has been removed, or "out of bounds" if `mask` is negative
*   or past 32 bits
* @usage mark:ignore(fs.OPEN)
*/
static int luafsnotify_ignore(lua_State *L)
{
	luafsnotify_mark_t *mark = luafsnotify_checkmark(L, 1);

	if (!lua_isnoneornil(L, 2))
		mark->mark.ignore_mask = (__u32)lunatik_checkinteger(L, 2, 0, U32_MAX);

	lua_pushinteger(L, (lua_Integer)mark->mark.ignore_mask);
	return 1;
}

/***
* Stops the mark.
* No further event reaches the callback through it, and the watch drops it.
* Calling it again, or after `watch:stop`, does nothing. A to-be-closed
* variable holding the mark stops it the same way.
* @function stop
* @treturn nil
* @usage mark:stop()
*/
static int luafsnotify_stopmark(lua_State *L)
{
	luafsnotify_mark_t *mark = lunatik_checkobjectclass(L, 1, &luafsnotify_mark_class)->private;

	if (mark != NULL)
		luafsnotify_removemark(L, mark);
	return 0;
}

static void luafsnotify_releasemark(void *private)
{
	((luafsnotify_mark_t *)private)->object = NULL; /* the watch keeps the mark the handle leaves */
}

/***
* The event a watch hands to its callback.
* A userdata reused for every event of the watch that made it, holding what the
* kernel passed the dispatcher. It is cleared when the callback returns, so a
* script that keeps it and reads it afterwards gets an error rather than a
* pointer into a stack frame that is gone.
*
* What an accessor can answer depends on what the kernel attached to the event:
* an event on an open file carries a `struct path` and answers everything, while
* a directory entry event carries only the entry's dentry or inode and has no
* path. Each accessor returns `nil` for a field the event does not carry.
* @type fsnotify_event
*/

/***
* Returns the directory entry name the event is about.
* Carried by the directory entry events (`CREATE`, `DELETE`, `MOVED_FROM`,
* `MOVED_TO`, and `RENAME`, whose name is the old one) and by an event a parent
* directory marked with `linux.fsnotify.EVENT_ON_CHILD` is interested in; an event
* only the object's own mark reports carries none.
* @function name
* @treturn string entry name, or `nil` when the event carries none
* @raise if the event is used after its callback returned
*/
static int luafsnotify_name(lua_State *L)
{
	luafsnotify_event_t *event = luafsnotify_checkevent(L, 1);
	const struct qstr *name = event->name;

	if (name == NULL)
		lua_pushnil(L);
	else
		lua_pushlstring(L, (const char *)name->name, name->len);
	return 1;
}

/***
* Returns the inode number of the object the event is about.
* Absent only when the kernel attached neither an inode, a dentry nor a path to
* the event, and for a directory entry whose inode the filesystem instantiates
* after reporting the entry.
* @function ino
* @treturn integer inode number, or `nil` when the event carries no inode
* @raise if the event is used after its callback returned
*/
static int luafsnotify_ino(lua_State *L)
{
	luafsnotify_event_t *event = luafsnotify_checkevent(L, 1);
	struct inode *inode = fsnotify_data_inode(event->data, event->data_type);

	lunatik_pushoptinteger(L, inode, inode->i_ino);
	return 1;
}

/***
* Returns the inode number of the directory the entry the event names lives in.
* Carried by the directory entry events, the old directory for `RENAME`, and by
* an event on an object whose parent directory watches its children, whether or
* not `name` is.
* @function dir
* @treturn integer inode number, or `nil` when the event names no directory
* @raise if the event is used after its callback returned
*/
static int luafsnotify_dir(lua_State *L)
{
	luafsnotify_event_t *event = luafsnotify_checkevent(L, 1);

	lunatik_pushoptinteger(L, event->dir, event->dir->i_ino);
	return 1;
}

/***
* Tells whether the event is about a directory.
* Reads `linux.fsnotify.ISDIR` off the mask, so it answers for every event.
* @function isdir
* @treturn boolean
* @raise if the event is used after its callback returned
*/
static int luafsnotify_isdir(lua_State *L)
{
	luafsnotify_event_t *event = luafsnotify_checkevent(L, 1);

	lua_pushboolean(L, (event->mask & FS_ISDIR) != 0);
	return 1;
}

/***
* Returns the pid of the task performing the access.
* Delivery is synchronous, in the syscall of the process being watched, so this
* is that process and not a bookkeeping artefact. It is a thread id, the same
* number `task:pid()` reports.
* @function pid
* @treturn integer pid
* @raise if the event is used after its callback returned
*/
static int luafsnotify_pid(lua_State *L)
{
	luafsnotify_checkevent(L, 1); /* only a live event answers, and it lives in the accessing task */

	lua_pushinteger(L, (lua_Integer)task_pid_nr(current));
	return 1;
}

/***
* Returns the full path of the object the event is about.
* Only an event the kernel raised from an open file carries a `struct path`;
* a directory entry event does not, and answers `nil`. This is the expensive
* accessor: it resolves the path into a `PATH_MAX` buffer on every call, so a
* callback that matches on `name` never pays for it.
*
* The path is the one the accessing task sees: `d_path` renders it against that
* task's own root, so a chrooted or containerised accessor gets its own view of
* it, or against the root of PID 1 where that task is a kernel thread; a file
* already unlinked carries a trailing `" (deleted)"`.
* @function path
* @treturn string path, or `nil` when the event carries none
* @raise if the path cannot be resolved, or if the event is used after its
*   callback returned
*/
static int luafsnotify_path(lua_State *L)
{
	luafsnotify_event_t *event = luafsnotify_checkevent(L, 1);
	const struct path *path = fsnotify_data_path(event->data, event->data_type);
	luaL_Buffer B;
	char *buffer, *resolved;
	size_t len;

	if (path == NULL) {
		lua_pushnil(L);
		return 1;
	}

	buffer = luaL_buffinitsize(L, &B, PATH_MAX); /* a Lua buffer: a raise below frees it */
	resolved = lunatik_initfs(d_path(path, buffer, PATH_MAX));
	if (IS_ERR(resolved))
		lunatik_throw(L, (int)PTR_ERR(resolved));

	len = strlen(resolved);
	memmove(buffer, resolved, len); /* d_path fills from the end of the buffer */
	luaL_pushresultsize(&B, len);
	return 1;
}

static inline lunatik_object_t *luafsnotify_newevent(lua_State *L)
{
	return lunatik_newobject(L, &luafsnotify_event_class, 0, LUNATIK_OPT_NONE);
}

#if (LINUX_VERSION_CODE >= KERNEL_VERSION(6, 10, 0))
#define LUAFSNOTIFY_PRIO	FSNOTIFY_PRIO_CONTENT
#else
#define LUAFSNOTIFY_PRIO	FS_PRIO_1 /* the value FSNOTIFY_PRIO_CONTENT names from 6.10 */
#endif

static luafsnotify_t *luafsnotify_newwatch(lua_State *L, lunatik_object_t *runtime)
{
	luafsnotify_t *watch = (luafsnotify_t *)lunatik_checkzalloc(L, sizeof(luafsnotify_t));
	struct fsnotify_group *group = fsnotify_alloc_group(&luafsnotify_ops, 0);

	if (IS_ERR(group)) {
		lunatik_free(watch);
		lunatik_throw(L, (int)PTR_ERR(group));
	}

	group->priority = LUAFSNOTIFY_PRIO; /* fsnotify_file gates permission events on it from 6.10 */
	INIT_LIST_HEAD(&watch->marks);
	watch->runtime = runtime;
	watch->group = group;
	lunatik_getobject(runtime);
	group->private = watch; /* the group owns the watch from here on */
	return watch;
}

/***
* Creates a watch.
* Allocates an `fsnotify` group whose events are delivered to `callback`.
* Nothing arrives until `watch:mark` places a mark. An event reaches the
* callback once per watch, however many of its marks match it: when a file and
* its parent directory, marked with `linux.fsnotify.EVENT_ON_CHILD`, are both marked
* by the same watch, an event on the file arrives once, tagged
* `EVENT_ON_CHILD` and carrying the entry's `name` and `dir`.
*
* An event whose delivery would need a lock its own task already holds is
* dropped rather than run: this callback touching a path it marks, and equally
* a `thread` body, a `device` file operation or another module's callback in
* the same runtime.
* @function watch
* @tparam function callback invoked as `callback(mask, event)`, where `mask` is
*   the event mask that fired, testable against `linux.fsnotify` bits, and `event` is
*   an `fsnotify_event` valid only for the length of the call. For a permission
*   event its return value is the verdict, an `fsnotify.action`; for every other
*   event it is ignored.
* @treturn fsnotify_watch the watch, which `fsnotify.watch` keeps for its runtime:
*   dropping it stops nothing, and its marks stay until `fsnotify_watch:stop` or the end of
*   the runtime
* @raise if the group cannot be allocated, if called from an interrupt-context
*   runtime, or if called from a percpu runtime;
*   `not allowed while the runtime closes` from a finalizer that runs at its close
* @within fsnotify
* @usage
*   local watch = fsnotify.watch(function (mask, event) print(mask, event:name()) end)
*   watch:mark("/tmp/scratch", fs.OPEN)
*/
static int luafsnotify_watch(lua_State *L)
{
	lunatik_checkpercpu(L);
	luaL_checktype(L, 1, LUA_TFUNCTION); /* callback */

	lunatik_object_t *runtime = lunatik_checkruntime(L, luafsnotify_class.name, luafsnotify_class.opt);
	lunatik_seedflag(L, &luafsnotify_incallback);
	lunatik_object_t *object = lunatik_newobject(L, &luafsnotify_class, 0, LUNATIK_OPT_NONE);
	luafsnotify_t *watch = luafsnotify_newwatch(L, runtime);

	object->private = watch;
	lunatik_attach(L, watch, event, luafsnotify_newevent);
	lunatik_registerobject(L, 1, object);
	return 1; /* object */
}

static const luaL_Reg luafsnotify_lib[] = {
	{"watch", luafsnotify_watch},
	{NULL, NULL}
};

static const luaL_Reg luafsnotify_mt[] = {
	{"__gc", lunatik_deleteobject},
	{"__close", luafsnotify_stop},
	{"find", luafsnotify_find},
	{"mark", luafsnotify_mark},
	{"stop", luafsnotify_stop},
	{NULL, NULL}
};

static const luaL_Reg luafsnotify_mark_mt[] = {
	{"__close", luafsnotify_stopmark},
	{"__gc", lunatik_deleteobject},
	{"ignore", luafsnotify_ignore},
	{"mask", luafsnotify_mask},
	{"stop", luafsnotify_stopmark},
	{NULL, NULL}
};

static const luaL_Reg luafsnotify_event_mt[] = {
	{"__gc", lunatik_deleteobject},
	{"dir", luafsnotify_dir},
	{"ino", luafsnotify_ino},
	{"isdir", luafsnotify_isdir},
	{"name", luafsnotify_name},
	{"path", luafsnotify_path},
	{"pid", luafsnotify_pid},
	{NULL, NULL}
};

LUNATIK_OPENER(fsnotify);
static const lunatik_class_t luafsnotify_class = {
	.name = "fsnotify.watch",
	.methods = luafsnotify_mt,
	.release = luafsnotify_release,
	.opt = LUNATIK_OPT_SINGLE | LUNATIK_OPT_EXTERNAL,
	.owner = THIS_MODULE,
};

static const lunatik_class_t luafsnotify_event_class = {
	.name = "fsnotify.event",
	.methods = luafsnotify_event_mt,
	.opt = LUNATIK_OPT_SINGLE | LUNATIK_OPT_EXTERNAL,
	.owner = THIS_MODULE,
};

static const lunatik_class_t luafsnotify_mark_class = {
	.name = "fsnotify.mark",
	.methods = luafsnotify_mark_mt,
	.release = luafsnotify_releasemark,
	.opt = LUNATIK_OPT_SINGLE | LUNATIK_OPT_EXTERNAL,
	.owner = THIS_MODULE,
};

LUNATIK_CLASSES(fsnotify, &luafsnotify_class, &luafsnotify_event_class, &luafsnotify_mark_class);

#define luafsnotify_setaction(L, action)		\
do {							\
	lua_pushinteger(L, LUAFSNOTIFY_##action);	\
	lua_setfield(L, -2, #action);			\
} while (0)

/***
* What a callback answers a permission event with.
* @table action
* @field ALLOW let the access happen
* @field DENY refuse it; the parked syscall fails with `EPERM`
* @within fsnotify
* @usage if event:path() == "/srv/secret" then return fsnotify.action.DENY end
*/
LUNATIK_OPENER(fsnotify)
{
	luaL_newlib(L, luafsnotify_lib);
	lunatik_newclasses(L, luafsnotify_classes);

	lua_createtable(L, 0, 2);
	luafsnotify_setaction(L, ALLOW);
	luafsnotify_setaction(L, DENY);
	lua_setfield(L, -2, "action");
	return 1;
}
EXPORT_SYMBOL_GPL(luaopen_fsnotify);

static int __init luafsnotify_init(void)
{
	return 0;
}

static void __exit luafsnotify_exit(void)
{
	/* free_mark and free_group_priv run from fsnotify's reaper */
	fsnotify_wait_marks_destroyed();
}

module_init(luafsnotify_init);
module_exit(luafsnotify_exit);
MODULE_LICENSE("Dual MIT/GPL");
MODULE_VERSION(LUNATIK_RELEASE);
MODULE_AUTHOR("Lourival Vieira Neto <lourival.neto@ringzero.com.br>");
MODULE_DESCRIPTION("Lunatik interface to filesystem notification");

