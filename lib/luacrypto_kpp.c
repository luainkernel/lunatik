/*
* SPDX-FileCopyrightText: (c) 2026-2027 Ring Zero Desenvolvimento de Software LTDA
* SPDX-License-Identifier: MIT OR GPL-2.0-only
*/

/***
* Lua interface to ECDH key agreement.
* An object holds one private key, set at creation and held by the kernel's transform alone: the
* binding keeps no copy of it, and the transform is freed zeroed. Keys and secrets are the kernel's
* big-endian bytes, each scalar or coordinate of the curve's size, 32 bytes for P-256: a public key
* is `x || y`, the SEC1 uncompressed point without its leading `0x04`, and a shared secret is the x
* coordinate of the product, the raw ECDH output a KDF such as `crypto.hkdf` takes. The shared
* secret is a Lua string, which Lua does not zero when it collects it, nor the private key a script
* passes to the constructor, unless the runtime called `lunatik.sensitive` first: a key the kernel
* generates never is one.
* @classmod crypto_kpp
*/

#if IS_REACHABLE(CONFIG_CRYPTO_ECDH)

#define pr_fmt(fmt) KBUILD_MODNAME ": " fmt

#include <linux/math.h> /* DIV_ROUND_UP, which crypto/internal/ecc.h uses without including it */
#include <crypto/ecdh.h>
#include <crypto/internal/ecc.h>
#include <crypto/kpp.h>
#include <linux/err.h>
#include <linux/scatterlist.h>

#include "luacrypto.h"

typedef int (*luacrypto_kpp_op_t)(struct kpp_request *request);

LUACRYPTO_CHECKER(kpp, struct crypto_kpp);

LUACRYPTO_RELEASERCTX(kpp, kpp_request_free, crypto_free_kpp);

typedef struct luacrypto_kpp_curve_s {
	const char *name;
	unsigned int size;
	unsigned int id;
} luacrypto_kpp_curve_t;

static const luacrypto_kpp_curve_t luacrypto_kpp_curves[] = {
	{"ecdh-nist-p192", 24, ECC_CURVE_NIST_P192},
	{"ecdh-nist-p256", 32, ECC_CURVE_NIST_P256},
	{"ecdh-nist-p384", 48, ECC_CURVE_NIST_P384},
};

/* crypto_kpp_maxsize sizes the output buffer: 64 bytes on hisi_hpre for a 48-byte P-192 point */
static const luacrypto_kpp_curve_t *luacrypto_kpp_curve(struct crypto_kpp *tfm)
{
	const char *name = crypto_tfm_alg_name(crypto_kpp_tfm(tfm));

	for (size_t i = 0; i < ARRAY_SIZE(luacrypto_kpp_curves); i++)
		if (strcmp(name, luacrypto_kpp_curves[i].name) == 0)
			return &luacrypto_kpp_curves[i];
	return NULL;
}

/* hisi_hpre and atmel-ecc hand the peer's point to their hardware unchecked */
static bool luacrypto_kpp_isoncurve(const luacrypto_kpp_curve_t *curve, const char *peer)
{
	unsigned int ndigits = curve->size / sizeof(u64);
	u64 x[ECC_MAX_DIGITS], y[ECC_MAX_DIGITS];
	struct ecc_point point = ECC_POINT_INIT(x, y, ndigits);

	ecc_swap_digits(peer, x, ndigits);
	ecc_swap_digits(peer + curve->size, y, ndigits);
	return ecc_is_pubkey_valid_partial(ecc_get_curve(curve->id), &point) == 0;
}

/* atmel-ecc answers its chip's error status, a positive code that is not an errno */
static inline int luacrypto_kpp_errno(int ret)
{
	return ret > 0 ? -EIO : ret;
}

static int luacrypto_kpp_compute(luacrypto_ctx_t *ctx, luacrypto_kpp_op_t op, struct scatterlist *src,
	unsigned int srclen, char *output, unsigned int outputlen)
{
	struct kpp_request *request = (struct kpp_request *)ctx->request;
	struct scatterlist dst;
	DECLARE_CRYPTO_WAIT(wait);

	sg_init_one(&dst, output, outputlen);
	kpp_request_set_input(request, src, srclen);
	kpp_request_set_output(request, &dst, outputlen);
	/* hisi_hpre and atmel-ecc answer -EINPROGRESS without flagging CRYPTO_ALG_ASYNC */
	kpp_request_set_callback(request, CRYPTO_TFM_REQ_MAY_BACKLOG, crypto_req_done, &wait);
	return luacrypto_kpp_errno(crypto_wait_req(op(request), &wait));
}

/***
* Returns the public key, twice the curve's size: 64 bytes for P-256.
* @function publickey
* @treturn string `x || y`
* @raise the errno of a kernel failure, "EIO" for an engine's status that is not an errno, "not enough
*   memory" when the binding cannot allocate the key
*/
static int luacrypto_kpp_publickey(lua_State *L)
{
	luacrypto_ctx_t *ctx = luacrypto_kpp_checkctx(L, 1);
	unsigned int maxsize = crypto_kpp_maxsize(ctx->tfm);
	char *buffer = luacrypto_newbuffer(L, maxsize + 1); /* the NUL lunatik_pushexternalstring writes */

	int ret = luacrypto_kpp_compute(ctx, crypto_kpp_generate_public_key, NULL, 0, buffer, maxsize);
	return luacrypto_pushbuffer(L, buffer, ret, 0, 0, 2 * luacrypto_kpp_curve(ctx->tfm)->size);
}

/***
* Agrees a secret with a peer's public key.
* A key the curve refuses is the peer's, not the script's mistake, so it is an outcome and not an
* error, and no part of a secret is returned for it. The binding checks the key before the transform
* sees it, so no driver computes with one the curve refuses, a hardware engine included.
* @function sharedsecret
* @tparam string peer the peer's public key, `x || y`, as `publickey` returns it
* @treturn string the shared secret, of the curve's size, or nil and "EINVAL" for a key of another
*   length than `publickey`'s, a point off the curve or the point at infinity
* @raise the errno of a kernel failure, "EIO" for an engine's status that is not an errno, "not enough
*   memory" when the binding cannot allocate the secret
*/
static int luacrypto_kpp_sharedsecret(lua_State *L)
{
	luacrypto_ctx_t *ctx = luacrypto_kpp_checkctx(L, 1);
	size_t peerlen;
	const char *peer = luaL_checklstring(L, 2, &peerlen);
	const luacrypto_kpp_curve_t *curve = luacrypto_kpp_curve(ctx->tfm);
	unsigned int len = curve->size; /* the x coordinate: ECDH writes no dst_len back */
	unsigned int publiclen = 2 * len;
	struct scatterlist src;

	if (peerlen != publiclen) /* luacrypto_kpp_isoncurve and the copy below read this many bytes of it */
		return lunatik_pushfail(L, -EINVAL);
	if (!luacrypto_kpp_isoncurve(curve, peer))
		return lunatik_pushfail(L, -EINVAL);

	unsigned int maxsize = crypto_kpp_maxsize(ctx->tfm);
	/* room for the output, where the NUL lunatik_pushexternalstring writes lands, then the peer's key */
	char *buffer = luacrypto_newbuffer(L, maxsize + publiclen);
	memcpy(buffer + maxsize, peer, publiclen); /* a scatterlist maps linear memory */
	sg_init_one(&src, buffer + maxsize, publiclen);

	/* hisi_hpre refuses a shorter output and writes x first */
	int ret = luacrypto_kpp_compute(ctx, crypto_kpp_compute_shared_secret, &src, publiclen, buffer, maxsize);
	return luacrypto_pushbuffer(L, buffer, ret, 0, 0, len);
}

/***
* Returns the driver-independent name of the algorithm the transform was allocated with.
* @function algname
* @treturn string
*/
LUACRYPTO_ALGNAME(kpp, crypto_kpp_tfm(private));

/***
* Releases the transform and the private key it holds.
* A to-be-closed variable holding the object releases it the same way. Calling it again does
* nothing, and every other method raises "closed object" afterwards.
* @function close
* @treturn nil
*/
static const luaL_Reg luacrypto_kpp_mt[] = {
	{"algname", luacrypto_kpp_algname},
	{"publickey", luacrypto_kpp_publickey},
	{"sharedsecret", luacrypto_kpp_sharedsecret},
	{"__gc", lunatik_deleteobject},
	{"__close", lunatik_closeobject},
	{"close", lunatik_closeobject},
	{NULL, NULL}
};

const lunatik_class_t luacrypto_kpp_class = {
	.name = "crypto.kpp",
	.methods = luacrypto_kpp_mt,
	.release = luacrypto_kpp_release,
	.opt = LUNATIK_OPT_MONITOR,
	.owner = THIS_MODULE,
};

/* packed as the kernel's ECDH users pack it; an empty key makes the transform generate one */
static void luacrypto_kpp_setsecret(lua_State *L, struct crypto_kpp *tfm, const char *key, size_t keylen)
{
	const luacrypto_kpp_curve_t *curve = luacrypto_kpp_curve(tfm);

	if (curve == NULL)
		lunatik_throw(L, -EINVAL);
	if (key != NULL && keylen != curve->size)
		lunatik_throw(L, -EINVAL);

	struct ecdh params = {.key = (char *)key, .key_size = keylen};
	unsigned int len = crypto_ecdh_key_len(&params);
	char *secret = luacrypto_newbuffer(L, len);

	crypto_ecdh_encode_key(secret, len, &params); /* fails only for a NULL buffer or another len */
	int ret = luacrypto_kpp_errno(crypto_kpp_set_secret(tfm, secret, len));
	kfree_sensitive(secret);
	if (ret < 0)
		lunatik_throw(L, ret);
}

int luacrypto_kpp_new(lua_State *L)
{
	const char *algname = luaL_checkstring(L, 1);
	size_t keylen;
	const char *key = luaL_optlstring(L, 2, NULL, &keylen);
	lunatik_object_t *object = lunatik_newobject(L, &luacrypto_kpp_class, sizeof(luacrypto_ctx_t),
		LUNATIK_OPT_NONE);
	luacrypto_ctx_t *ctx = (luacrypto_ctx_t *)object->private;
	struct crypto_kpp *tfm = crypto_alloc_kpp(algname, 0, 0);

	if (IS_ERR(tfm))
		lunatik_throw(L, PTR_ERR(tfm));

	ctx->tfm = tfm;
	luacrypto_initctx(L, ctx, kpp_request_alloc(tfm, lunatik_gfp(lunatik_toruntime(L))), 0);
	luacrypto_kpp_setsecret(L, tfm, key, keylen);
	return 1;
}

#endif

