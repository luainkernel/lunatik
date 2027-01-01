/*
* SPDX-FileCopyrightText: (c) 2026-2027 Ring Zero Desenvolvimento de Software LTDA
* SPDX-License-Identifier: MIT OR GPL-2.0-only
*/

/***
* Linux socket buffer interface.
* @module skb
* @usage
*   -- lunatik run -c softirq <script>: raises the priority of the UDP packets the host sends
*   local netfilter = require("netfilter")
*   local nf        = require("linux.nf")
*
*   local PROTOCOL <const> = 9
*   local UDP <const>      = 17
*   local PRIORITY <const> = 6
*
*   local function prioritize(skb)
*     if skb:data():getuint8(PROTOCOL) == UDP then
*       skb:priority(PRIORITY)
*     end
*     return nf.action.ACCEPT
*   end
*
*   netfilter.register{
*     hook     = prioritize,
*     pf       = nf.proto.IPV4,
*     hooknum  = nf.inet.LOCAL_OUT,
*     priority = nf.ip.pri.FILTER,
*   }
*/

#define pr_fmt(fmt) KBUILD_MODNAME ": " fmt
#include <linux/skbuff.h>
#include <linux/filter.h>
#include <linux/if_vlan.h>
#include <linux/netdevice.h>
#include <linux/tcp.h>
#include <linux/udp.h>
#include <net/dst.h>
#include <net/dst_metadata.h>
#include <net/ip.h>
#include <net/ip6_checksum.h>
#include <net/xfrm.h>
#if defined(CONFIG_NF_CONNTRACK_MARK)
#include <net/netfilter/nf_conntrack.h>
#endif

#include "luaskb.h"

static const lunatik_class_t luaskb_class;

LUNATIK_PRIVATECHECKER(luaskb_check, luaskb_t *, &luaskb_class,
	luaL_argcheck(L, private->skb != NULL, ix, "skb is not set");
);

#define luaskb_isfraglist(skb)	(skb_shinfo(skb)->gso_type & SKB_GSO_FRAGLIST)

/* FRAGLIST GSO skbs hold segments in frag_list; skb_copy refuses to copy
 * them (ambiguous semantics: copy the container or the segments?). */
#define luaskb_checkfraglist(L, lskb, ix)				\
	luaL_argcheck(L, !luaskb_isfraglist((lskb)->skb), (ix), "FRAGLIST GSO skbs cannot be copied")

#define luaskb_csum4(skb, iph, iphlen, off)				\
	csum_tcpudp_magic((iph)->saddr, (iph)->daddr,			\
		ntohs((iph)->tot_len) - (iphlen), (iph)->protocol,	\
		skb_checksum((skb), (off),				\
			ntohs((iph)->tot_len) - (iphlen), 0))

#define luaskb_csum6(skb, ip6h, off)					\
	csum_ipv6_magic(&(ip6h)->saddr, &(ip6h)->daddr,			\
		ntohs((ip6h)->payload_len), (ip6h)->nexthdr,		\
		skb_checksum((skb), (off),				\
			ntohs((ip6h)->payload_len), 0))

#define luaskb_seed4(iph, iphlen)					\
	~csum_tcpudp_magic((iph)->saddr, (iph)->daddr,			\
		ntohs((iph)->tot_len) - (iphlen), (iph)->protocol, 0)

#define luaskb_seed6(ip6h)						\
	~csum_ipv6_magic(&(ip6h)->saddr, &(ip6h)->daddr,		\
		ntohs((ip6h)->payload_len), (ip6h)->nexthdr, 0)

/***
* Represents a socket buffer (`sk_buff`).
* This is a userdata object handed to the hooks that receive packets; it is
* `SINGLE`, so it cannot be shared with another runtime, and so are the views
* `skb:data()` returns.
*
* A `netfilter` hook callback receives one and `tc_ctx:skb()` returns one, valid only while that
* callback runs: once it returns, every method raises `skb is not set`, and the views that
* `skb:data()` returned are cleared too. `skb:copy()` keeps a packet past the callback, but not its
* device: once the callback returns, a copy's `ifindex()` returns nil and its `forward()` raises.
* @type skb
*/

/***
* @function __len
* @treturn integer skb length in bytes
*/
LUNATIK_INTEGERGETTER(luaskb_len, luaskb_check, private->skb->len);

#define luaskb_hook(lskb)	((lskb)->hook != NULL ? (luaskb_t *)(lskb)->hook->private : (lskb))

static inline struct net_device *luaskb_dev(luaskb_t *lskb)
{
	luaskb_t *hook = luaskb_hook(lskb);
	return hook->gen == lskb->gen ? hook->skb->dev : NULL;
}

static inline bool luaskb_isipsec(struct sk_buff *skb)
{
	struct xfrm_offload *xo = xfrm_offload(skb);
	struct sec_path *sp = skb_sec_path(skb);

	return xo != NULL && !(xo->flags & XFRM_GRO) && sp->xvec[sp->len - 1]->xso.dir != XFRM_DEV_OFFLOAD_IN;
}

static inline bool luaskb_ismacsec(struct sk_buff *skb)
{
	struct metadata_dst *md = skb_metadata_dst(skb);

	return md != NULL && md->type == METADATA_MACSEC;
}

static inline bool luaskb_isoffloaded(luaskb_t *lskb)
{
	struct sk_buff *skb = luaskb_hook(lskb)->skb;

	return lskb->hook != NULL && (luaskb_isipsec(skb) || (luaskb_ismacsec(skb) && !netif_is_macsec(skb->dev)));
}

/***
* @function ifindex
* @treturn integer network interface index, or nil if not available
*/
static int luaskb_ifindex(lua_State *L)
{
	luaskb_t *lskb = luaskb_check(L, 1);
	struct net_device *dev = luaskb_dev(lskb);
	lunatik_pushoptinteger(L, dev, dev->ifindex);
	return 1;
}

/***
* Reads, when called, the name of the device `skb:ifindex()` indexes: a device
* created or renamed after the script loaded reads its current name. A frame that races a rename
* of its device may read a mix of the two names, and the first frame after the rename completes
* reads the new one.
* @function ifname
* @treturn string network interface name, at most 15 bytes, or nil when the skb has no device
*/
static int luaskb_ifname(lua_State *L)
{
	luaskb_t *lskb = luaskb_check(L, 1);
	struct net_device *dev = luaskb_dev(lskb);
	lua_pushstring(L, dev ? dev->name : NULL);
	return 1;
}

/***
* @function vlan
* @treturn integer VLAN tag ID, or nil if not present
*/
static int luaskb_vlan(lua_State *L)
{
	luaskb_t *lskb = luaskb_check(L, 1);
	struct sk_buff *skb = lskb->skb;
	lunatik_pushoptinteger(L, skb_vlan_tag_present(skb), skb_vlan_tag_get_id(skb));
	return 1;
}

/***
* Reads the flow hash the skb carries (`skb->hash`), the value an eBPF program reads as
* `__sk_buff.hash`. It is read as it stands and never computed: a packet nothing hashed yet
* reads 0.
* @function hash
* @treturn integer 32-bit flow hash, or 0 if none is set
*/
LUNATIK_INTEGERGETTER(luaskb_hash, luaskb_check, private->skb->hash);

#define luaskb_checklinear(L, lskb, ix)								\
	luaL_argcheck((L), (lskb)->kfunc ? !skb_is_nonlinear((lskb)->skb) : !skb_linearize((lskb)->skb),	\
		(ix), "skb is not linear")

static inline bool luaskb_writable(luaskb_t *lskb)
{
	struct sk_buff *skb = lskb->skb;

	if (lskb->kfunc)
		return !skb_cloned(skb) || skb_clone_writable(skb, skb->len);
	return skb_ensure_writable(skb, skb->len) == 0;
}

#define luaskb_checkwritable(L, lskb, ix)	\
	luaL_argcheck((L), luaskb_writable(lskb), (ix), "skb is not writable")

static void luaskb_copybits(lua_State *L, luaskb_t *lskb)
{
	struct sk_buff *skb = lskb->skb;
	int headroom = skb_headroom(skb); /* copied as skb_copy() copies it, so each view's start lies in the copy */
	size_t size = headroom + skb->len;

	if (size > lskb->size) {
		lskb->bytes = lunatik_checknull(L, lunatik_realloc(L, lskb->bytes, lskb->size, size));
		lskb->size = size;
	}
	lunatik_try(L, skb_copy_bits, skb, -headroom, lskb->bytes, size);
	lskb->copied = true;
}

static lunatik_object_t *luaskb_pushview(lua_State *L, lunatik_object_t **view)
{
	if (*view != NULL)
		lunatik_getregistry(L, *view);
	else { /* luaskb_attach, or a copy's first call for the layer */
		lunatik_object_t *object = luadata_new(L, LUNATIK_OPT_SINGLE);
		lunatik_register(L, -1, object);
		lunatik_getobject(object);
		*view = object;
	}
	return *view;
}

#define luaskb_ispresent(skb, start)	((start) != NULL && (start) <= skb_tail_pointer(skb))
#define luaskb_end(skb)			((skb)->data + (skb)->len)
#define luaskb_incopy(lskb, start)	((lskb)->bytes + ((start) - (lskb)->skb->head))

static unsigned char *luaskb_start(struct sk_buff *skb, int layer)
{
	switch (layer) {
	case LUASKB_NET:
		return skb_network_header(skb);
	case LUASKB_MAC:
		return skb_mac_header_was_set(skb) ? skb_mac_header(skb) : NULL;
	default:
		return skb->data;
	}
}

/***
* Linearizes the skb, gives it a head of its own where a clone shares it, as a packet socket's
* does, and returns a view from where `layer` starts to the end of the packet: "net" at the
* network header and "mac" at the MAC header, or, with no `layer`, at `skb->data`, where the
* packet starts as the hook sees it: the network header in an IPv4 or IPv6 netfilter hook and the
* MAC header in a tc callback. In a tc callback the skb is neither linearized nor unshared: one
* whose head a clone shares returns a read only view, whose setters raise "read only", and so does a
* non-linear one, over a copy of the packet the callback's first `data` makes (`skb_copy_bits`)
* into a buffer the skb keeps. The buffer grows to the largest packet the runtime has seen, with the
* headroom before it, and keeps that size.
*
* The skb keeps one view per start: the view with no layer and the "net" and "mac"
* views are three objects, and a second call returns the same view, ending at the
* end of the packet as it is then: a `resize` alone does not move a view's end. The skb stays
* linear once a view is taken, and in a netfilter hook its head its own, while a non-linear one in a
* tc callback is never resized, so no later call moves the bytes a view reads. A view is valid until
* the callback that received the skb returns, or, for a copy, until the copy is collected: afterwards
* its length is 0 and every access raises "out of bounds".
* @function data
* @tparam[opt] string layer "net" or "mac"
* @treturn data the view, or nil when the layer's header is not set or lies past the tail
* @raise if the skb is not linear after a failed linearization, if it is not writable after a failed
* unshare, if layer is invalid, or, in a tc callback, "not enough memory" when the buffer cannot grow
* to hold a non-linear skb and `EFAULT` when its copy fails, as it does on 6.12 and later for a
* fragment in memory the kernel does not read
*/
static int luaskb_data(lua_State *L)
{
	luaskb_t *lskb = luaskb_check(L, 1);
	luaL_argcheck(L, lskb->kfunc || !skb_linearize(lskb->skb), 1, "skb is not linear");
	bool writable = luaskb_writable(lskb);
	luaL_argcheck(L, writable || lskb->kfunc, 1, "skb is not writable");

	struct sk_buff *skb = lskb->skb;
	static const char *const layers[] = {"net", "mac", NULL};
	int layer = lua_isnoneornil(L, 2) ? LUASKB_DATA : luaL_checkoption(L, 2, NULL, layers);
	unsigned char *start = luaskb_start(skb, layer);

	if (!luaskb_ispresent(skb, start))
		lua_pushnil(L);
	else if (skb_is_nonlinear(skb)) { /* only a tc callback leaves it so */
		if (!lskb->copied)
			luaskb_copybits(L, lskb);
		luadata_reset(luaskb_pushview(L, &lskb->view[layer]), luaskb_incopy(lskb, start),
			luaskb_end(skb) - start, LUADATA_OPT_READONLY);
	}
	else
		luadata_reset(luaskb_pushview(L, &lskb->view[layer]), start, luaskb_end(skb) - start,
			writable ? LUADATA_OPT_NONE : LUADATA_OPT_READONLY);
	return 1;
}

/***
* Expands (skb_put_zero) or shrinks (pskb_trim_rcsum) the skb data area; the bytes an
* expansion adds read as zeros, and a shrink keeps the checksum a received skb carries. The
* skb is linearized and unshared first, as `data` does, so `n` is the length of the whole packet,
* which `#skb` returns afterwards. In a tc callback the skb is neither linearized nor unshared, and a
* non-linear one, or one whose head a clone shares, raises.
* @function resize
* @tparam integer n desired size in bytes, from 0 up to `UINT_MAX`
* @treturn boolean `true` once resized, and `false`, with the skb as it was, when an expansion
*   does not fit in the tailroom or a shrink would cut the checksum field the stack has yet to
*   fill, as a TCP segment's on the way out
* @raise if out of bounds, if the skb is not linear, in a tc callback or after a failed
* linearization, or if it is not writable, in a tc callback or after a failed unshare
*/
static int luaskb_resize(lua_State *L)
{
	luaskb_t *lskb = luaskb_check(L, 1);
	struct sk_buff *skb = lskb->skb;
	size_t new_size = (size_t)lunatik_checkinteger(L, 2, 0, UINT_MAX);
	luaskb_checklinear(L, lskb, 1);
	luaskb_checkwritable(L, lskb, 1);
	size_t cur_size = skb->len;

	if (new_size <= cur_size)
		lua_pushboolean(L, pskb_trim_rcsum(skb, new_size) == 0);
	else {
		size_t needed = new_size - cur_size;
		bool fits = skb_tailroom(skb) >= needed;
		if (fits)
			skb_put_zero(skb, needed);
		lua_pushboolean(L, fits);
	}
	if (lskb->kfunc)
		bpf_compute_data_pointers(skb); /* moves the packet's end a tc program reads as data_end */
	return 1;
}

#define luaskb_csumend(off, proto)						\
	((off) + ((proto) == IPPROTO_TCP ? offsetofend(struct tcphdr, check) :	\
	 (proto) == IPPROTO_UDP ? offsetofend(struct udphdr, check) : 0))
#define luaskb_iswhole4(skb, iph, off, proto)						\
	((iph)->ihl >= 5 && ntohs((iph)->tot_len) >= ip_hdrlen(skb) &&			\
	 skb_network_offset(skb) + ntohs((iph)->tot_len) <= (skb)->len &&		\
	 luaskb_csumend(off, proto) <= (skb)->len)
#define luaskb_iswhole6(skb, ip6h, off)							\
	((off) + ntohs((ip6h)->payload_len) <= (skb)->len &&				\
	 luaskb_csumend(off, (ip6h)->nexthdr) <= (skb)->len)

static inline void luaskb_csum(struct sk_buff *skb, int off, u8 proto, __sum16 csum)
{
	if (proto == IPPROTO_UDP)
		((struct udphdr *)(skb->data + off))->check = csum;
	else if (proto == IPPROTO_TCP)
		((struct tcphdr *)(skb->data + off))->check = csum;
}

#define luaskb_ispending(skb, off)							\
	((skb)->ip_summed == CHECKSUM_PARTIAL && skb_checksum_start(skb) == (skb)->data + (off) &&	\
	 !luaskb_isfraglist(skb))
#define luaskb_issummable(skb, proto)							\
	(((proto) == IPPROTO_TCP || (proto) == IPPROTO_UDP) &&				\
	 (skb)->ip_summed != CHECKSUM_PARTIAL && !skb_is_gso(skb))

static inline void luaskb_setcsum4(struct sk_buff *skb, struct iphdr *iph, int off, u8 proto)
{
	if (luaskb_ispending(skb, off))
		luaskb_csum(skb, off, proto, luaskb_seed4(iph, ip_hdrlen(skb)));
	else if (luaskb_issummable(skb, proto)) {
		luaskb_csum(skb, off, proto, 0);
		luaskb_csum(skb, off, proto, luaskb_csum4(skb, iph, ip_hdrlen(skb), off) ?: CSUM_MANGLED_0);
		skb->ip_summed = CHECKSUM_NONE;
	}
}

static inline void luaskb_setcsum6(struct sk_buff *skb, struct ipv6hdr *ip6h, int off)
{
	if (luaskb_ispending(skb, off))
		luaskb_csum(skb, off, ip6h->nexthdr, luaskb_seed6(ip6h));
	else if (luaskb_issummable(skb, ip6h->nexthdr)) {
		luaskb_csum(skb, off, ip6h->nexthdr, 0);
		luaskb_csum(skb, off, ip6h->nexthdr, luaskb_csum6(skb, ip6h, off) ?: CSUM_MANGLED_0);
		skb->ip_summed = CHECKSUM_NONE;
	}
}

/***
* Recomputes IP and transport-layer (TCP/UDP) checksums and writes them into the packet.
* On IPv4 it recomputes the header checksum and the TCP or UDP checksum; on IPv6, the TCP or UDP
* checksum when that header follows the fixed one. An IPv4 fragment gets its header checksum alone:
* the TCP or UDP checksum covers the whole datagram, which no fragment holds. What it writes in the
* TCP or UDP checksum field follows what the stack does with that field afterwards:
*
* - where the checksum pending is another header's, as an inner one of a VXLAN or Geneve packet,
*   or the packet is a GSO one that keeps the headers of its segments or has no checksum pending
*   at that header, it leaves the field as it is;
* - otherwise, where the stack or the device completes that header's checksum on the way out, as for
*   the TCP segments the host sends, it writes the pseudo-header sum the completion starts from, and
*   the field then reads back that sum, not the checksum. The completion sums to the end of the
*   packet, so it also sums the bytes past an IP length the script shortened without `resize`;
* - elsewhere it writes the complete checksum, and the stack no longer checks the packet against a
*   sum the device took on receipt.
*
* A packet that is neither IPv4 nor IPv6, an IPv6 packet with extension headers, a packet whose IP
* header gives a length past its end, or on IPv4 shorter than the header or an IHL below 5, and one
* that is not an IPv4 fragment and is too short to hold its TCP or UDP checksum field are left
* unchanged; `resize` does not rewrite that length. The skb is linearized and unshared first, as
* `data` does; in a tc callback it is neither, and a non-linear one, or one whose head a clone
* shares, raises.
* @function checksum
* @raise if the skb is not linear, in a tc callback or after a failed linearization, or if it is not
* writable, in a tc callback or after a failed unshare
*/
static int luaskb_checksum(lua_State *L)
{
	luaskb_t *lskb = luaskb_check(L, 1);
	struct sk_buff *skb = lskb->skb;
	luaskb_checklinear(L, lskb, 1);
	luaskb_checkwritable(L, lskb, 1);

	if (skb->protocol == htons(ETH_P_IP)) {
		struct iphdr *iph = ip_hdr(skb);
		int off = skb_network_offset(skb) + ip_hdrlen(skb);
		u8 proto = ip_is_fragment(iph) ? 0 : iph->protocol;
		if (!luaskb_iswhole4(skb, iph, off, proto))
			return 0;
		ip_send_check(iph);
		luaskb_setcsum4(skb, iph, off, proto);
	}
	else if (skb->protocol == htons(ETH_P_IPV6)) {
		struct ipv6hdr *ip6h = ipv6_hdr(skb);
		int off = skb_network_offset(skb) + sizeof(struct ipv6hdr);
		if (!luaskb_iswhole6(skb, ip6h, off))
			return 0;
		luaskb_setcsum6(skb, ip6h, off);
	}
	return 0;
}

/***
* Transmits a copy of the skb, from its MAC header on, out of `skb->dev`, the device
* `skb:ifindex()` names. The copy's linear bytes are its own, so a write through a view after
* `forward()` does not reach the frame it sent.
* The original is untouched and still takes the hook's verdict, so a callback that forwards a
* packet returns `DROP` to not send it twice.
* @function forward
* @raise if skb has no device, is a copy that would leave unencrypted where its device encrypts
* the original by IPsec or MACsec offload, MAC header is not set or is past the data, or the copy's
* allocation fails
*/
static int luaskb_forward(lua_State *L)
{
	luaskb_t *lskb = luaskb_check(L, 1);
	struct sk_buff *skb = lskb->skb;
	struct net_device *dev = luaskb_dev(lskb);

	luaL_argcheck(L, dev != NULL, 1, "skb has no device");
	luaL_argcheck(L, !luaskb_isoffloaded(lskb), 1, "copy would leave unencrypted");
	luaL_argcheck(L, skb_mac_header_was_set(skb), 1, "MAC header not set");
	luaL_argcheck(L, skb_mac_header(skb) <= skb->data, 1, "MAC header past the data");

	struct sk_buff *nskb = lunatik_checknull(L, pskb_copy(skb, GFP_ATOMIC));
	size_t maclen = skb->data - skb_mac_header(skb);

#if (LINUX_VERSION_CODE < KERNEL_VERSION(7, 1, 0))
	skb_shinfo(nskb)->flags |= skb_shinfo(skb)->flags & SKBFL_SHARED_FRAG;
#endif
	nskb->dev = dev;
	memcpy(skb_push(nskb, maclen), skb_mac_header(skb), maclen); /* pskb_copy copies from skb->data */
	dev_queue_xmit(nskb);
	return 0;
}

#if defined(CONFIG_NF_CONNTRACK_MARK)
/***
* Gets or sets the conntrack mark: with no argument or nil reads it, with `value` sets
* it. Returns the current (or new) mark, or nil if no conntrack is associated.
* Present only on a kernel built with `CONFIG_NF_CONNTRACK_MARK`: elsewhere the method is nil,
* and a script that may run there tests `skb.connmark` before calling it.
* @function connmark
* @tparam[opt] integer value 32-bit mark to set, from 0 up to `U32_MAX`
* @treturn integer 32-bit connmark, or nil if no conntrack is associated
* @raise if `value` is out of bounds
*/
static int luaskb_connmark(lua_State *L)
{
	luaskb_t *lskb = luaskb_check(L, 1);
	bool set = !lua_isnoneornil(L, 2);
	u32 value = set ? (u32)lunatik_checkinteger(L, 2, 0, U32_MAX) : 0;
	enum ip_conntrack_info ctinfo;
	struct nf_conn *ct = nf_ct_get(lskb->skb, &ctinfo);

	if (ct && set)
		WRITE_ONCE(ct->mark, value);
	lunatik_pushoptinteger(L, ct, (lua_Integer)(u32)READ_ONCE(ct->mark));
	return 1;
}
#endif /* CONFIG_NF_CONNTRACK_MARK */

#define luaskb_integer(name, field) \
static int luaskb_##name(lua_State *L) \
{ \
	luaskb_t *lskb = luaskb_check(L, 1); \
	struct sk_buff *skb = lskb->skb; \
	if (!lua_isnoneornil(L, 2)) \
		skb->field = (typeof(skb->field))lunatik_checkinteger(L, 2, 0, U32_MAX); \
	lua_pushinteger(L, skb->field); \
	return 1; \
}

/***
* Gets or sets the packet mark: with no argument or nil reads it, with `value` sets it.
* @function mark
* @tparam[opt] integer value the new packet mark, from 0 up to `U32_MAX`
* @treturn integer the packet mark
* @raise if `value` is out of bounds
*/
luaskb_integer(mark, mark);

/***
* Gets or sets the packet priority: with no argument or nil reads it, with `value` sets it.
* @function priority
* @tparam[opt] integer value the new packet priority, from 0 up to `U32_MAX`
* @treturn integer the packet priority
* @raise if `value` is out of bounds
*/
luaskb_integer(priority, priority);

static int luaskb_copy(lua_State *L);

static void luaskb_release(void *private)
{
	luaskb_t *lskb = (luaskb_t *)private;
	lunatik_object_t *view;
	luaskb_foreachview(lskb, layer, view)
		luadata_close(view);
	if (lskb->skb)
		kfree_skb(lskb->skb);
	if (lskb->hook)
		lunatik_putobject(lskb->hook);
	lunatik_free(lskb->bytes);
}

static int luaskb_gc(lua_State *L)
{
	luaskb_t *lskb = (luaskb_t *)lunatik_checkobjectclass(L, 1, &luaskb_class)->private;

	lunatik_object_t *view;
	if (lskb != NULL) /* a constructor that raised left no private */
		luaskb_foreachview(lskb, layer, view) {
			luadata_clear(view); /* the release may run on a kernel worker, beside the view's reader */
			lunatik_unregister(L, view);
		}
	return lunatik_deleteobject(L);
}

static const luaL_Reg luaskb_lib[] = {
	{NULL, NULL}
};

static const luaL_Reg luaskb_mt[] = {
	{"__gc",     luaskb_gc},
	{"__len",    luaskb_len},
	{"ifindex",  luaskb_ifindex},
	{"ifname",   luaskb_ifname},
	{"vlan",     luaskb_vlan},
	{"hash",     luaskb_hash},
	{"data",     luaskb_data},
	{"resize",   luaskb_resize},
	{"checksum", luaskb_checksum},
	{"forward",  luaskb_forward},
	{"copy",     luaskb_copy},
#if defined(CONFIG_NF_CONNTRACK_MARK)
	{"connmark", luaskb_connmark},
#endif
	{"mark",     luaskb_mark},
	{"priority", luaskb_priority},
	{NULL, NULL}
};

static const lunatik_class_t luaskb_class = {
	.name    = "skb",
	.methods = luaskb_mt,
	.release = luaskb_release,
	.opt = LUNATIK_OPT_SOFTIRQ | LUNATIK_OPT_SINGLE,
	.owner   = THIS_MODULE,
};

/***
* Returns an independent copy of the skb with its own data buffer.
* The skb is linearized before copying to avoid failures on fragmented skbs
* (e.g. bridged traffic with paged data). In a tc callback the skb is not
* linearized, and a non-linear one raises.
* A view of the copy that `data()` returns is valid until the copy is collected,
* and is then cleared as a view of a callback's skb is when the callback returns.
* The copy reads the device of the skb it was made from until the callback that received
* the original returns, so `forward()` sends it out of that device until then; afterwards
* it reads none, and neither does a copy made from it. A copy carries no route, no
* conntrack entry and no skb extension, so its `connmark()` returns nil and its `forward()`
* raises where the device encrypts the original by IPsec or MACsec offload.
* @function copy
* @treturn skb
* @raise if skb is FRAGLIST GSO, if the skb is not linear, in a tc callback or after a failed
* linearization, or if copy allocation fails
*/
static int luaskb_copy(lua_State *L)
{
	luaskb_t *lskb = luaskb_check(L, 1);
	luaskb_checkfraglist(L, lskb, 1);
	luaskb_checklinear(L, lskb, 1);

	lunatik_object_t *object = lunatik_newobject(L, &luaskb_class, sizeof(luaskb_t), LUNATIK_OPT_NONE);
	luaskb_t *copy = (luaskb_t *)object->private;
	copy->skb = lunatik_checknull(L, skb_copy(lskb->skb, GFP_ATOMIC));
	copy->skb->dev = NULL; /* skb_copy holds no reference on it */
	skb_dst_drop(copy->skb); /* a route's dst_ops live in its namespace, which a kept copy can outlive */
	nf_reset_ct(copy->skb); /* a held entry keeps its namespace from being torn down */
	skb_ext_reset(copy->skb); /* xfrm states outlive their namespace, and an MCTP flow's socket holds it */
	copy->hook = lskb->hook != NULL ? lskb->hook : lunatik_toobject(L, 1);
	lunatik_getobject(copy->hook);
	copy->gen = lskb->gen;
	return 1;
}

lunatik_object_t *luaskb_attach(lua_State *L, bool kfunc)
{
	lunatik_require(L, &luaskb_class);
	lunatik_object_t *object = lunatik_newobject(L, &luaskb_class, sizeof(luaskb_t), LUNATIK_OPT_NONE);
	luaskb_t *lskb = (luaskb_t *)object->private;
	lskb->kfunc = kfunc;
	luaskb_foreachlayer(layer)
		luaskb_pushview(L, &lskb->view[layer]);
	lua_pop(L, LUASKB_VIEWS);
	return object;
}
EXPORT_SYMBOL(luaskb_attach);

LUNATIK_CLASSES(skb, &luaskb_class);
LUNATIK_NEWLIB(skb, luaskb_lib, luaskb_classes);

static int __init luaskb_init(void)
{
	return 0;
}

static void __exit luaskb_exit(void)
{
}

module_init(luaskb_init);
module_exit(luaskb_exit);
MODULE_LICENSE("Dual MIT/GPL");
MODULE_VERSION(LUNATIK_RELEASE);
MODULE_AUTHOR("Lourival Vieira Neto <lourival.neto@ringzero.com.br>");
MODULE_AUTHOR("Carlos Carvalho <carloslack@gmail.com>");
MODULE_AUTHOR("Mohammad Shehar Yaar Tausif <sheharyaar48@gmail.com>");
MODULE_DESCRIPTION("Lunatik interface to socket buffers");

