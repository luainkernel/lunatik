# Lunatik Tests

Integration tests for lunatik kernel modules. Output follows
[KTAP](https://docs.kernel.org/dev-tools/ktap.html) format.

## Requirements

- Lunatik installed: `sudo make install`
- Root privileges
- A kernel built with `CONFIG_SYMBOLIC_ERRNAME`, the default where `PRINTK` is:
  the suites assert the errno names `linux.errname` gives, which are all
  "unknown" without it, so `tests/lib.sh` skips every script there. A kernel
  whose config cannot be read runs them.

Optional tools, without which the suites that need them skip:

- `bpftool`, from `linux-tools-$(uname -r)`: bpf, scx, tc, xdp
- `clang`: scx, tc, xdp
- `tc`: tc
- `gcc`, which builds the userspace peers: device, examples, netlink, socket
- `genl`: netlink
- `iw` and the `mac80211_hwsim` module: netlink
- `nsenter`: netlink, notifier, socket, tc
- `nft`: skb, socket
- `setarch`: probe, rcu, signal
- `taskset`: netfilter, probe, scx, xdp
- `lunatic`: luac

The scx, tc and xdp suites also need the modules built with the kernel's
BTF: run `sudo make btf_install` before `make`. The install suite builds a
module against the running kernel's build tree, `/lib/modules/$(uname -r)/build`,
and skips without it.

## Running

All suites (reloads the modules before and unloads after):

```
sudo lunatik test
```

The run exits non-zero when a case fails, and when a suite exits non-zero
without counting a failure, which the run names and counts as one.

Individual suite:

```
sudo lunatik test <suite>          # e.g. runtime, socket, thread, ...
```

Or invoke the harness directly (no reload):

```
sudo bash tests/run.sh
sudo bash tests/runtime/run.sh
sudo bash tests/runtime/refcnt_leak.sh
```

## Suites

### bpf

Tests for the `bpf` module (pinned eBPF map access). Requires
`bpftool`; skipped when it is not available.

- **map_values**: creates a pinned hash map with `bpftool`, then exercises
  `lookup`, `update` (flag semantics included, and `false` for a new key on a
  full map, which an overwrite and an insert after a delete are not),
  `delete`, `remove`, `next`
  driving a generic `for`, `info` and the lifecycle after `close`;
  also asserts that the key-value handle carries no queue methods, that
  a type error names it `bpf.hash` and that its methods refuse another
  class's object naming `bpf.hash or bpf.queue`, and that `bpf.hash`
  rejects non-map paths, every other map type and mismatched key/value
  sizes.
- **array**: array map coverage — update/lookup by packed index,
  zero-filled reads of unwritten indexes, out-of-range lookup and
  update, `delete`/`remove` rejection, full index iteration and the
  cross-type constructor rejection.
- **lru**: LRU hash round-trip (update, lookup, remove, delete) and the
  cross-type constructor rejection.
- **lpm**: longest-prefix-match maps keyed by an IPv4 and by an IPv6
  prefix — an address under two nested prefixes answered by the longer,
  one under the shorter alone by it and one under neither by `nil`, the
  shorter answering once the longer is deleted, `false` deleting a prefix
  the map does not hold, `next` raising `EOPNOTSUPP`, a prefix longer
  than the address refused, `false` for a new prefix on a full map,
  which an overwrite is not, `remove` raising `EOPNOTSUPP`, `info` and the
  cross-type constructor rejection both ways.
- **queue**: queue map coverage — push/peek/pop in FIFO order, empty-map
  `nil`, full-map `false` and `BPF_EXIST` overwriting the oldest, invalid
  push flags, the absence of key-value methods on the handle, the class
  name `bpf.queue` a type error quotes and the refusal of another class's
  object, the cross-type constructor rejection and metadata with
  `key_size` 0.
- **stack**: the same for LIFO stack maps.
- **map**: the `bpf.map` layer — scalar, multi-value and `struct` codec
  specs, a `struct` value and key read and written as a table keyed by field
  name, with the bytes at each field's offset, a field marked `bigendian`
  reading back the number written, and a value lacking a field
  raising and storing nothing, the table proxy (assignment, `E2BIG` for a new key assigned to a
  full hash, `nil` delete, `pairs`, `<close>`
  and function-named keys as plain map keys) over hash, array and
  lru_hash, a longest-prefix-match map indexed by an address answering
  its longest prefix, whose `pairs` raises `EOPNOTSUPP`,
  the queue and stack objects (`push`/`pop`/`peek`, FIFO and
  LIFO order, empty `nil`, full `false`, `info`), spec size validation,
  the refusal of a table spec with no `fields` and the cross-type rejection.
- **map_softirq**: opens and exercises the hash map while loading a
  softirq runtime (atomic-context allocator path).
- **probe**: a hardirq runtime's body, which runs with IRQs on, closes a
  hash map and a queue map, and the pre handler of a kprobe on the
  personality syscall, which `setarch` makes, sees the close of each raise
  `not allowed with IRQs disabled` and then reads its `info`, which the
  refusal left open. The maps stay pinned, so the handler's close is never
  their last reference, and a module without the refusal closes them there
  and fails the case (skips without `CONFIG_KPROBES` or `setarch`).
- The harness also cross-checks a Lua-written value with
  `bpftool map lookup` (kernel-to-userspace interop), and reads the same way
  the bytes of the `bigendian` field **map** wrote, most significant first.

### crypto

Covers the `crypto` module: `shash`, `skcipher`, `aead`, `rng`, `sig`, `kpp`,
`hkdf`, `comp`.

Each case skips where the kernel's configuration, which `tests/lib.sh`'s `lacks`
reads, lacks the option of a class it reaches, `CONFIG_CRYPTO_HASH2` for `shash`
and the `hkdf` over it, `CONFIG_CRYPTO_SKCIPHER2` for `skcipher`,
`CONFIG_CRYPTO_AEAD2` for `aead`, `CONFIG_CRYPTO_RNG2` for `rng`,
`CONFIG_CRYPTO_SIG2` for `sig` and `CONFIG_CRYPTO_ACOMP2` for `comp`, without
which the class's constructor raises `EOPNOTSUPP`; a constructor that raises it
where the configuration has the option fails the case. **async** and **seed**
skip without `cryptd` and `ansi_cprng`, which select the APIs they reach.

- **shash**: `sha256` and `hmac(sha256)` report a 32-byte digest and match
  known digests in one shot, in `init`/`update`/`final` parts and through
  `finup`, and a state exported from one hasher and imported into another
  finishes to the same digest; `sha256` names itself through `algname`, and an
  unknown name is `ENOENT`. Skipped where the kernel serves no `sha256` or no
  `hmac(sha256)`, which the script allocates before its cases.
- **skcipher**: `cbc(aes)` encrypts and decrypts a known vector and reports a
  16-byte IV and block, refuses a short key, a short IV and data that is not a
  whole number of blocks with `EINVAL` and an unknown algorithm name with
  `ENOENT`, encrypts and decrypts empty data to an empty string, survives 5000
  round trips and names itself through `algname`, and
  `ecb(aes)` round-trips with no IV. Skipped where the kernel serves no
  `cbc(aes)` or no `ecb(aes)`, which the script allocates before its cases.
- **aead**: `gcm(aes)` encrypts and decrypts a known vector with associated
  data and reports a 12-byte IV and the tag size it was set to, refuses a
  short key, an invalid tag size and a short IV with `EINVAL` and an unknown
  algorithm name with `ENOENT`, answers a
  truncated or tampered tag with nil and `EBADMSG`, round-trips without associated
  data, an empty plaintext with and without it, and 5000 times, and names itself
  through `algname`.
  `authenc(digest_null,ecb(cipher_null))`, keyed with an empty authentication and
  encryption key, reports no IV and a zero-byte tag, and encrypts and decrypts
  an empty input to an empty string and any other to itself.
  Skipped where the kernel serves no `gcm(aes)` or, without `CONFIG_CRYPTO_AUTHENC`
  or `CONFIG_CRYPTO_NULL`, no `authenc(digest_null,ecb(cipher_null))`, which the
  script allocates before its cases.
- **rng**: `stdrng` gives the number of bytes asked for through `generate`,
  with or without additional input, and `getbytes`, also after a reset without
  a seed, refuses 0 bytes as out of bounds and an additional input or a seed
  that is not a string, and names itself through `algname`; an unknown
  algorithm name is refused with `ENOENT`;
  `drbg_nopr_hmac_sha512`, a DRBG named by its driver,
  gives bytes after a reset with a seed and reports a seed size of 0. Skipped
  where the kernel serves no `stdrng` or no `drbg_nopr_hmac_sha512`, which the
  script allocates before its cases.
- **sig**: each verifier is allocated by its 6.13 name, `x962(ecdsa-nist-p256)`
  or `pkcs1(rsa,sha256)`, and on `ENOENT` by the name of 6.12 and earlier,
  `ecdsa-nist-p256` or `pkcs1pad(rsa,sha256)`. ECDSA verifies the P-256 vector of
  the kernel's `testmgr.h` that signs a SHA-256 digest, also with that digest
  padded to 65535 bytes, and answers false and `EKEYREJECTED` for a byte of `s`
  or of the digest flipped, `EBADMSG` for bytes that are not DER and for an empty
  signature, `EINVAL` for an `r` of 34 bytes; `algname` is the name allocated and
  `maxsize` 72 under `x962` and 32 under the older name. RSA verifies a 2048-bit
  pair openssl signed over the SHA-256 of a message, reports a `maxsize` of 256,
  and answers false and `EKEYREJECTED` for a flipped digest and `EINVAL` for a
  signature a byte short. `setpubkey` refuses with `EINVAL` a compressed point, a
  point a byte short, a point off the curve and an RSA modulus of 256 bits, and
  with `EBADMSG` a truncated RSA key; after any of them, as before a key is set,
  `verify` and `maxsize` raise `ENOKEY`, and the point set again verifies. A
  signature or a digest past 65535 bytes and an empty digest are refused as out
  of bounds. `rsa`, where the RSA verifier allocated is `pkcs1pad`, raises
  `ENOKEY` from `maxsize` and `verify` before its key and after a truncated one,
  where `rsa_max_size` would dereference a NULL modulus, takes the key, reports 256
  and raises `ENOSYS` from `verify`; where the verifier is `pkcs1` it is `ENOENT`.
  An unknown name is `ENOENT`. Skipped where the kernel serves neither name of
  the ECDSA or of the RSA verifier, which the script allocates before its cases.
- **kpp**: `ecdh-nist-p256`, `ecdh-nist-p384` and, where the kernel serves it,
  `ecdh-nist-p192`, each with the private key of its curve's vector in the
  kernel's `testmgr.h`, answer its public key and, with its peer's key, its
  shared secret.
  Two generated `ecdh-nist-p256` keys differ and agree a 32-byte secret both ways
  over 64-byte public keys, two `ecdh-nist-p384` ones a 48-byte secret over
  96-byte keys, two allocated by the driver name `ecdh-nist-p256-generic` a
  32-byte secret over 64-byte keys, and two `ecdh-nist-p192` ones, where the
  kernel generates a key for it, a 24-byte secret over 48-byte keys: the generic
  ECDH of v6.10 and later raises `EINVAL`, and FIPS mode, which serves no P-192,
  `ENOENT`.
  A sender's generated key wraps a string with `gcm(aes)` under an
  `hkdf` of its secret with a key generated in the kernel, which unwraps it from
  the sender's public key. `sharedsecret` answers nil and `EINVAL` for the peer's
  key off the curve, 63 and 65 bytes long, (1, 1), the point at infinity, whose
  bytes are all zero, and coordinates of all `0xff` bytes, past the prime, and
  the P-256 vector's peer then still agrees; a generated `ecdh-nist-p384` key answers the same for
  the last three, of 96 bytes. A driver's own refusal raises, so the nil answer
  is the binding's check, made before any driver sees the key. The constructor
  raises `EINVAL` for a private key a byte short of each vector's, P-192's where
  the kernel serves it, of none, of 32 zero and 32 `0xff` bytes, and of 65568
  bytes whose first 32 are the P-256 vector's, which `struct ecdh` would truncate
  to them; `EINVAL` or
  `ENOENT`, where the kernel serves none, for `ffdhe2048(dh)` and `curve25519`,
  also with 26 bytes, which packed are a key of curve25519's size; and `ENOENT`
  for an unknown name. `algname` is the name; closed twice, `publickey` raises
  "closed object". Skipped where `crypto.kpp` is not built, the kernel having
  no ECDH, or where it serves no `ecdh-nist-p256`, `ecdh-nist-p384`, `gcm(aes)`
  or `hmac(sha256)`, which the script allocates before its cases; where
  `/proc/crypto` lists `ecdh-nist-p256` once `crypto-ecdh` loads, and the
  kernel's config, where it can be read, builds ECDH, a `crypto.kpp` that is
  not built fails instead.
- **hkdf**: `hkdf` matches the SHA-256 vectors of RFC 5869, `extract` without
  a salt matches it with an empty one, and `extract` and `expand` match the
  client initial secret, key and IV of the QUIC worked example at
  quic.xargs.org; an instance closed twice raises "closed object" from
  `extract`, its HMAC transform released. Skipped where the kernel serves no
  `hmac(sha256)`, which the script allocates before its cases.
- **quic**: a softirq runtime's body creates `hmac(sha256)` through `hkdf`,
  `ecb(aes)` and `ctr(aes)`, and its hook, resumed with RFC 9001 A.2's
  protected client Initial in a `data`, derives from the packet's connection
  ID A.1's client initial secret, key, IV and header protection key, setting
  each transform's key there, computes A.2's mask from the sample, removes the
  header protection in place to packet number 2, and deciphers the 1162-byte
  payload with `ctr(aes)` from GCM's second counter into the CRYPTO frame and
  its PADDING, the tag unchecked. Another runtime's body does the same, before
  the runtime is armed, with a packet the script shares through `lunatik._ENV`.
  Skipped where the kernel serves no `hmac(sha256)`, `ecb(aes)` or `ctr(aes)`,
  which the script allocates before its cases. A last softirq runtime creates
  two `hmac(sha256)`, and its body and its hook key both with RFC 9001's
  initial salt and hash A.1's connection ID in two parts, through `init`,
  `update` and `final`, through `finup`, and through `export` into the second's
  `import`, each to what `digest` gives of the whole, A.1's initial secret.
- **hardirq**: `shash`, `skcipher` and `hkdf` raise `not allowed in a hardirq
  runtime` in a hardirq runtime's body and past it. A `crypto.shash` and a
  `crypto.skcipher` the script shares through `lunatik._ENV` run their methods
  in the body, which runs with IRQs on: `sha256` digests the vector of
  **shash**, and `ctr(aes)` sets the key of SP 800-38A F.5.1 and encrypts its
  first block. Handed over to the runtime's callback, they raise
  `not allowed with IRQs disabled` from a method, since its callbacks run with
  them off. Skipped where the kernel serves no `sha256` or `ctr(aes)`.
- **comp**: `lz4` names itself through `algname`, compresses to fewer bytes
  and decompresses back into an exact or a larger buffer; an empty string with
  a size of 0 is refused as out of bounds, and a buffer one byte short of the
  output with `EINVAL`, compressing as decompressing; a method called on
  another class's object is refused naming `crypto.comp`, and an unknown name
  with `ENOENT`. Skipped where the kernel serves no `lz4`, which the script
  allocates before its cases.
- **context**: an object refused for its execution context leaves nothing
  allocated, and `crypto.hkdf`'s `new` raises the refusal of the `crypto.shash`
  it is built over. From an armed softirq runtime, `crypto.shash("sha256")` and
  `crypto.skcipher("ctr(aes)")` are refused with `not allowed once the runtime
  is armed`, and `crypto.comp("lz4")`, `crypto.sig("ecdsa-nist-p256")` and
  `crypto.kpp("ecdh-nist-p256")` naming their class, `crypto.comp`,
  `crypto.sig` and `crypto.kpp`, and the
  modules backing those algorithms -
  named by holding one object of each kind alive and watching which of
  `/proc/crypto`'s modules gain a reference - keep the reference counts they
  had. Skips when no module backs any of them, and when the loaded `luacrypto` cannot
  be shown to be the build this case was installed with, since only that one is
  known to refuse before allocating.
- **async**: `skcipher` and `aead` refuse an asynchronous implementation with
  `ENOENT`, `EEXIST` on 6.12 and later, since their requests carry no completion
  callback. The stimulus is a `cryptd` instance over the null cipher and over an
  `authenc` of it, names no script asks for; `/proc/crypto` listing each instance
  as asynchronous shows the refusal answered one and not an unknown name. Skips
  when the kernel registered none, and unloads `cryptd` when the test loaded it.
- **large**: `skcipher`, `aead` and `comp` take a copy of their input in one
  kmalloc block, since a scatterlist maps linear memory and a string past a page
  may be vmalloc's. Data of two pages and a block, and associated data of two
  pages and a byte, go through it whole: `cbc(aes)` matches its pages chained by
  their last block, `gcm(aes)` seals into what `ctr(aes)` gives from the second
  counter and opens back, and a byte flipped in the last page of either answers
  nil and `EBADMSG`; `lz4` compresses data of a page and a block, and `lz4` and
  `deflate` data of 128 KiB, to fewer bytes and decompress it back whole. Past
  128 KiB, 131073 bytes both shrink, and 131072 bytes of `cbc(aes)` ciphertext
  neither can, given an output of the codec's worst case, `LZ4_COMPRESSBOUND` or
  `deflateBound`, raise `EINVAL` on 6.14 and earlier, where scomp bounds
  input and output by its 128 KiB scratch, and round-trip on 6.15 and later. The
  `EINVAL` is asked of `lz4-scomp` and `deflate-scomp`, since a hardware engine's
  `deflate` outranks scomp's and has no such bound.
  The case reads which of the two applies from `linux.crypto`. Each call of the
  cases of 128 KiB and past it asks for a kmalloc block past 128 KiB, and each of
  `skcipher`'s over two pages and a block, in its own case and in `aead`'s, asks
  for one of order 2 without sleeping. The page allocator gives up on either
  where memory is fragmented: the call raises "not enough memory", as the
  classes document below `KMALLOC_MAX_SIZE` too, and the case reports a skip
  naming the block, which `large.sh` prints under its verdict. A string past
  `KMALLOC_MAX_SIZE`, always vmalloc's, is refused
  with "not enough memory" as the data of each `encrypt`, `decrypt`, `compress`
  and `decompress`, as `aead`'s associated data and as the output size of
  `compress` and `decompress`, whose block holds the output too, with no warning
  in `dmesg`. Skips unless the loaded `luacrypto` lists `luacrypto_newbuffer` in
  `/proc/kallsyms`, since a build that maps the string oopses on arm64, and
  where the kernel serves no `cbc(aes)`, `gcm(aes)`, `ctr(aes)` or `lz4`; without
  `deflate`, its cases alone report a skip, printed the same way.
- **deferred**: `comp` waits for an asynchronous implementation. No software
  acomp answers asynchronously and no test host carries an engine, so the test
  builds `deferred.c` against the running kernel and loads it:
  `lunatik-deferred`, whose `compress` answers `-EINPROGRESS` and whose
  `decompress` answers `-EBUSY` with the request backlogged, or `-ENOSPC`
  without `CRYPTO_TFM_REQ_MAY_BACKLOG`, and a worker writes the output and
  completes each request after the call returned, with a synchronous twin under
  the same name that 6.15 and later allocate as the fallback. It names itself
  through `algname`, `compress` and `decompress` return the input whole, and
  an output shorter than the input raises from either the `EINVAL` the
  completion carries; the module counts one completion from the worker per
  call. Skips where the running kernel has no build tree.
- **irqsoff**: a `crypto.shash` and a `crypto.skcipher` method raise
  `not allowed with IRQs disabled` in a softirq runtime's callback reached with
  IRQs off, where `hid`'s `raw_event` runs for a device behind an HCD without
  `HCD_BH`, OHCI's. No test host carries one, so the test builds `irqsoff.c`
  against the running kernel and loads it: a HID transport whose one device
  gets one input report from a hard `irq_work`, in hardirq context. A softirq
  runtime's body creates `sha256` and a keyed `ctr(aes)` and registers a driver
  only that device matches, whose `raw_event` calls `digest`, `setkey` and
  `encrypt` and answers `-EPROTO` once each method refused; `hid_input_report`
  returns that `-EPROTO`, and `dmesg` holds no Lua error, warning or oops. Skips
  unless the loaded `luacrypto` carries the refusal, since without it
  `ctr-aes-ce` keys in NEON with IRQs off, a `BUG` on arm64, and where the
  kernel has no HID bus or build tree, or serves no `sha256` or `ctr(aes)`.
- **seed**: `rng` and `reset` without a seed seed an algorithm with `seedsize()`
  random bytes the kernel draws. `ansi_cprng`, which refuses a seed under 32
  bytes with `EINVAL`, is created, reports a seed size of 48 and gives other
  bytes than a second one created beside it; two generators reset with one seed
  give the same bytes, and other bytes once each is reset again without a seed;
  a seed of 31 bytes and an empty one are refused with `EINVAL`. Skips where the
  kernel has no `ansi_cprng`, and unloads it when the test loaded it.
- **refused**: a name whose template refuses the type the constructor asks for,
  `shash("cbc(aes)")`, whose template builds a cipher, and `skcipher`, `aead`,
  `sig`, `rng`, `comp` and `kpp` of `"hmac(sha256)"`, whose template builds a
  hash, raises `EINVAL` on 6.12 and later, where the kernel hands the template's
  refusal to the allocation, and `ENOENT` on 6.11 and earlier, and `sig`'s on
  6.13 too, where the binding's check before the allocation answers first;
  `refused.sh` writes the errno of the running release for each of the seven
  cases. Each skips where the kernel's configuration has no option for its
  template, `CONFIG_CRYPTO_CBC` or `CONFIG_CRYPTO_HMAC`, and `kpp`'s where it
  has no `CONFIG_CRYPTO_ECDH`, without which there is no `crypto.kpp`.
- **kpp_status**: `kpp` raises `EIO` where the engine answers a positive status,
  the chip's error code atmel-ecc answers, which is not an errno. No test host
  carries the chip, so the test builds `kpp_status.c` against the running kernel
  and loads it: `lunatik-kpp-status`, an `ecdh-nist-p256` below the generic
  driver's priority that serves every key through the generic driver but two.
  For one its `set_secret` answers atmel's "ECC Fault", and the constructor
  raises `EIO`; for the other its `generate_public_key` answers it, and
  `publickey` raises `EIO`, and its `compute_shared_secret` answers
  `-EINPROGRESS` and a worker completes the request with it, and `sharedsecret`
  of a key on the curve raises `EIO`. Skipped where the kernel builds no ECDH or has
  no build tree.

Each of `shash`, `skcipher`, `aead`, `rng`, `sig` and `comp` also closes an object
through `closing.lua`: its metatable holds one function under `__close` and
`close`, a second close does nothing, and a method raises "closed object"
after it.

### darken

Every case but **shade_error**, **shade_mode** and **shade_argv** skips where
the kernel serves no `gcm(aes)`, the algorithm `darken` decrypts with, which
each script allocates before its cases, and where its configuration lacks
`CONFIG_CRYPTO_AEAD2`, without which `darken.load` and `darken.run` raise
`EOPNOTSUPP`; each case that runs `tools/shade.sh` skips without `openssl`.

- **context**: `darken.run` decrypts and runs a chunk in a process runtime,
  in its body and resumed past it, and in the body of a `softirq` and a
  `hardirq` runtime, which runs in process context; resumed past the body,
  the armed state a hook calls from, each refuses with "not allowed once
  the runtime is armed", since allocating the transform sleeps. Skips unless
  the `luadarken` it runs against carries the refusal.
- **decrypt**: `darken.run` reads what `crypto.aead`'s `gcm(aes)` seals: a
  script runs and returns its values, as a stripped chunk of it does,
  `darken.load` returns one loaded and not run, and an
  empty one, a ciphertext that is only its 16-byte tag, returns none; a wrong
  key or IV, a flipped byte of the
  ciphertext or of the tag, and a ciphertext cut short raise `EBADMSG`; one of
  64 MiB, past kmalloc's largest block with 4K pages, raises "not enough memory"
  and leaves no allocator WARN; an IV
  that is not 12 bytes and a key that is not 32 are refused; and a script that
  does not parse, a chunk that does not load and one that raises reach the
  caller with their own error.
- **shade**: a script `tools/shade.sh` encrypted runs through `lighten` with
  the key `shade.sh lighten` wrote for its secret, read in upper case where
  `darken` prints it in lower, with neither `darken.load`
  nor `darken.run` on its stack, since the dark script tail-calls what
  `lighten.load` returns; run through `lighten.run`, it finds `darken.run`
  there.
- **shade_chunk**: the same script compiled by `lunatic -s` and then encrypted
  by `tools/shade.sh` runs through `lighten`. Skips without `lunatic`.
- **shade_error**: a step of `tools/shade.sh` that fails, an `xxd` that fails
  in the encryption or an `openssl` that fails in the key's derivation, a
  secret on stdin that is not 64 hex digits, an option it does not take and a
  secret on the command line, after `-s` or as an operand, stop `darken` and
  `lighten` with a non-zero status before they write the dark script or
  `light.lua`.
- **shade_mode**: `tools/shade.sh lighten` writes `light.lua` readable by its
  owner alone under a umask of 022 and of 002, and over a `light.lua` of mode 664
  writes a new file, so a link to the old one keeps what it held and not the key;
  with an `install` that sets the mode only after it writes the key, as that of
  uutils coreutils 0.6.0 and earlier, the file is its owner's alone before that;
  **shade** and **shade_chunk** run with such a key.
- **shade_argv**: `darken`, `lighten` and `darken -s`, the last two with `-t`
  as well, run with a `PATH` of wrappers that log the arguments of each
  command `tools/shade.sh` runs, and neither the secret nor the key is among
  them, since any local user reads a command line in `/proc`.

### data

- **bounds**: `data.new()` and `data:resize()` accept the sizes they serve,
  round-trip a byte at the far end of the buffer, and refuse zero, a
  negative and anything past `INT_MAX`; a refused resize leaves the object
  on its old buffer. Each integer setter of 8, 16 and 32 bits takes its width
  read signed or unsigned, from the signed minimum to the unsigned maximum,
  which both getters read back, and refuses a value past it as out of bounds,
  leaving the bytes; `setint64` takes every integer. Each integer accessor,
  `getbyte` and `setbyte` included, takes its last offset in bounds, where a
  write reads back, and raises `out of bounds` at the next offset and at -1, the
  bytes unchanged after a refused setter. A zero length at any offset
  up to the size, the end included, reads an empty string and writes nothing,
  and one past the end raises `out of bounds`.
- **load**: `data.load` over files the suite writes: a buffer of the file's
  size holding its bytes, which takes writes and resizes keeping them and comes
  from the runtime's allocator, no vmalloc `/proc/vmallocinfo` lists as
  `kernel_read_file`'s; a file of `maxbytes` loads and one byte less raises
  `EFBIG`, a `maxbytes` of 0 or past `INT_MAX` is out of bounds, a missing
  file raises `ENOENT`, an empty file and a directory `EINVAL`, and a file the
  shell holds open for writing `ETXTBSY`. A runtime loads in its body in every
  context, and loads again resumed in a process runtime; an armed softirq or
  hardirq runtime refuses the load, not allowed once the runtime is armed.
- **resize_atomic**: a failed reallocation must not look like a success. A
  vmalloc-backed buffer grown from a `GFP_ATOMIC` runtime asks the page
  allocator for an order past `MAX_PAGE_ORDER`, so the allocation fails by
  construction and `data:resize()` has to keep the size and the bytes it
  had.
- **zeroed**: an owned buffer holds no byte the script did not write.
  `data.new()` and a `data:resize()` that grows come back zeroed, on the
  `krealloc` and the `kvmalloc` arm of the allocator and from an atomic
  runtime. A round poisons its buffers and frees them so the next round
  allocates over them, and a shrink followed by a growth back into the block
  it kept reads the buffer's own bytes and needs no such luck. Skips on a
  kernel that zeroes every allocation itself, where a fixed `data.new()` and
  a broken one read the same.

### device

- **held**: an open file holds the device's memory from its open to its
  close, and a refused open gives it back at once, while the node goes with
  `dev:stop()` or with the runtime, whatever is open. A kprobe on
  `luadevice_free`, read from `kprobe_profile`, counts the devices whose
  memory went, and one on `lunatik_releaseobject` the Lunatik objects freed.
  A live device reads and writes, and each close logs the line its `release`
  prints; an open its callback refuses fails with `ECANCELED` and holds
  nothing, so its device goes with its runtime. A device stopped and collected
  from its own write while a
  file holds it leaves `/dev` and sysfs at once; the file reads and writes
  `ENXIO`, reopening it through `/proc` finds no device, and the memory goes
  at its close and not before. A device stopped and collected from its own
  open, between the share the open took and its callback, leaves that open a
  file that reads `ENXIO` and holds the memory until its close. A runtime
  stopped while a file holds its device removes the node, and the file
  reads, writes and reopens `ENXIO`; the script starts again under the same
  name with that file still open, the file reads `ENXIO` rather than reach
  the new device, a reopen of it through `/proc` is refused with `ENXIO`
  when the new device took its number, and the memory goes at its close,
  the stopped runtime's object with it, once the driver runtime has collected
  the copy of its handle that `lunatik stop` left there. A file held across
  either stop gets no `release`, read from the log once the device's memory
  went at that close.
  A build without the
  file's hold reads freed memory in each held case, so the test skips unless
  the loaded `luadevice` lists `luadevice_free` in `/proc/kallsyms`.
- **returns**: a callback that raises, or whose return the binding cannot use,
  fails its operation, one that returns a negative errno fails it with that
  errno, and the runtime answers the next one. A read or a write
  whose callback returns an offset that is not an integer, and a write whose
  callback returns such a length, each fail with `ECANCELED` and log the error
  naming the value and the operation; a read or a write whose callback raises
  fails with `ECANCELED`, and its error and the release's are logged with the
  operation; an open whose callback returns `-EBUSY`, and a read `-EAGAIN`
  and a write `-ENOSPC` past an open whose callback returned zero, fail with
  that errno; a read whose callback returns zero ends the file; an open
  whose callback returns an errno not negated or `true`,
  a read whose callback returns an errno not negated or `-EIOCBQUEUED`, of the
  kernel's own block, and a write whose callback returns a length below
  `-MAX_ERRNO`, fail with `ECANCELED` and log
  `invalid errno` with the operation, read once the window of the log's rate
  limit, which the cases before them used, has passed; a write of three bytes
  whose callback takes one is a short write, so the writer writes the rest
  again and the device is given `abc`, `bc` and `c`; where `gcc` is there to
  build `fault.c`, which passes one, a read
  or a write through a buffer at an unmapped address fails with `EFAULT`; a
  read and a write of
  the same runtime's other device, whose callbacks return an offset and a
  length, then succeed. A build that reads
  those returns outside a protected call raises with no handler, which is a
  `BUG`, so the test skips unless the `luadevice` it runs against carries the
  error such a return raises.
- **file**: each open of a device has a state of its own, which every callback
  of that open receives from its open to its release. Two files open at once
  each read what they wrote; a file that wrote nothing reads nothing; release
  receives the file its open numbered, which a callback written without the
  file reads back.
- **mode**: `device.new()` reads the driver's optional `mode` into the node it
  creates. A device without one gets devtmpfs's default, 0600, one with
  `linux.stat`'s `IRUGO` a node of 0444, and one with the setuid, setgid and
  sticky bits over it, which `S_IALLUGO` adds to the permissions, a character
  node of 7444; a
  `mode` that holds a string, a numeric one included, or a boolean, and one past
  `S_IALLUGO`, a file type that devtmpfs would turn into a block node included,
  are refused with an error naming the field, before the device registers
  anything: `/proc/devices` does not list the refused name, nor `/dev` a node of
  it, while the script's collector, stopped, keeps every refused object alive.
  An `open`, `read`, `write` or `release` that holds a string or a boolean is
  refused the same way, with `function expected` and the field's name.
- **name**: `device.new()` uses the driver's `name` as given, never as a format:
  a device named `lunatik%%device` is listed under that name in
  `/sys/class/luadevice/` and gets the node `/dev/lunatik%%device`. A build
  that formats the name lists `lunatik%device`, since `%%` takes no argument,
  so the case fails there; no case names a device with a directive that takes
  one. A name that is empty as a C string, `""`, and `"\0x"`, whose Lua length
  is 2, is refused with `bad field 'name' (empty)` before the device registers
  anything: `/proc/devices` lists no major with an empty name, and the kernel
  logs no WARNING, which `kobject_add_internal` prints for such a name. A name
  that holds a NUL further in, `"lunatik_name_refused\0x"`, is refused with
  `bad field 'name' (contains zeros)`, and neither `/proc/devices` nor `/dev`
  lists the part before the NUL.

### dmesg

Tests for what the cases read the kernel log for: `KTAP_ERRORS` and its
kernel half, `KTAP_KERNEL_ERRORS`, in `tests/lib.sh`, and `check_dmesg` and
`run_test`, which read the log against them. Nothing is loaded and nothing is
written to the log: the script stubs `dmesg` to print one line per case,
spelled as the kernel or Lua prints it and matched by one alternative of the
pattern alone.

A Lua error at a file's position, one at `?:?` and a `Lua warning:` line match
`KTAP_ERRORS` and not its kernel half. The heads of a kernel warning, a UBSAN
report, an arm64 oops (`Internal error:`), the unclaimed BRK trap,
`BUG: scheduling while atomic`, `BUG: sleeping function`, `BUG: KFENCE:`, a
soft lockup, an x86 NULL dereference, `Oops:`, a `general protection fault`
without `Oops:`, `kernel BUG at` and `Unable to handle kernel` match both. On
each of those lines `check_dmesg` and `run_test` fail. A `DEBUG:` line and
debugobjects' `ODEBUG:` line match neither, and both functions pass over them.

### totals

Tests for what `tests/run.sh` reads of a suite, its totals and its exit status.
Nothing is loaded: the script runs a copy of `run.sh` over a directory where
every suite is empty but the one each case writes.

A suite that exits 1 before its totals, one with a syntax error, one that is
killed and one that exits 1 after totals with no failure are each named and
counted as one failure, and the run exits 1. A suite that counted its own
failures adds those alone, and one skipped whole leaves the run at exit 0.

### cli

Tests for `bin/lunatik`, the command line tool: its usage, its exit status, its
REPL, the builds `status` and `reload` compare and a set of modules another
loader loaded.

- **usage**: `-h` and `--help` print the usage on stdout, exit 0; an unknown
  option, an unknown command, a verb without its script, `list` with one, a
  word after `load`, `unload`, `reload` or `status`, a second suite given to
  `test`, `-e` without a chunk, a value given to `--help`, a chunk or `-i` given
  with a command, an option on the wrong side of the verb, `-c` without a
  context, a value given to `--percpu`, a context or percpu given to `stop` or
  `list`, `bpf` without its program file or with a word after it, `-c` given
  to `bpf`, `-o` without an object, `-o` given to `run`, `--btf` without a
  file, `--btf` given to `run`, `--scripts` without a directory, `--scripts`
  given to `run`, `--dev` without a device, `--dev` given to `stop`, and
  `--dev` given to `run` for a script with no compiled program each exit 2
  with a line naming it and the usage on stderr; `-V`
  and `--version` print the loaded version, `Lunatik <major>.<minor>`, and with the modules unloaded `-V`
  exits 1, not loaded; each module `status` reports as loaded carries as its
  version the release `-V` prints, which gives it the srcversion `reload`
  compares on a kernel without `CONFIG_MODULE_SRCVERSION_ALL`; `status`
  prints through a `modinfo` that takes no option, as OpenWrt's does, what it
  prints through the host's, and through one that reads every installed module
  as another build names each loaded module as not the installed build.
- **verbs**: a run or a spawn of a script that is missing, and a run of one
  that raises at load, exit 1 with its error on stderr and nothing on stdout,
  the missing one's naming `ENOENT`; a run exits 0 with nothing printed, and a
  second exits 1, already running,
  with no position of the runner's; a context `run` cannot read as `-c`, a
  word after the script of `run`, and a context, `percpu` or any other word
  given to `spawn`, exit 2 and never reach the kernel; `-c` and `-p`,
  `--context=` and `--percpu`, and `--` before the script run it, listed once;
  `list` prints one script a line, in order of name; a stop
  of two running scripts removes both, `list` then exits 0 and prints no empty
  line, and a stop of one nothing runs exits 1, not running, after stopping the
  others it was given; a spawn exits 0, `list` names it, and its stop exits 0
  and removes it.
- **repl**: `-e` and `--eval=` print the chunk's values, exit 0, and exit 1 with
  the message on stderr for a chunk that raises or does not load; a piped
  session prints what its lines return and nothing else, no banner and no
  prompt, and a line that raises prints its message on stderr and the session
  goes on; `-i` after `-e` enters the REPL with what the chunk left; `-e` of an
  empty chunk exits 0 with nothing on stdout or stderr.
- **builds**: with the modules loaded from the installed build, `status` exits
  0, names the core loaded and no module as another build; against another
  build, which a `modinfo` first on the `PATH` stands for, `status` names each
  loaded module as not the installed build and `reload` exits 1, couldn't
  replace, naming the core; with the modules unloaded, `status` against another
  build exits 0, names the core not loaded and no module as another build, and
  `unload` exits 0 with nothing printed. With a `luadevice` loaded that carries
  no `srcversion`, a copy of the installed file whose `.modinfo` key is spelled
  in capitals, `status` names it alone as not the installed build, `reload`
  exits 1, couldn't replace, naming it alone, while a file open on
  `/dev/lunatik` holds it, and a `reload` after the close loads the installed
  one; skipped where the installed file is compressed or the kernel refuses a
  module without a valid signature.
- **modprobe**: `modprobe` makes `/dev/lunatik` from `lunatik`, `luarcu`,
  `luadevice` and `lunatik_run` alone and starts no runner; `list` then exits 0
  with nothing printed, a read of the driver answering `true` and no script,
  and loads no `luathread`, which `lunatik.runner` requires, and the same with
  the runner loaded and not started; `run` starts the runner and its script,
  though `luathread` is not loaded, and `unload` with no runner started exits 0
  with nothing printed and leaves no Lunatik module loaded. With none loaded,
  `list` exits 0 with nothing printed, a `stop` exits 1, not running, and
  neither loads one.

### completion

- **wait**: `completion:wait` answers `true` for a completion signaled before
  it, with a timeout and with timeout 0, and `false`, alone, when the timeout
  elapses first; a timeout outside 0 to 2^31 - 1 raises `out of bounds`. It
  raises `runtime context mismatch: completion needs process` in a softirq and in
  a hardirq runtime, whose script body makes the call; the same refusal as such a
  runtime stops is the runtime suite's **closing**. `mailbox:receive`
  raises it in that script body too, with a message queued, which stays in the
  queue.
- **mailbox**: `mailbox:receive` answers `nil`, alone, when its wait elapses,
  timeout 0 included, and the message a send queued before it, and refuses a
  timeout outside 0 to 2^31 - 1; `mailbox:send`
  answers `false` when the queue has no room for a message, which the receiver
  then never sees.
- **stop**: the stop of a spawned thread interrupts its `completion:wait` and
  its `mailbox:receive`, each in a spawn of its own, which raise `ERESTARTSYS`;
  the body bounds its wait, so it ends on its own when no stop comes.
- **signal**: a `SIGTERM` to the CLI interrupts the `completion:wait` of the
  script it runs, which raises `ERESTARTSYS`; the script bounds its wait too.

### control

Tests for `/dev/lunatik`, the device the CLI manages Lunatik through, and the
status the CLI exits by.

- **session**: each open of `/dev/lunatik` is a session. Two sessions whose
  requests interleave, each written before either is read, each read their own
  reply; a reply longer than one read of `cat` arrives whole; a session that
  wrote nothing, on an open for reading alone, reads `true` and the running
  scripts, one a line, however short its reads, and then nothing, as one that
  wrote does past its reply; a reply carries the status before the values,
  `true` and the values of a chunk that returns, `false` and the message of one
  that raises or does not load.
- **status**: the CLI exits by the status the driver replies with. A run of a
  script that does not exist exits 1 with its error on stderr and nothing on
  stdout; a run exits 0 with nothing on either; a second run exits 1, already
  running; `list` exits 0 and names a running script, and a stop exits 0 and
  removes it; the REPL prints a value longer than one read whole; a reply
  without a status, which `/dev/null` bound over `/dev/lunatik` in a mount
  namespace of its own stands for, fails `-e`, `-V`, `load`, `unload`, `run`,
  `stop` and `list` with exit 1, couldn't read, and nothing on stdout, and the
  unload removes no module; a read or a write that fails, as those of
  `/dev/net/tun` bound there do with no interface set, fails the same commands
  with exit 1 and the system's message alone, with no position of the CLI's
  (skips where the kernel builds no `CONFIG_TUN`).

### cpu

- **stats**: `cpu.stats()` answers every online CPU with its counters and
  refuses an id outside `[0, cpu.maxid()]` as out of bounds: -1, the first
  id past the possible ones, 2^32, whose low 32 bits are CPU 0, and the
  integer extremes. The refusal comes before `cpu_online()`, whose bit
  lookup reads past the mask for an id the cast leaves at or past `NR_CPUS`, as
  it does -1 and `math.maxinteger`. A build without the bound reads past the
  mask for -1 rather than failing, so the suite skips unless the `luacpu` it
  runs against carries the `out of bounds` refusal.
- **ids**: `cpu.possible()`, `cpu.present()` and `cpu.online()` each yield
  their CPUs in ascending order, as many as the matching `cpu.num_*()` counts,
  and the step they return refuses an id outside `[-1, cpu.maxid()]` as out of
  bounds: -2, `cpu.maxid() + 1`, 2^32 and the integer extremes. A step that
  yields one id twice fails at the second yield rather than looping.
  `cpu.maxid()` is the last possible CPU.
- **offline**: `cpu.stats()` answers `nil` for a possible CPU that is not
  online, which hotplug can take away between `cpu.online()` and the call.
  Skips on a host whose possible CPUs are all online.
- **irq**: the checks of **ids**, and that `cpu.stats()` answers every online
  CPU, pass in a softirq and in a hardirq runtime resumed past its body, which
  runs them with bottom halves or IRQs off.

### examples

- **echod**: drives the spawned `examples/echod/daemon` past 256 connections
  from the shell, in rounds of 32 clients that connect at once, so the daemon
  accepts the connections of a round back to back while the workers it started
  for the ones before may not have read their number yet. Every client gets its
  line back, and the workers log the numbers 1 to 320 once each: a number kept
  in a byte stops at 255, and one the workers share can be read twice.
- **shared**: drives the spawned `examples/shared/daemon` over its own port with
  a kernel-side client: a GET of a key that was never assigned and a GET of a
  key a SET removed each answer with an empty line, instead of taking the thread
  body down and leaving the port bound with nobody in `accept()`; and a peer
  that hangs up with its reply unread, which resets the session, leaves the
  daemon answering the connection after it. That peer is a userspace one,
  `shared_reset.c`, since a lunatik socket shuts down before it releases; the
  case skips without `gcc` to build it. A GET of a key that was set answers
  with the value and nothing
  else, over a rewrite to a shorter value too, which the byte-exact assertion
  tells from a reply carrying the whole slot.

### fifo

- **bounds**: `fifo.new()` accepts the capacities it serves, 4 MiB among
  them, a block of order 10 where pages are 4 KiB, which a machine whose free
  memory is fragmented serves only from `vmalloc`, and refuses zero, one
  (kfifo's own floor), a negative and anything past `KMALLOC_MAX_SIZE`,
  including a value `kfifo_init()`'s `unsigned int` would truncate into a
  small fifo; `fifo:pop()` refuses a size past the capacity, which it could
  never return, and `fifo:push()` a string past it, which no pop makes room
  for.
- **push**: `fifo:push()` answers `true`, alone, while the fifo has room for
  every byte, and `false` when it has not, taking none of them.
- **close**: `fifo:close()` closes a fifo of a megabyte, whose buffer may come
  from `vmalloc`, in a process runtime, once a message has passed through it,
  and in a softirq runtime resumed past its body, with bottom halves off and
  IRQs on, and a push then raises `closed object`; that softirq runtime also
  creates a fifo of its own past its body, which `kmalloc` serves there, passes
  a byte through it and closes it at the end of the scope. A refusal keyed on
  the runtime's context rather than on IRQs raises in the softirq runtime and
  fails the case.
- **fallback**: close runs again under a kprobe program on
  `should_fail_alloc_page` that refuses an allocation of a megabyte to tasks
  named `lunatik`, the CLI that runs it, and counts each refusal, so that
  `kvmalloc` serves its two fifos of a megabyte from `vmalloc`: `lunatik_free`
  frees the process runtime's at once, and the softirq runtime's, closed with
  bottom halves off, on a kernel worker, with `vfree` both times. The case
  passes when close passes and the program refused both `kmalloc` attempts, a
  count read once the program is detached; a `fifo.new()` that takes its buffer
  from `kmalloc` alone raises there (skips without `clang`, `bpftool`, BTF,
  `CONFIG_BPF_KPROBE_OVERRIDE` or `should_fail_alloc_page`, which kernels from
  6.11 build only with `CONFIG_FAIL_PAGE_ALLOC`).

### fsnotify

Every mark in this suite goes on a scratch directory the test creates and
removes, `/tmp/lunatik-fsnotify` or the one the example under test names: a mark
outside a scratch subtree is what makes a machine unable to read its own files.
A mount or superblock mark reaches every file it covers, and a permission mark
decides whether an access happens at all, so the tests that place either mount
their own tmpfs there and mark that; the one exception is `context`, whose
permission mark allows and only asks whether the mask is taken.

- **open**: an inode mark reports `FS_OPEN` for the file it was placed on, with
  the mask the callback asserts, and reports nothing for a neighbour in the
  same directory.

- **nomask**: an `FS_MODIFY` mark ignores an `FS_OPEN` on the same file, and
  still delivers the `FS_MODIFY` that follows, so the negative half cannot pass
  on a watch that stopped working.

- **child**: a directory mark reports a child's `FS_OPEN`, tagged
  `FS_EVENT_ON_CHILD`, only when its mask carries that flag; without it the
  child's open delivers nothing while the directory's own open still delivers
  `FS_OPEN | FS_ISDIR`, so the negative half cannot pass on a dead watch.

- **kinds**: the three kinds of mark, on a tmpfs the test mounts under the
  scratch directory and bind mounts a second time, skipped when that mount does
  not appear. Before 6.10, where the binding has no mount kind, `mark` and
  `find` refuse that kind with the message the binding documents, pointed at
  that tmpfs, and the rest skips. A mount mark reports a file opened under its
  mount and reports neither a file outside it nor the same inode opened through
  the other mount; a superblock mark reports that same open and nothing on
  another filesystem. `watch:find` then returns the mark of each kind by path
  and kind, and `nil` for a kind the watch did not mark, and the tmpfs is
  unmounted under all three, which is the path where the kernel clears a
  group's marks on its own before the watch walks them. A mount and a
  superblock mark, each on a watch of its own, are still found by their kind once
  `mark:mask` has set their mask.

- **mask**: a live mark's masks. A mark placed for `FS_OPEN` and set to
  `FS_MODIFY` stops reporting the open and starts reporting the write, which
  separates a recalculated object mask from a field written on the mark alone;
  a second mark carrying both events and ignoring `FS_OPEN` reports only the
  write, so the ignore mask suppresses what it names and nothing else, and a
  read after that write is silent too, so a write does not clear it. A third mark
  ignores `FS_OPEN` and is then set to both events: its ignore mask reads back,
  the read stays silent and the write arrives.
  `watch:mark`, `mark:mask` and `mark:ignore` refuse a mask negative or past 32
  bits as out of bounds, leaving the mark's mask as it was; both masks read back
  0 once set to it, and the ignore mask all 32 bits.

- **marks**: the mark as an object. `watch:find` returns the mark the watch
  placed, `nil` where it has none and `nil` after its `stop`, a second mark on
  the same object is refused with `EEXIST`, a stopped mark's handle raises but
  for a second `stop`, which does nothing, the mark delivers nothing while its
  neighbour does, a mark in a to-be-closed variable is stopped at the end of its
  scope, and the watch's `stop` takes every mark with it and leaves no usable
  handle but for the mark's own `stop`. The whole test runs twice in a row
  and counts the events of each round, so a mark or a group the first round
  leaked shows as a second line rather than passing a presence test.

- **vanished**: `mark:mask` removes the mark and adds it again from its path,
  so a path the shell moved away raises `ENOENT`, leaves the handle dead and
  leaves the inode unmarked, whose open through the new name is then silent.
  The call comes from the read handler of a device the script creates, outside
  any callback, where the walk is not confined to the directory cache and the
  missing name answers `ENOENT` whatever the filesystem keeps of it.

- **inside**: a mark stopped, and a mark's mask set, from inside the callback,
  which runs in fsnotify's SRCU read section and takes the group's mark mutex
  there, the path inotify's one-shot watch takes to destroy its own mark. The
  mark stopped on its first event delivers once; the mark set from `FS_OPEN`
  to `FS_MODIFY` on its first event delivers that open once, nothing for the
  read after it, and the write. Both resolve a path, and a callback's task may
  hold the lock of the directory the event is about, so a path resolved there
  stays in the directory cache: a name the shell never touches answers `EAGAIN`
  instead of descending into that lock, while the two cached paths resolve. The
  open events arrive with no directory lock held, so a mark on the scratch
  directory for `FS_CREATE`, which fires inside the parent's lock, resolves the
  same name from its callback and answers `EAGAIN` there; a tree without the
  flag wedges the host on that case, so it discriminates by the message. From
  an open's callback, `watch:mark` places a mark on a cached path that then
  delivers, and answers `EAGAIN` for the uncached name; another watch of the
  same runtime asked from that callback answers `EAGAIN` for it too, since the
  flag belongs to the runtime. A file renamed before its open leaves the name
  its mark was placed with out of the cache, so `mark:mask` set from that open's
  callback answers `EAGAIN` and leaves the mark removed, the second open
  silent. A watch stopped from inside its own callback,
  which removes its marks in the same read section, returns from `stop`,
  delivers nothing afterwards, and leaves a runtime that still tears down
  cleanly.

- **raise**: a callback that raises on a notification event is logged under the
  module's name, and the next event on the same mark still reaches it, so the
  first case cannot pass because the watch was gone. Each of the two opens logs
  that raise once and no other error. `error` asserts the same of a permission
  event and skips without the hooks; this one runs on every kernel.

- **identity**: the matrix of event kind by accessor. A file open carries a
  `struct path`, so `name`, `ino`, `dir`, `isdir`, `pid` and `path` all answer;
  a directory open is flagged `FS_ISDIR`; a create, a rename and a delete name
  the entry and its directory and carry no path. Each case asserts every
  accessor, the `nil` ones included, against what the shell already knows: the
  inode numbers from `stat -c %i`, the pid from its own `$$`, and the path it
  built. A stimulus the shell performs itself is matched by that pid, so another
  process touching the scratch file cannot be read as it. `FS_RENAME`, which
  `handle_event` receives with no same-parent filter, names the old entry, its
  directory and the moved inode for a move within the marked directory and for
  one out of it; a write to a file already unlinked reports a path ending in
  ` (deleted)`; and a file buried past `PATH_MAX` makes `event:path()` raise
  `ENAMETOOLONG`.

- **overlap**: an event matched by two marks of one watch arrives once. The
  watch dispatches through `handle_event`, called once per group with the event
  as raised, not once per matching mark; a file marked together with its parent
  directory (`FS_EVENT_ON_CHILD`) is delivered once, tagged `FS_EVENT_ON_CHILD`
  and carrying its `name` and `dir`, and the directory's own open still arrives
  once. The lines are counted by the shell's own pid.

- **expired**: an event kept past the callback it was handed to raises when
  read. Two watches in one runtime, so the prober reads the keeper's stashed
  event while no event of the keeper's is in flight; reading it from a later
  event of the same watch would find the object reset and alive. Its
  discrimination rests on the message the prober asserts.

- **reentrancy**: a callback that opens the file it watches returns instead of
  deadlocking on the runtime lock it already holds. Its discrimination rests on
  the message the callback prints and on the read returning within 10 seconds;
  removing the guard reproduces an unkillable process, not a failed assertion.

- **thread**: a spawned thread body, which holds the runtime lock for its whole
  life, opens and closes the path its own runtime watches and returns instead of
  blocking on that lock, and neither event reaches the callback: a release left
  to a worker would deliver the close once the body returned. Its
  discrimination rests on the message the body prints and on observer.lua
  seeing the open the guarded runtime skipped; removing the guard reproduces an
  unstoppable kernel thread, not a failed assertion.

- **lifetime**: a second `stop()` is a no-op and `mark` raises after it;
  delivery ends at `stop()`; and a watch left unstopped is torn down by the
  object's release, after which unlinking the marked inode raises no kernel
  error.

- **context**: `fsnotify.watch` refuses a callback that is not a function, a
  softirq runtime and a percpu runtime, and takes a second watch on a runtime
  that already has one; `mark` and `find` raise the errno name for a path that
  does not resolve and refuse an invalid kind, and `mark` and `mark:mask` take a
  permission mask or name the config a kernel built without the hooks lacks,
  `mark:mask` keeping the mark's mask when it refuses.
  The shell counts the passing cases rather than looking only for a failing one,
  so a case that never ran cannot pass.

- **fsmonitor**: the `fsmonitor` example, run from where `examples_install` puts
  it, so what the test covers is what a reader of the README gets. It reports a
  create, a write, an attribute change and a delete in the directory it watches,
  each with the entry name and the inode number, and the two the shell performs
  itself carry its own pid. A subdirectory created there is reported, a directory
  entry event of the marked directory, and neither the file created inside that
  subdirectory nor a write to it is, since the subdirectory carries no mark and
  `FS_EVENT_ON_CHILD` reaches one level; an entry whose name carries a newline
  is reported with the newline as `?`, on its own line; nothing is reported at
  all once the example is stopped.

The tests below cover the permission events, where the callback's return value
decides whether the access happens. Each of them sources `perm.sh`, which mounts
a tmpfs of its own and asks the module through `probe.lua` whether this kernel
has the permission hooks at all, skipping the whole plan when it does not. Every
mark they place is on a tmpfs the test mounted, so a rule that denies reaches
nothing the machine needs and the unmount takes the mark with it. Every one of
them undoes its rule in the trap, and the deny tests read the denied file again
after the watch is stopped.

- **allow**: a callback returning `ALLOW` lets the open through, and the
  callback saw the open that produced the content the shell read. This is
  asserted first: a verdict path that denies everything passes any test that
  only asserts denials.

- **deny**: a callback returning `DENY` fails the open with `EPERM` while the
  neighbouring file it does not name still opens, a third file answered
  `-4095`, the last errno the kernel recognises, fails with that number, and
  the denied file opens again once the watch is stopped.

- **default**: everything that is not a deliberate denial allows. A callback
  that returns nothing, one that returns `1`, one that returns a string and one
  that returns `-1000000` all leave the open through: a positive answer would
  be a kernel warning and `EINVAL` in `do_dentry_open`, or a fake byte count in
  `vfs_read`, and one below `-MAX_ERRNO` a pointer `IS_ERR` does not
  recognise. So do `math.maxinteger`, whose low 32 bits are `-1`, the
  string `"-1"`, which `lua_tointeger` would take as one, and `-4096`, the
  first value past the errno range.

- **exec**: a mark for `FS_OPEN_EXEC_PERM` denies the exec of a program copied
  onto the tmpfs while an ordinary read of the same file still succeeds, and the
  program runs again once the watch is stopped.

- **access**: a mark for `FS_ACCESS_PERM` leaves the open alone and denies the
  read that follows it, which the shell separates by opening the file on a
  descriptor of its own before reading from it.

- **error**: a callback that raises allows the access and the raise is logged;
  a second open still reaches the callback, so the first case cannot pass
  because the watch was gone. Its kernel log carries a Lua error on purpose, as
  `raise`'s does: each open logs that raise once and no other error.

- **internal**: a callback answering `-EIOCBQUEUED`, of the kernel's own errno
  block, which io_uring reads as a request queued, allows the open and logs
  `invalid errno`, where a build that passes it on fails the open with 529.

- **sleep**: a callback that calls `linux.schedule` finishes and the open waits
  for it, which is what makes a process-context runtime the right one for a
  hook that runs inside the accessing task's syscall.

- **upgrade**: a mark placed for `FS_OPEN` and set to `FS_OPEN_PERM` through
  `mark:mask` denies the open, and the callback sees the permission event. This
  is the case the group's priority is set for on every group: from 6.10 the
  open path delivers a permission event only where a content-priority group
  marked the object, counted when the mark was added, so a priority taken on
  the first permission mask would leave this mark uncounted and the open would
  succeed with nothing said. Before 6.10 it passes either way.

- **directory**: a directory mark reaches a permission event two ways the file
  marks do not exercise. `FS_OPEN_PERM` with `FS_EVENT_ON_CHILD` on a directory
  denies the open of a file inside it, through the parent iterator, while the
  directory's own open stays allowed and it still lists; `FS_ACCESS_PERM` on a
  directory denies its listing, which `iterate_dir` asks for, while a file
  inside still reads, since that mark carries no `FS_EVENT_ON_CHILD`. Both
  directories are on the tmpfs, and the gated file opens again after the stop.

- **execguard**: the `execguard` example, run from where `examples_install` puts
  it, over a tmpfs mounted at the directory the example marks. A program whose
  name its allowlist carries runs, one it does not name is refused with `EPERM`,
  and a copy of that refused program, same name, runs from a sibling directory
  and from a subdirectory of the scope: the mark is on that one directory, so
  the rule reaches neither outside it nor below it. The refusal names the entry,
  the pid it was refused to and the allowlist as its reason, a newline in the
  name logged as `?` on the refusal's own line, and ends with the example. A
  script the allowlist names is refused when its interpreter is a copy of `sh`
  in the scope, and the refusal names `sh`: the kernel opens the interpreter
  for exec too. Run again with a pid list in the scope, the same
  allowed program runs for a shell the list names and is refused to one it does
  not, with the pid as the reason, and a name the allowlist does not carry is
  refused to an unlisted shell with the allowlist as the reason, the check made
  first, each shell exec'ing in place so the pid that
  asks is the listed one, and a listed shell is still refused a name the
  allowlist does not carry. Run once its scope is gone, the example fails to
  load with `ENOENT`: asking whether the kernel takes a permission mask
  swallows no other error. What it says on a kernel without the hooks is not
  covered, since the suite skips there.

### hid

- **register**: what `hid.register()` makes of an `id_table`. It accepts one
  of a single entry and one of `LUAHID_MAXIDS`, under a vendor no device on
  the bus carries, and registers again after every refusal; the accepted
  drivers reach `/sys/bus/hid/drivers` and leave it with the runtime. A
  longer table, a length a `__len` metamethod fabricates, a length that is
  not an integer, an entry that is not a table, an entry that raises
  while it is read and an entry whose `bus`, `group`, `vendor`, `product` or
  `driver_data` holds a string, a numeric one included, or a boolean are each
  refused, the last with an error naming the field, and each refusal forces
  the refused driver's finalizer. Each of those fields is refused past its
  type, below 0 or past 16 bits for `bus` and `group` and 32 for `vendor` and
  `product`, with `out of bounds` and its name, by values whose low bits a
  truncating build would register, and an entry under the test's vendor with
  every other field at the top of its range reaches the bus. A name filling
  `NAME_MAX` with no room for its
  terminator is refused too, and the longest that does leave room reaches
  the bus intact. A name a driver it registered already holds is refused with
  `EBUSY`, the errno `driver_register` returns, and that driver stays on the
  bus. A `probe`, `report_fixup`, `raw_event` or `remove` that holds a string
  or a boolean is refused with `function expected` and the field's name.
  Skips when the kernel has no HID bus.
- **idtable_leak**: an `id_table` whose entries raise from `__index` leaves
  nothing allocated behind. The refusal is repeated until what a leak would
  hold is tens of MiB in `SUnreclaim`, and the script then holds as many
  live buffers of the same size; skips when the counter does not move for
  that probe either.
- **context**: `hid.register()` registers from the body of a `softirq`
  runtime, which runs in process context; resumed past the body, the armed
  state a `probe` or `raw_event` callback runs in, it refuses with "not
  allowed once the runtime is armed", since registering a driver sleeps.
  Skips unless the `luahid` it runs against carries the refusal.
- **device**: a driver's callbacks, driven by devices a C peer creates
  through `/dev/uhid` after `hid.register()` returns. A probe receives the
  device's table and the matching `id_table` entry, and two devices bound at
  once each get one table, the one their `report_fixup`, `raw_event` and
  `remove` receive. `report_fixup` edits the descriptor sysfs then shows; a
  report `raw_event` answers with nothing or zero reaches hidraw, and one it
  answers with a negative errno does not, nor one it answers with a positive
  number, a numeric string or a number below every errno, or raises on, each of
  which is logged; the report it is handed is closed once it returns, also after
  the one it raises on, which `remove` reads. A probe that raises fails the bind
  with `ECANCELED`, logs and gets no `remove`; one whose descriptor then fails to
  parse gets it, and a `remove` that raises logs and releases the device's
  table all the same. A
  raw_event raising on a burst of reports logs fewer errors than the burst,
  and a runtime stopped while it holds a device stops and lets the device
  go. Four devices the peer creates before the script, which `hid-generic`
  binds, get their callbacks inside the body: one gets `probe` and
  `report_fixup` inside `hid.register()` and its reports pass its hidraw node,
  and a `hid.register()` and a `stop` from that probe, and a `hid.register()`
  from a coroutine it runs, raise "not allowed inside a replay"; another gets `remove` at a `stop` in the body; the third, which
  the test releases from `hid-generic`, gets `probe` inside `hid.register()`
  with no driver to take it from, and its reports pass; and the fourth, whose
  descriptor `report_fixup` breaks, gets `remove` inside `hid.register()` when
  the HID core fails its probe. Skips without
  `/dev/uhid` (`CONFIG_UHID`), `CONFIG_HIDRAW` or gcc; those cases skip without
  `hid-generic`, or unless the loaded `luahid` is the installed one and carries
  the refusal, without which the nested call waits forever.
- **stop**: a driver's `stop` unregisters it while the script body loads, its
  `__close` is that stop, and the stop is refused once the runtime is armed. A
  softirq runtime the runner keeps registers three drivers under a vendor no
  device carries: one stopped twice, one held by a to-be-closed variable whose
  metatable holds one function under both names, and one kept, whose stop from
  a resume past the body is refused with "not allowed once the runtime is
  armed", since unregistering sleeps. `/sys/bus/hid/drivers` holds the kept
  driver alone, until its runtime stops. Skips when the kernel has no HID bus.

### install

Tests for Lunatik's installed modules among the host's.

- **zfs**: OpenZFS exports its own Lua under the names of Lua's C API, and the
  kernel refuses a module that exports a name a loaded module exports already.
  A stand-in for `zfs.ko`, built from `zfs.c`, exports `lua_createtable` as
  ZFS's Lua does, and loads beside `lunatik.ko`, which exports that function
  under Lunatik's prefix. Skips without the running kernel's build tree, and
  when a module named `zfs` is loaded already.
- **softdep**: `lunatik_run` makes `/dev/lunatik` from a script that requires
  `device`, which the kernel's `require` finds only in a module already
  loaded, and it uses no symbol of `luadevice`. `modprobe --show-depends
  lunatik_run`, read in the host's module tree, lists `luadevice.ko` before
  `lunatik_run.ko`.

### io

- **test**: kernel `io` library (open/read/write/seek/lines/type); also
  asserts `io` is absent from softirq and hardirq runtimes.
- **reopen**: a file is released by the time `file:close` returns, in the
  process that loads a script and in a kernel thread: a FIFO closed with unread
  bytes and opened again holds none of them, and a device that refuses a second
  open while the first lasts admits one made after the close.

### linux

- **random**: `linux.random` ranged draws stay within `[m, n]`, covering
  the two-argument, one-argument and negative-range forms, a range of one
  value and `[0, math.maxinteger]`, and are uniform
  over a range that does not divide `2^64`: draws from `[0, 3 * 2^61 - 1]`
  fall below `2^62` two times in three, where a modulo gives three in four.
  `linux.random()` and `linux.random(math.mininteger, math.maxinteger)`
  answer an integer, and `m > n` and a third argument are refused.
- **fsnotify**: `linux.fsnotify` carries every event mask at the value the
  `FAN_*`/`IN_*` uapi pins it to, every entry is a single distinct bit,
  and the composite and private names the curated `include` list drops
  (`FS_MOVE`, `FS_EVENTS_POSS_ON_CHILD`, `FS_IN_IGNORED`,
  `FS_DN_MULTISHOT`) are absent.
- **notifier**: `linux.netdev.cmd` carries the events of `enum netdev_cmd` and
  `linux.vt.event` the notifier events of `<linux/vt.h>`, and neither carries
  another name sharing its prefix: the netdev netlink attributes, transmit
  codes and LAG types under `NETDEV_`, and the uapi ioctls, `vt_mode` values
  and `VT_WAITEVENT` bits under `VT_`.
- **signal**: `linux.signal` carries the signals, `HUP`, `KILL` and `TERM` at
  their uapi numbers, and no other name under `SIG`: the `how` of
  `sigprocmask` (`SIG_BLOCK` and its siblings), the `sigevent` notifications
  (`SIGEV_*`) and the signal stack size (`SIGSTKSZ`).
- **task**: `linux.task` carries the task states of `<linux/sched.h>` and
  nothing else: not its bounds, `TASK_STATE_MAX` and `TASK_REPORT_MAX`, nor
  `TASK_COMM_LEN`, nor an architecture's `TASK_SIZE`. The case reads the names
  and no value, since the states are internal to the kernel.

- **lookup**: `linux.lookup` answers `nil` for a symbol kallsyms does not
  carry and a lightuserdata for one it does, and rejects a non-string
  argument; a `softirq` and a `hardirq` runtime resumed past their body, the
  armed state a hook calls from, each resolve a symbol and get `nil` for an
  absent one; skipped without `CONFIG_KPROBES`, which the resolution needs.
- **constants**: a `linux.*` constant carries the value the kernel's type
  gives it: an unsigned 32-bit one past `INT_MAX`, from a `#define`
  (`TC_H_ROOT`, `TC_H_INGRESS`, `TC_H_MAJ_MASK`) and from an enum
  (`RT_TABLE_MAX`), is positive; a signed one below zero (`TC_ACT_UNSPEC`,
  the `NF_IP_PRI_*` and `NF_BR_PRI_*` priorities down to `INT_MIN`) keeps its
  sign; and one within `INT_MAX` is unchanged. `linux.errno` holds each errno
  positive, under the name `linux.errname` gives its value (`EPERM`, `ENOENT`,
  `EAGAIN`, `ENOMEM`, `EACCES` and `EINVAL` read the uapi values), an alias
  such as `EWOULDBLOCK` beside the name it shares a value with. A constant
  whose `#define` names another integer define is carried: the system calls
  `asm-generic/unistd.h` defines as their `__NR3264_` numbers, `mmap` among
  them, are in `linux.syscall.numbers`. One whose `#define` is a cast is
  carried where its spec lists it: `INT_MAX`, `((int)(~0U >> 1))` in
  `vdso/limits.h`, is `linux.limits.int.MAX`. `linux.eth` carries the
  Ethernet lengths (`ETH_HLEN`, `ETH_ALEN`) at its top, beside the `proto`
  table that holds `ETH_P_IP`, and no `ETH_P_` name there;
  `linux.tls.record` carries the record types of `<net/tls_prot.h>`
  (`TLS_RECORD_TYPE_HANDSHAKE`).
- **schedule**: `linux.schedule` sleeps and returns the time left in a process runtime, refuses a
  timeout outside 0 to 2^31 - 1 with `out of bounds` and takes 0, and sleeps in
  the body of a `softirq` or `hardirq` runtime, which runs in process context; resumed past the
  body, the armed state a hook calls from, each refuses with "not allowed once the runtime is
  armed". A build without the refusal sleeps under the armed runtime's spinlock, so the test skips
  unless the `lualinux` it runs against carries it.
- **netns**: `linux.netns` resolves pid 1 to the initial namespace in a
  process runtime, in its body and resumed past it, and in the body of a
  `softirq` and a `hardirq` runtime, which runs in process context; resumed
  past the body, the armed state a hook calls from, each answers the call
  without a pid and refuses one with a pid with "not allowed once the runtime
  is armed", since resolving it takes the task's lock.
- **errname**: `linux.errname` names an errno given with either sign and answers
  "unknown" for `INT_MAX` and `-INT_MAX`; it refuses `INT_MIN`, whose absolute
  value an `int` cannot hold, and a number past an `int`, as out of bounds,
  rather than naming its low 32 bits.
- **ifindex**: `linux.ifindex` resolves `lo` to its index and `linux.hwaddr`
  that index to `lo`'s address, and each answers `nil`, alone, for a name or an
  index no device has.
- **hwaddr**: `linux.ifindex` and `linux.hwaddr` resolve a device in the
  initial network namespace: `lo` is index 1 with six zero bytes, and a dummy
  device has the index and the address sysfs gives it. The name and index of a
  dummy moved into a namespace of the test's own each answer `nil`;
  `linux.hwaddr` raises "out of bounds" for an index outside 1 to `INT_MAX`,
  `lo`'s past 32 bits among them (skips without dummy devices or network
  namespaces).
- **tracing**: `linux.tracing` turns kernel tracing off and on given
  `false` and `true`, and answers the state it leaves, in a process, a
  `softirq` and a `hardirq` runtime resumed past their body, the armed state a
  hook calls from; given nothing or `nil` it reads the state and changes
  nothing, and it refuses any other value as `boolean expected`, changing
  nothing. The script leaves tracing as it found it. Skipped without
  `CONFIG_TRACING`, where the kernel's three are stubs.
- **tracefs**: `/sys/kernel/tracing/tracing_on`, which the shell reads between
  two runs of a script, shows 0 after `linux.tracing(false)`, 0 still after a
  second one, on a state already off, and 1 after `linux.tracing(true)`; a
  trace instance the test makes keeps its own `tracing_on` at 1 after a
  `linux.tracing(false)`. `linux.tracing()` answers `false` once the shell wrote
  0 to that file after a `linux.tracing(true)`, and `true` once it wrote 1 after
  a `linux.tracing(false)`. The state is the whole host's, so the test writes
  back the one it found, on a failure and on a signal too. Skips where tracefs is
  not mounted at `/sys/kernel/tracing` or makes no instance.
- **time**: `linux.clock` carries `REALTIME`, `MONOTONIC` and `BOOTTIME` at
  their uapi ids and no other clock. `linux.time` reads the real time given
  nothing or `nil`, between two reads of `REALTIME`; two reads of `MONOTONIC`
  or of `BOOTTIME` never decrease, `MONOTONIC` read first is never past
  `BOOTTIME` read after it, `BOOTTIME` falls between two reads of
  `/proc/uptime`, to the centisecond it shows, and `REALTIME` read after
  `BOOTTIME` is ahead of it by the `btime` `/proc/stat` shows, to its second.
  It refuses `CLOCK_TAI`, -1 and
  an id past an `int` as "invalid clock", and an armed `softirq` and an armed
  `hardirq` runtime, the state a hook calls from, read each clock. The case
  runs again from a time namespace whose offsets shift `MONOTONIC` by a billion
  seconds and `BOOTTIME` by a million, where `linux.time` reads the initial
  namespace's clocks while `/proc/uptime` adds the boottime offset and `btime`
  takes it off, so the script takes back the boottime offset `run.sh` writes
  for that run; that run is skipped without time namespaces. `MONOTONIC`
  and `BOOTTIME` differ by the time suspended alone, so on a host that has not
  suspended the case cannot tell one from the other; that setting the wall
  clock moves `REALTIME` alone is not run, since the clock is the whole
  host's.
- **socket**: `linux.socket.ip` carries the `IP_` options
  `net/ipv4/ip_sockglue.c` takes, at their `uapi/linux/in.h` values, and no
  other `IP_` name: not the `IP_MTU_DISCOVER` values or the multicast
  defaults, nor `IP_ORIGDSTADDR`, the control message `IP_RECVORIGDSTADDR`
  asks for, or `IP_RECVRETOPTS`, BSD's name for `IP_RETOPTS`.

### lua

Holds the vendored Lua to the contract the top-level README documents, so a
bump of `lua/` that drops a kernel guard fails here instead of compiling, the
`util` module to its documentation on that Lua's stack, `run_test`, in
`tests/lib.sh`, to failing on a case that failed and naming it, and `test`, in
`tests/lib.lua`, to naming the line that raised.

- **floats**: no float literal, exponent, hexadecimal float or `^` compiles;
  `/` is integer division on a constant, a register and a coerced string,
  raises on zero and dispatches `__idiv`; `__div` and `__pow` are not
  metamethods, on a table or on a string; `math` keeps only its integer
  half; `tonumber` refuses every float spelling; `string.format` refuses
  every float conversion; `string.pack` refuses `f` and `d` and packs and
  unpacks `n` as an integer.
- **identifiers**: `_VERSION` is `"Lua 5.5-kernel"`, `collectgarbage("count")`
  answers in bytes, `package.path` resolves under `/lib/modules/lua/`, `os`
  and `debug.debug` are absent, `io` has no default stream, pipe or
  `setvbuf`, and `package` has no `cpath` and resolves a C module in the
  kernel symbol table.
- **require**: a `require` finds a binding before a Lua file of its name,
  `device.lua` in the suite's directory. A `softirq` and a `hardirq` runtime
  resumed past their body, the armed state a hook calls from, get back a
  module the body loaded and are refused, with `not allowed once the runtime
  is armed`, a `require` of a binding or of a Lua library the body did not
  load, `package.loadlib` and `package.searchpath`, since opening a file
  sleeps and loading a binding takes a module reference an atomic allocation
  can leak; the body allows them, and called by `pcall` `package.searchpath`,
  with a name and no path, raises `bad argument #2 to 'package.searchpath'` and
  `package.loadlib`, with no argument, `bad argument #1 to 'package.loadlib'`,
  the names a process runtime gives them, and `package.searchpath` called in the
  body with a name and no path raises `bad argument #2 to 'searchpath'` after
  the body's file and line,
  where a build that calls them through `lua_call` names them `'?'` and gives
  no line. The body empties `package.path`, so a build
  without the refusal opens no file from the callback and answers `not found`.
  The callback's `loadfile` returns the armed refusal and its `dofile` raises
  it; both are called without a name, which the body answers with `cannot
  open` and for which a build without the refusal opens no file either.
  The body and the callback are refused `require("io")` with `'io':
  process-context class in interrupt-context runtime`; without that refusal
  the body of a module build answers `not found` and that of a built-in one
  gets `io`.
- **loadfile**: `loadfile` and `dofile` of `/lib/modules/lua`, and a `require`
  whose `package.path` resolves to it, answer `EINVAL`, the errno's name, as
  a failed kernel call raises it: the directory opens and its `kernel_read`
  fails. For a path the kernel does not open, `loadfile` returns, and `dofile`
  raises, `cannot open <file>: ` and the errno's name: `ENOENT` for a missing
  file and `ENOTDIR` for one under a regular file.
- **patterns**: a pattern nests at most 32 levels: 31 optional items match in
  `string.find`, `string.match`, `string.gmatch` and `string.gsub`, and 32
  raise `pattern too complex` in each; 15 captures and an optional item match
  and 16 captures raise, a capture taking two levels. A build without the
  bound recurses 33 levels, harmlessly, and matches.
- **util**: `util.bin2hex` encodes every byte value in a string of 2048
  bytes, past the 200 slots of `LUAI_MAXSTACK`, and `util.hex2bin` decodes it
  back from either case; each returns the string alone, the empty string
  included, and `hex2bin` refuses an odd length and a character that is not a
  hexadecimal digit with `invalid hexadecimal string`.
- **report**: a case of `tests/lib.lua`'s `test` raises `ELOOP` at level 0,
  which carries no position, as an errno a binding raises: `run_test` fails the
  script, and what it prints carries the line `test` prints for the case,
  `FAIL`, the case's name and `ELOOP`, a tab between them. Where `run_test`'s
  pattern misses that line, or `test` prints another, `run_test` prints the
  traceback alone, which names neither the case nor its error.
- **report_cut**: the same with an error of 5120 bytes, past the 1021 a `print`
  leaves in a record of the kernel's log: the traceback, which `test` prints
  last, is cut, and the `FAIL` line alone fails the script, where a `run_test`
  that fails on `KTAP_ERRORS` alone passes it. A line `KTAP_ERRORS` matches, as
  the traceback's do where the record is not cut, fails the case, which then
  proves nothing of the `FAIL` line.
- **raise**: a case of `test` raises `ELOOP` at level 0, and the traceback under
  its `FAIL` line names the line of that raise, where one taken after `pcall`
  names the call of `test` alone. A raise of `true` fails its case with `true`
  as the error, and a memory error, for which Lua calls no message handler,
  fails its own with no traceback of an earlier raise. The skip function gets
  the error as raised, with no traceback behind it.
- **report_unskipped**: the same as `report` with a skip function, the third
  argument of `test`, that answers nothing for the error: `test` still prints
  the `FAIL` line. A `test` that reports every error of a case with a skip
  function as skipped prints `SKIP`, and `run_test` passes the script.

### luac

- **run**: the bytecode compiler `lunatic`: compiled chunks (full and
  stripped) run under `lunatik run` and `require`; error messages carry the
  source path and line, or `?:?:` when stripped; `-l` lists a compiled
  chunk; a syntax error names the file and line, `-p` writes no chunk, and
  250 inputs compile in one call; `lunatik compile` forwards its arguments
  and `lunatic`'s exit status; a stock (float) number format is rejected
  by the chunk header, in the kernel and as an input to `lunatic`; `-e` with
  the host's byte order gives the default output and with the other order a
  chunk the kernel's header check rejects;
  `load(..., "t")` rejects a chunk in the kernel. Skips when `lunatic` is
  not installed.

### luaebpf

Tests for the Lua to eBPF compiler. Each case compiles a program file with
`lunatik bpf`, loads what it emits on the running kernel and runs it with
`bpftool prog run`; the object and the pins are removed in a `trap` that also
runs once up front. Skips when `lunatic` or `bpftool` is missing, when
`/sys/fs/bpf` is not mounted, or when the kernel publishes no BTF.

Every corpus case is differential: each program keeps the value its function
computes in a map the program file declares and returns its default verdict;
the body runs the same programs on the host and writes what each kept beside
the object, and the case compares that with the 64 bits the compiled program
kept, and its verdict with the default. Where the interpreter raises, the
compiled program keeps nothing and owes the error verdict of its type instead,
`XDP_ABORTED` or `TC_ACT_SHOT`, and a stop writes the interpreter's error into
the kernel's trace ring, `<file>:<line>: <reason>`, and counts one stop at the
place of that line in the map `luaebpf_errors` the object declares. A case
that reads that line skips where no trace ring is mounted at
`/sys/kernel/tracing` or tracing is off, and reads it from an object whose
rate limit, ten lines every five seconds, the stops before it have not spent;
it reads the counts beside it through `luaebpf.errors`, the reader of
`lunatik bpf --errors`.

- **host**: the body runs from the chunk `lunatic` compiles, rewritten for
  the CLI's Lua, and computes as the kernel does: `10 / 4` is the integer 2,
  and `"10" // 3` is 3 through the metamethod event the rewrite renumbers. It
  requires `bpf.xdp`, `linux.xdp.action` and `luaebpf.proto`, takes `class`
  from the kernel scripts rather than the compiler's `lunatik.class`, and
  loads a module installed as the stripped chunk `lunatic` writes, whose own
  `10 / 4` is 2. `luaebpf.proto.read` hands back a function's own bytecode,
  whose `numparams`, `maxstacksize`, first opcode, first line and source the
  body asserts, with `/` read as `IDIV`; a function and the one it returns,
  and two functions, written on one line, each read as themselves; and
  `xdp.program`, which the CLI's Lua compiled from source, is refused. The
  body reads none of the host's modules: a `luaebpf.*` module the compiler
  itself does not load is reached through the host's path, and `class` and
  `struct` come from the kernel scripts though a Lua module on
  `LUA_PATH_5_5` and a C one on `LUA_CPATH_5_5` carry their names. The
  compiler's own read of `linux.bpf`, for the kernel's stack limit, comes
  from the kernel scripts too, though a Lua module on `LUA_PATH_5_5` carries
  that name.
- **scripts**: `lunatik bpf --scripts` names the directory the body requires the
  kernel scripts from in place of `/lib/modules/lua`. Through a directory laid
  out as that one, named relative to where the compile runs, whose
  `linux/xdp.lua` gives `PASS` a value no kernel gives it and whose `class` is a
  `class/init.lua` of its own, the body's `class` is that file and the program,
  which returns the `action.PASS` the body read, returns that value.
  `luaebpf.compile`, called in one process for `/lib/modules/lua`, then for a
  directory whose `linux/xdp.lua` gives `PASS` another value and which lacks
  `class`, which raises, and then for the first directory, named by its absolute
  path, reads that directory the third time and writes the object `lunatik bpf
  --scripts` wrote. The directory's `linux/bpf.lua` is `/lib/modules/lua`'s
  until the case gives it a stack limit no frame fits, under which the program
  is refused naming that limit: the compiler's own read of the kernel scripts is
  the directory's too. A module the directory lacks, `class`, is not found, the
  message naming the directory's paths and none under `/lib/modules/lua`, which
  holds one, and no object is written. The compile without `--scripts` reads
  `/lib/modules/lua`, `--scripts` on a copy of it reads the copy, and the two
  write the same object.
- **object**: no program file and no translator: the CLI's Lua assembles an
  XDP program of five instructions by hand with `luaebpf.insn`, a jump over
  one of them and a 64-bit immediate among them, and writes it with
  `luaebpf.elf` and `luaebpf.btf`, once little-endian and once big-endian,
  whatever the host's order. For each, `readelf` reads a relocatable eBPF
  object in that byte order whose sections are `xdp`, `license`, `.BTF`,
  `.BTF.ext`, `.symtab` and `.strtab`, the program a global `FUNC` symbol
  sized by its six slots, the instructions as assembled in that order with the
  register nibbles where `bpf_insn`'s bitfields take them in it, the jump's
  offset resolved and the immediate split in two, and `Dual MIT/GPL` in
  `license`; `bpftool btf dump file` reads the program's `FUNC` over its
  `FUNC_PROTO`, and the `.BTF.ext` header sizes one `func_info` and a
  `line_info` per source line, whose strings `.BTF` carries. The big-endian
  `.BTF.ext` is the little-endian one with every field swapped, and
  `llvm-objdump` reads the big-endian object for `bpfeb` as it reads the
  little-endian one for `bpfel`. Skips when `readelf` or `bpftool` is missing,
  or when `luaebpf` is not installed, and the `llvm-objdump` case where it is.
- **types**: no program: the CLI's Lua loads `luaebpf.emit.frame` alone and
  declares types through `frame.type`. One declared into `word` and `untested`
  takes a bit of its own, under its name, in those two classes and not in
  `proxy`, and one declared into no class sits in none; a class the frame does
  not read is refused at the declaring line, naming the class. Skips when
  `luaebpf` is not installed.
- **order**: the program files of **call** and **mapget**, copied under a
  first line that sets `luaebpf.emit.bigendian`, once to the host's order and
  once to the other, compile in either, the other's against the kernel's BTF
  swapped into that order, where mapget's packet reads find `xdp_md`: `readelf`
  reads each object in the order its body set, `llvm-objdump` reads the other
  order's objects for its target as the host order's for the host's,
  relocations included, and `bpftool` reads the same BTF out of both. With the
  body set to the other order, a map keyed in the host's explicit order is
  refused with its line, and one keyed in the other's, in `=` or in none
  compiles. The `llvm-objdump` case skips where it is not installed.
- **pass**: a file declaring two programs; `loadall` pins one per
  `xdp.program` call, `prog run` returns each verdict, the `license` section
  reads `Dual MIT/GPL`, and the BTF carries one `FUNC` per program; a program
  returning `nil` takes its default verdict, as one returning nothing does.
  With no `-o` the object takes the input's own name, and an `-o` the CLI
  cannot write exits 1 naming it.
- **lineinfo**: the verifier's log quotes the Lua line, its text, which v6.9
  and later follow with `<file>.bpf.lua:<line>`; with
  `LUAEBPF_DROP=lineinfo` it carries no Lua line, and with
  `LUAEBPF_DROP=verdict` the program never writes `R0`, is rejected, and the
  rejection still names the Lua line.
- **arith**: every arithmetic and bitwise operator in its register, constant
  and immediate forms over negatives, zero, `-1`, `mininteger`, `maxinteger`
  and shift counts of 0, 1, 63, 64, 65 and `-1`.
- **divzero**: `// 0` and `% 0`, by a constant divisor and by one the program
  computes, return `XDP_ABORTED` and not the default the file names, and keep
  nothing, and one run of each logs "attempt to divide by zero" or "attempt to
  perform 'n%0'" at its file and line, once and alone, and counts one stop at
  its place and none at another, past twenty runs of `mininteger // -1`, which
  log and count nothing and spend none of the rate limit; twenty runs of one,
  in the object loaded again, log ten lines and count twenty, a run of another
  of its programs logs none after them and counts one, and a run six seconds
  later logs one more;
  `mininteger // -1` and `x % -1` match the interpreter; with
  `LUAEBPF_DROP=divisor` the programs keep the raw eBPF answers instead.
- **verdict**: a verdict the program computes at either end of its type's
  actions, `XDP_ABORTED` and `XDP_REDIRECT`, `TC_ACT_UNSPEC` and `TC_ACT_TRAP`,
  is returned, and so are both TC ends where the compiler holds them; one past
  either end, one whose low 32 bits are an action and whose high ones are not,
  and one a called function computes return the error verdict of their type,
  `XDP_ABORTED` or `TC_ACT_SHOT`, and not the default, one run past the last
  action and below the first on XDP and past the last on TC logging "invalid
  action" at the line of the return, once. A verdict the compiler
  holds outside the actions, a boolean, a value that is a boolean on one path,
  and a default verdict outside them are refused with their lines; with
  `LUAEBPF_DROP=action` the verifier still loads the programs and `prog run`
  returns the raw low 32 bits.
- **branch**: every comparison in its register and immediate forms with a
  negative against a positive, `if`/`elseif`/`else`, `and`, `or`, `not`,
  `TEST`/`TESTSET`, a boolean held in a register, Lua's truth, where `0` is
  true, and `==` against `nil`, `true`, `false` and a captured string, which
  only the two types answer for once the compiler no longer holds the value.
  No row stops, and the run of the corpus writes no line into the trace ring.
- **forconst**: a numeric `for` whose bounds the compiler proves: forward,
  zero-trip, descending, a step above one, a negative start, a nested pair
  and a `goto` forwards, to the end of the body and out of the loop, none of
  them taking a `may_goto`.
- **forvar**: a numeric `for` whose bounds the program computes: the kernel's
  iterator counts its passes on every kernel, it takes a `may_goto` header on
  one that has it, verifies and terminates with the interpreter's answer; a
  break, a return, a stop and a goto out of two loops, alone and from an inner
  loop, and a stop in a function called inside one, each destroying the
  iterators it leaves; a step that is zero at run time, in the program and in a
  function it calls, returns `XDP_ABORTED`, and so does a loop of more passes
  than the iterator counts, or of a count past the int it takes, in either,
  keeping nothing; in the object loaded again, one run of a zero step, in the
  program and in a callee, of a division by zero in a loop and of each loop
  past what the iterator counts logs "'for' step is zero", "attempt to divide by
  zero" or "'for' outruns the budget the kernel gives it" at the line of its
  `for` or its division, once, and so do the loops past the `may_goto` budget
  where the kernel has it; a step that is zero at compile time is refused. On a kernel
  that has `may_goto`, two loops the iterator counts whole, one in the other,
  whose passes outrun the budget the kernel gives the `may_goto` of one call,
  counted or timed, return `XDP_ABORTED` and keep nothing; the case skips on a
  kernel without it.
- **call**: calls to file-declared functions as BPF-to-BPF subprograms: one
  call, two levels, four arguments, a shared helper, the deepest chain
  `MAX_CALL_FRAMES` takes with every level able to abort, a helper returning
  true or nil, which its caller tests, a call asking for two results, where
  Lua fills the second with nil, and a body that spills to the frame; a
  division inside a called function returns `XDP_ABORTED` and not the default
  the file names, a row past such a call adding one so that a caller that went
  on past the flag is not read as `XDP_ABORTED`, and a callee that reaches
  nothing but its abort tail still loads; one run of a division by zero six
  frames down, two and one logs the callee's line once and counts one stop at
  its place, and its callers log and count nothing; one static BTF
  `FUNC` per subprogram; five arguments, since the fifth register carries the
  abort pointer, a call short of an argument the callee declares, and
  recursion refused with their lines.
- **btfview**: `bpf.vmlinux` against `bpftool btf dump file
  /sys/kernel/btf/vmlinux format raw`: the size of `xdp_md` and `__sk_buff` and
  the byte offset and four-byte width of every field the context proxies
  expose, `iphdr`'s whole-byte members, its bitfields no field of the layout
  and its anonymous union absent from it though the dump names them, every
  member reported of `xdp_md`, `__sk_buff`, `iphdr`, `tcphdr` and
  `flowi_tunnel` marked `bigendian` exactly where the dump types it `__be16`,
  `__be32` or `__be64`,
  every bitfield the dump names of `iphdr` and `tcphdr` reported with a mask of
  its width under a naturally aligned load that covers it, views of those two
  layouts reading the version, `ihl`, total length, protocol, destination
  port, `doff` and flags of the corpus's SYN and ClientHello, a BTF the case
  writes, of a struct with a bitfield of an `int`, reported signed, one that
  crosses the four bytes of its type, reported under the load of eight that
  covers it, and one no load of eight bytes covers, absent though `bpftool`
  names it, and a struct the kernel does not publish raising a message that
  names it. `lunatik bpf --btf` on a
  copy of the kernel's BTF answers the same layouts and writes the same object;
  the kernel's BTF swapped into the byte order the host does not use, which
  `bpftool` reads as it reads the kernel's, answers the same layouts through
  `--btf` to a copy of the program file that sets `luaebpf.emit.bigendian` to
  that order, but for each bitfield's shift, which counts from the other end of
  the same load. A BTF of another order than the object's is refused naming both,
  the swapped one for an object in the host's order and the kernel's for one in
  the other, and so are a `--btf` that cannot be read, one that holds no BTF
  header, an ELF object, and one cut short of what its header sizes, each
  naming the path.
- **ctx**: one program file declares both kinds, so the object carries an `xdp`,
  a `tcx/ingress` and a `tcx/egress` section and `loadall` reads each program's
  type off the section it sits in, the egress one answering `#skb` as the
  ingress one does. The XDP programs read `ctx:ingress()` and `ctx:queue()`,
  the kernel's XDP ctx object's spelling, and the TC
  ones `#skb`, `skb:ifindex()`, `skb:hash()` and `skb:priority()`, the kernel's
  skb object's, each answering what `prog run` was told to build the context
  from, the hash 0 since `prog run` sets none, the body having written those
  bytes at the offsets `bpf.vmlinux` reports; `skb:priority(v)`, of a
  constant, of `U32_MAX` and of a value computed from `#skb` with the field's
  top bit set, answers `v` back through the kernel's own context, the constant
  in `ctx_out` too, and a value the program computes past 32 bits or below zero
  returns `TC_ACT_SHOT` and leaves `ctx_out` with the priority it was
  given, one run of each logging "out of bounds" at its line, once. A field read or assigned on either context, `ctx.ingress_ifindex`,
  `ctx.rx_queue_index`, `skb.len` and `skb.priority` among them, `#` on an XDP
  context, `ingress_ifindex`, which the kernel's skb object does not carry, a
  field the struct does not carry, `skb:priority` given a boolean and a
  constant past 32 bits or below zero, `ctx.data`, `ctx:data()` on XDP and
  `skb:packet()` on TC, each the other's name for the packet, and
  `skb:data("net")`, a layer no compiled read reaches yet, are refused with
  their messages and lines.
- **packet**: every accessor the kernel's `data` object publishes, `#`, an
  offset an earlier read computed, a read inside `examples/common/sni.lua`'s
  `u16` helper and an accessor asked for two results, where Lua fills the second
  with nil, each over the five packets of `packets.lua` through `ctx:packet()`
  and through `skb:data()`, against the interpreted twin reading the same
  bytes with `string.unpack`; a method neither proxy has, `getuint64` among
  them, is refused by name, and so is an accessor called without an offset or
  with one that is not a number, and a function an earlier call compiled for a
  number that a later one hands a packet. An XDP read wider than a byte is
  refused, and a byte read is not, where the kernel lacks efficient unaligned
  access, while a TC read that wide compiles, since `bpf_skb_load_bytes`
  copies its bytes into the frame: the program file's body sets
  `luaebpf.emit.unaligned` to the answer such a kernel gives, since the suite
  runs on x86 and arm64, which always have it.
- **bounds**: a read one byte past the last, one above the offset ceiling, one
  that lands in the whole ClientHello but past the truncated one, one at a
  negative offset the program computed, and one past 32 bits whose low 32 name
  the packet's first byte, each through `ctx:packet()` and through
  `skb:data()` and declared under two defaults, each returning `XDP_ABORTED` or
  `TC_ACT_SHOT` whatever default the file named, one run of a read past the
  end and of one above the ceiling on XDP, and past the end and past 32 bits on
  TC, logging "out of bounds" at the read's line, once, and so does a read past
  the end in a program file named `ação.bpf.lua`, whose path the line carries
  as it is; with `LUAEBPF_DROP=bounds` the
  object is still written and the verifier refuses it naming an invalid packet
  access, and with `LUAEBPF_DROP=loadbytes`, which drops the test of what
  `bpf_skb_load_bytes` answers, it verifies and the TC reads past the last byte
  and above the ceiling keep 0, the second since a TC read tests its offset
  against `INT_MAX`, the helper's own bound, and not against the ceiling.
- **nonlinear**: `skb:data()` on an skb that is not linear, which `prog run`
  builds only from v6.19: the TC program is attached with `tc` to the egress of
  a veth pair whose peer sits in a namespace, lets a packet shorter than 1024
  bytes out, and drops a longer one whose `#skb:data()` is `#skb` and whose last
  byte is an `X`, letting the rest out. A short ping is answered, and of two
  long ones, which `ip_append_data` builds linear, the one of `Y` is answered
  and the one of `X` is dropped; of two TCP segments carrying 1024 bytes, whose
  payload `tcp_sendmsg` keeps in page fragments past the linear head, the one
  of `Y` reaches the listener and the one of `X` does not, as the kernel's
  `skb:data()` reads such an skb in a tc callback. Of two
  pings of 65507 bytes, packets of 65549 with their headers, which the veth's
  MTU of 65535 lets out whole, the one of `Y` is answered and the one of `X` is
  dropped, by a read of the last byte of a packet past 65535 bytes. The same
  program attached at the host side's ingress, in a run of its own, answers the
  pings and the segments the namespace sends the host the same way. Skips the
  device cases without `socat` or `tc`.
- **mapget**: the maps a program file declares are created and pinned by
  `bpftool prog loadall ... pinmaps`, each as the type its constructor names,
  and every program is run against the empty
  maps and against maps the case seeded from the shell: a key present in a hash
  and in an LRU hash, a key absent from it, a key computed from the packet, an
  array index in range,
  where a lookup answers a pointer to zeros and Lua reads 0 as true, one past
  the array's entries, a lookup whose pointer is spilled to the frame, a
  register nil on the path that skips the lookup, tested as the lookup is, on a
  frame that takes the lookup and on one that skips it, a key
  the program computes past its unsigned or its signed spec, whose low bytes are
  a seeded key, which stops the program, and a negative key a signed spec
  packs. Each program keeps what it finds in the map `results`, and the program
  file's body writes what each owes either way, from the constants and specs
  the programs were compiled against, a key `string.pack` refuses owing
  nothing. An untested use, a string key, a
  method call on a lookup and a register two lookups in different maps merge
  into, at a branch or through a loop's back edge, are refused with their
  messages and lines, and so is a declaration the
  object cannot carry: a key spec of two values, one that pads its integer, a
  value spec Lua cannot read back or reads as a float, a width no load covers,
  no entries, a name BTF cannot spell, `luaebpf_errors`, the map the compiler
  counts the errors in, an array keyed by eight bytes, a foreign byte order, a
  name declared twice and a constructor without a name.
- **mapset**: the programs run first and the shell reads the pinned maps
  afterwards, so what is asserted is what the kernel kept: an update under a key
  the compiler folded in and one the program computed from the packet, a delete
  of a seeded entry, a delete of a key that was never there, and an update of an
  array entry, all against the bytes the program file's body wrote from the
  constants and specs the programs were compiled with. A value the program
  computes past its unsigned or its signed spec, and a key past its spec in an
  update and in a delete, return `XDP_ABORTED`, and the entries their low
  bytes name are found untouched; a negative value a signed spec packs is kept.
  A write the map refuses, an index past an array's entries, a second key in a
  hash of one entry and a delete from an array, returns `XDP_ABORTED`, and
  what the map held is kept. In the object loaded again, one run of each of
  those stops logs at the write's line, once, `string.pack`'s "unsigned
  overflow" or "integer overflow", or "the map '<name>' refused the update" or
  "the delete". A value that is not a number is refused.
- **struct**: a map whose value spec is a `struct` codec, read a field at a
  time: one field of every width and signedness with a gap the codec reads as
  padding and a field marked `bigendian` of each width, a signed one and a
  byte, which a compiled read does not swap, among them, and a layout
  `bpf.vmlinux` read out of the running kernel's BTF seeded with an IPv4
  header, whose `tot_len` the layout marks `bigendian` and whose `ihl` and
  `version` are bitfields, each answering what the same codec, or for a
  bitfield its view, reads off the bytes the case seeded. A write to a field or to
  the whole value, a field the
  codec does not carry, an index into the value, a constant, one a local holds
  and one the program computes, a field whose width no eBPF load covers, a spec
  that is neither a format nor a codec, and a field read through a value two
  struct maps merge into are refused, and so is a lookup the program has not
  tested, a field read of it as a value that may be nil and an index into it
  and a write to it as they are on the tested value. A field wider than a byte
  is refused, and a byte field is not, where the kernel lacks efficient
  unaligned access, the program file's body setting `luaebpf.emit.unaligned`
  as in **packet**.
- **view**: `codec:view(p, at)` in a compiled function, a field read by name as
  one packet read at the view's offset plus the field's, over the five packets
  of `packets.lua` through `ctx:packet()` and through `skb:data()`, against the
  interpreted view of `lib/struct.lua` reading the same bytes: of the kernel's
  `ethhdr`, `iphdr` and `tcphdr` as `bpf.vmlinux` lays them out, the
  big-endian `h_proto`, `tot_len`, `dest` and `seq`, the byte `ttl`, the
  `__sum16` `check` in the kernel's order, the bitfields `version`, `ihl`, `doff`
  and `psh`, and the TCP header at the offset `ihl` gives, and of a codec the
  body writes over the source address, a signed byte, a signed big-endian field,
  a signed native one, a signed bitfield and a big-endian field of eight bytes.
  Each view is made in a function the program calls with the packet, and in the
  program's own frame, where a read past the end, `doff` on the ICMP echo,
  stops the program after an earlier field kept its value, one run of it in the
  called function logging "out of bounds" at the line of the read, once, on XDP
  and on TC, and a view each arm of a branch makes of the one struct is read
  where the arms meet. A view with no
  offset, where an earlier call left a number in the register the offset would
  take, over the context or at an offset that is not a number, another method
  of a codec, a field the layout lacks, a write, an index, a method on the view,
  a view passed to a function or returned, one that may be nil, one two structs
  merge into, a read in a function that assigned the parameter its packet came
  in and a width no eBPF load covers are refused with their messages and lines. An
  XDP field wider than a byte, a two-byte bitfield's load among them, is refused,
  and a byte field and a bitfield of a byte are not, where the kernel lacks
  efficient unaligned access, while a TC field that wide compiles, as in
  **packet**.
- **refuse**: every construct the phase 1 subset refuses, one program file per
  row, asserted on its exact message and Lua line, on the non-zero exit, and
  on no object being left behind; a global, a table of the body and a map's
  field written through an upvalue, a verdict that may be nil, which a register
  cannot tell from `0`, a join compared by `==` and by `<`, tested and in
  arithmetic and a string the body holds, alone and joined with another, each
  refusal naming the type the register holds first and what else it may be,
  arithmetic on a join of three types naming the other two, nil last, and
  on one that holds no nil naming none, a test of a join of nil and the
  context, a type the compiler declares after nil, naming the context first
  and nil last, a float the CLI's `math`
  returns, as a value, as a
  table's field and as the default verdict, a float literal `lunatic` refuses
  to parse, a C function handed to `xdp.program`, a function the CLI's Lua
  compiled from a string, a map key the compiler holds that its spec does not
  pack, in a register and as a `GETI` index, a value it does not pack, and
  `xdp.program` and `tc.program` called with no default verdict, with options
  and with none, at the line of the program's function, among them.
- **count**: a thousand stops on each of two CPUs at once sum to two thousand,
  skipped on a host of one CPU; the places of a program file are its lines a
  stop logs, each once in the order the compiler met them: two reads of one
  line are one place, which a stop at either counts, and a division and a
  modulo on one line two; a function two programs call is one place, which a
  stop of each counts, and the file names it `luaebpf_errors`, which the
  object keeps for the map and names the function otherwise; and a program
  file that stops nowhere declares no `luaebpf_errors` and carries no lines,
  and in one that names its program and the function it calls
  `luaebpf_errors`, the object keeps the name all the same: the program takes
  `luaebpf_error_2` and the function `luaebpf_error_3`, as a second and a
  third function of one name do, the run pins the link as
  `luaebpf_error_2-link`, and `lunatik bpf --errors` prints nothing and exits
  0. Then a loader case over
  `stopper.bpf.lua`: the run pins `luaebpf_errors` and `luaebpf_errors-lines`
  beside the link, `lunatik bpf --errors` prints nothing before a stop, then
  `1 <file>:<line>: out of bounds` and `2 <file>:<line>: out of bounds` for the
  read a frame of the Ethernet header alone stops at, which the case runs by
  the id the device carries, and nothing for the division no frame stops at; a
  second run starts at zero, a stop takes the pins down with the root, after
  which `--errors` exits 1, and `--errors` with `-o`, `--btf` or `--scripts`,
  with a second script, or with no script, exits 2 with the usage.
- **budget**: the "processed N insns" figure the verifier prints for the
  worst program of each corpus, reported as a comment and asserted under a
  ceiling; the calls into the kernel Lua runtime are counted where the kernel
  publishes `luaxdp`'s BTF.

The loader cases run `lunatik run --dev=` and `lunatik stop` over a program
file the case compiles and puts at the script's path under
`/usr/local/lib/bpf/luaebpf`, where `lunatik run` looks for it, since
`make install` compiles none of this suite's, and attach to a veth pair of the
suite's own; each tears down before it reads its verdict.

- **load**: the run pins the map the program file declares under
  `/sys/fs/bpf/lunatik/<script>/`, beside `luaebpf_errors`, the map its errors
  count in, and `luaebpf_errors-lines`, the lines of their places, registers
  the runtime, and pins the link
  whose program the device then carries. The kernel script opens the map by
  its pin path, which it can only do if the map was pinned before the runtime
  started, so its line is the order. A script with an object and no `.lua`
  runs the program alone, with no runtime, and its stop exits 0 and takes the
  program and the root down.
- **stop**: a stop leaves no root, no directory above it that held only the
  root, no runtime, and nothing on the device even while another pin holds the
  link, which only a detach takes off; a run after it attaches again. A run
  over the root a crashed run left removes it rather than adopting its maps,
  which the case stages as a map of the declared name with a capacity the
  program file does not declare. A run of
  a script still running is refused with its root and its program untouched,
  and so are a run spelled with a doubled slash and a stop spelled with a
  leading one, which name the live root under a spelling the runner does not
  find running; where no runtime holds the root, a program with no kernel
  script, the run redeploys, and the new program id on the device proves it. A
  stop of a name that only parents a live root exits 1, not running, and leaves
  that root alone; a stop spelled with the `.lua` the runner drops takes the
  deployment down; a stop of a name that climbs out of the pins path removes
  nothing where it lands. A script whose kernel script the case removes under
  its run, its object left, is still the runtime its run started: a second run
  is refused, already running, with the live root and program untouched, and
  its stop takes the runtime, the root and the program down. So is one run with
  no object whose kernel script then leaves and whose object arrives: a run of
  the program is refused and pins nothing, and a stop takes the runtime down.
  A name that spells a pin of a live root has no root of its own: a run of the
  map's name, with an object staged for it, exits 1 where it would pin its maps
  under that name, a stop of the map's name stops the kernel script the case
  runs under that name and exits 0, a stop of it with nothing running under it
  and one of the link's exit 1, not running, and `lunatik bpf --errors` finds no
  program under the map's, all with the live pins and program untouched, and the
  stops with the live root's runtime still registered.
- **closed**: a script whose only part is its object, `loader.bpf.lua`'s
  installed as `bare`, runs and stops with `/dev/lunatik` closed to writes, a
  node of the driver's own device with mode 0400 bound over it in a mount
  namespace of the case's own, for a CLI without the capabilities that let root
  past a mode: the run pins the maps and the link, the device carries the
  program the link holds, and no runtime is registered; the stop exits 0 with
  the link, the maps and the root gone; a second run redeploys, and a stop of
  it once stopped exits 1, not running; a stop after its object was removed and
  a kernel script installed under its run exits 0 as well. `loader`, the same
  object with a kernel script beside it, writes to the driver: closed, its run
  exits 1 with the device's refusal and leaves nothing; open, it registers the
  runtime, and its stop takes it down; closed with it running, and with
  `plain`, a kernel script with no object, a second run of each is refused,
  already running, and a stop of `bare` and `loader` exits 1 with the device's
  refusal and both untouched. With the driver closed to reads as well, a run and
  a stop of `bare` exit 1 with the refusal and the live program untouched.
- **unload**: an unload, which `reload` and `lunatik test` run through, takes
  down every compiled program a run attached, the one beside a kernel script
  and the one with none, which has no runtime for the shutdown to stop: neither
  device carries a program and nothing is left under `/sys/fs/bpf/lunatik`, even
  while another pin holds a link, which only a detach takes off. An unload that
  cannot detach a pin under a link's name, a map the case pins there, still
  detaches the other roots and removes the tree, then exits 1 with the detach's
  message; one by a user other than root exits 1 with only the device's
  refusal on stderr.
- **undo**: a run that fails at any step exits 1 with that step's message and
  leaves no pin root, no runtime and nothing on the device: a program the
  verifier rejects after libbpf pinned the maps, a kernel script that raises, a
  device that does not exist with the runtime started, two XDP programs for
  one device, where the second attach fails with the first attached and pinned,
  a pin root on a tmpfs, where the load fails pinning a map with libbpf's
  reason and a program with no map fails pinning its link once attached, and a
  map a previous run left pinned under a link's name, whose detach fails.
- **notarget**: what the command line owes a compiled program, refused before
  anything is created: an XDP program with no `--dev` and an execution context
  for a script with no kernel side exit 2 naming the option, and a name with a
  dot, which bpffs refuses and which could climb out of the pins path, exits 1.
  A script with no object runs as it did before, with a runtime and no root.
- **verifierlog**: a rejected program makes `lunatik run` exit 1 printing the
  verifier's own log, which quotes the Lua line from the object's
  `line_info`; **load** loads the same program file compiled without the test
  hook, so the quote is the rejection's.
- **license**: the license a program file names in its constructors' options.
  An XDP and a TC program naming `GPL` compile into an object whose `license`
  section reads `GPL`, and `bpftool` reads both loaded GPL-compatible; under
  `Proprietary`, which `license_is_gpl_compatible` does not count, both load
  and neither is GPL-compatible, and `lunatik run` attaches an XDP one and a
  TC one, the TC one by tcx. Under it, an XDP program that may stop, dividing
  by zero, compiles and is refused at load with the verifier's "cannot call
  GPL-restricted function from non-GPL compatible program", since its stop logs
  through `bpf_trace_printk`. Under it, an XDP and a TC program calling the
  runtime compile and the run of each exits 1 with the verifier's "cannot call
  kernel function from non-GPL compatible program", leaving nothing behind,
  each skipped where its module publishes no BTF; the TC runs skip where the
  CLI's loader names a libbpf older than 1.3.0, which has no tcx. A constructor
  whose license is not that of the programs before it, one naming none
  counting as `Dual MIT/GPL`, and a license that is not a string are refused
  at the line of its function.

The runtime cases load program files whose programs call the kernel Lua
runtime with bpftool, run them with `bpftool prog run` and start the runtime
they call with `lunatik run --context=softirq`; each skips where the kernel
publishes no BTF for the module whose kfunc its programs call.

- **callback**: five XDP programs call one runtime, whose callback answers
  each by the argument it was handed: the name the program spelled reaches it
  with all eight bytes of a 64-bit argument, a call with no argument hands it
  an empty one, another argument reaches its rejection, two arguments arrive
  as two words in order, and calls in a loop whose bound the program computes
  reach it, their arguments written under the loop's iterator. The answer read before a test, as a number,
  compared by `==` with a number and by `<`, returned, negated, copied by `or`
  and tested where a join met it with another value, an argument that is not a
  number, a call from a function the program calls, a call from a program
  that declares no context, a runtime named by no script, one whose name the
  frame cannot hold, a call of the runtime itself and a method other than
  `run` are refused with their messages and lines. One runtime called from an
  XDP and a TC program names both kfuncs in the object, a function of the file
  named as the kfunc takes another name there, and the key a call
  stores reads back as the runtime's name from an object of either byte order,
  as `llvm-objdump` disassembles it.
- **miss**: with no runtime of the name called the call answers `nil` and the
  program takes its nil branch; returned there it is the program's default
  verdict, and joined with `true` it tests false, so the branch holds the zero
  word `nil` is everywhere else. With the runtime up in softirq the same
  program returns the callback's verdict; `if not v`, `v ~= nil`, `v == nil`
  and `v = v or x` take the nil arm without the runtime and the number arm with
  it, as `if v` does; and a runtime in process context is not dispatched, which
  the module logs.
- **partition**: `examples/sniclassify/classify.c`'s shape as a TC program
  under `BPF_PROG_TEST_RUN`: two packets of a ClientHello make one call into
  Lua, the second decided from the hash map the program declares; the
  priority the callback set from its argument is what the map holds and what
  `ctx_out` carries; a SYN and an ICMP echo make no call and leave the map
  empty.
- **nobtf**: an object compiled with `LUAEBPF_DROP=ksyms`, which leaves the
  kfunc out of its `.ksyms` DATASEC, fails bpftool's load and `lunatik run`
  with libbpf's warning naming the kfunc, the run leaving nothing behind; the
  same drop over a program with no call leaves the object loadable, and so it
  does over `divzero`'s programs, which may stop and name no kfunc. Compiled
  whole, the program deploys through `lunatik run`, whose libbpf resolves the
  kfunc in the module's BTF, and answers its nil branch on the device.
- **report**: compiles only. `lunatik bpf` prints on stdout one line per call
  into the runtime, with its file, its line and the runtime's name, in the
  order it met them, over two programs of one file, and nothing for a program
  file with no call.

### monitor

Regression tests for `lunatik_monitor` (spinlock + GC interaction, the gfp its caller
allocates with, the collector state it leaves, the method its raise names, and the debug
hooks it keeps off the object's lock).

- **gc**: a spawned thread uses a `sleep=false` fifo from a `sleep=true`
  runtime; `f:pop()` allocates inside `spin_lock_bh`, forcing GC that
  finalizes a dropped AF_PACKET socket. Must not trigger "scheduling
  while atomic".
- **gfp**: a process runtime reads a shared `data` buffer, converts one to a string through
  its `__tostring`, pops a `fifo`, and resumes a process, a softirq and a hardirq runtime
  that read the buffer they are handed and raise a message resume copies back, each case at
  a length of its own, then allocates once more.
  A `kmem:kmalloc` tracepoint in a trace instance of its own records the gfp and the
  context of each allocation: with a spinlock held every one asks for `GFP_ATOMIC`, an
  interrupt-context runtime's after its own monitored method included, and under the
  process runtime's mutex and after the hardirq runtime's raise, `GFP_KERNEL`. Skips where
  tracefs has no instance with that event.
- **collector**: a process runtime stops its collector and calls a `fifo`'s `push`, which
  returns, and its `pop` past the capacity, which raises, then restarts the collector and
  calls `pop` both ways again. `collectgarbage("isrunning")` reads stopped after the calls
  made while stopped and running after the others: the monitor stops the collector around
  the method and restarts only one it found running. A loop of a shared `data` buffer's
  `getstring`, which allocates only inside the method, grows `collectgarbage("count")` by less
  than a quarter of what it allocated, since a method after which the heap holds more
  kilobytes is followed by one collector step after the lock is dropped; with the collector stopped the loop leaves it
  stopped and the heap holding all of it, and a loop of `getbyte`, which allocates nothing,
  runs the collector through fewer than 8 cycles.
- **name**: a process runtime calls a `fifo`'s `pop` past the capacity and reads the raise
  whole, `bad argument #2 to 'pop' (out of bounds)`: the method runs under a protected call
  from C, where `luaL_argerror` writes `to '?'` for its name, and the monitor rewrites that
  text into the name of the method it wraps. It then resumes a runtime whose body raises
  `ready?` and reads the raise of `resume`, a monitored method, whole, `ready?` and the
  newline `resume` appends: the monitor leaves any other `?` as the message wrote it.
- **hook**: a process runtime sets a call hook, a return hook and one of each with
  `debug.sethook`, pushes and pops a `fifo`, and reads what each hook saw of the C functions it
  called: the call and return of `push` and `pop`, the wrappers, and never the method the
  monitor calls under the lock, since the monitor clears a call or return hook for the method.
  A hook set across a `pop` past the capacity, which raises, sees the `push` after it, and a
  count hook set over a loop of pushes and pops fires: the monitor leaves it set, its countdown
  running on. Last, a call and return hook that sleeps with `linux.schedule` on every event,
  set once a hook that does not sleep has read the events from outside the lock, leaves no
  `BUG: scheduling while atomic`.

### netfilter

- **verdict**: what a hook's callback returns decides the packet. One `LOCAL_OUT`
  hook per mark and one marked ping to the loopback per case: a callback that
  returns nothing, or that raises, accepts the packet, as `ACCEPT` does; one that
  returns a value that is not a number, a verdict spelled as a string, a number
  outside the verdicts, `1 << 32`, whose low 32 bits are `DROP`, or `STOLEN`,
  `REPEAT` or `STOP`, which the kernel would neither free nor pass on, accepts it
  too and logs `invalid verdict`, which no other case logs; `DROP` drops it;
  `QUEUE` hands it to queue 0, which drops it when nothing listens there, and the
  case skips when something does; a mark returned beside the verdict is stored in
  the packet, which a later hook on that mark then drops; and a mark that is not a
  number, or one past 32 bits whose low bits are that mark, leaves the packet's own
  mark, which a later hook on it reads back, and logs `invalid mark`. Each case
  reads back the line its callback printed, so a packet that went through is an
  answer and not a hook that never ran.
- **register**: what `netfilter.register()` refuses in the table it is given,
  before any hook is registered, each with an error naming the field: a `hook`
  that is missing, as a misspelled one is, or holds a string, a `mark` or a
  `mask` that holds a string, a numeric one included, or a boolean, a `pf`,
  `hooknum` or `priority` that is missing or holds a string, any of the five
  numbers past its type, by a value whose low bits a truncating build would
  register, and a `mark` with a bit outside its `mask`, which no packet could
  match; a family netfilter keeps no hook table for is refused naming `pf`, and a
  hook past its family's table, the kernel's WARN in `nf_hook_entry_head`,
  naming `hooknum`, or `pf` for ARP and BRIDGE where the kernel's configuration
  leaves out that family's table, and either field where no configuration can be
  read; a `mark` at the top of its range, a `mask` at either end of its range and
  a `priority` at either end of an `int` are accepted.
- **mark**: which packets a hook's mark and mask let reach its callback, and
  which bits a mark it returns sets. `LOCAL_OUT` hooks, one registered without a
  mark and one with a mark of 0, and two pings to a loopback address, one marked
  and one not: the hook without a mark runs for both, and the hook with 0 runs
  for the unmarked one and not for the marked one, since a mark given selects by
  equality, 0 included. The marked ping holds a value in each of two fields of
  the mark: a hook registered on one field's value under that field's mask runs
  for it, whatever the other field holds, and not for the unmarked one, whose
  field differs; one with that mask and no mark runs for both; and a mark a
  later hook returns under the other field's mask sets that field alone: the
  packet keeps its own bits outside the mask, and the returned ones outside it
  are dropped.
- **stop**: a hook's `stop` takes its callback off, its `__close` is that stop,
  and a stopped hook lets its packets through without a word in the kernel log.
  Five `LOCAL_OUT` hooks, each on its own mark: one stopped twice while the
  body loads, one stopped while the body loads and registered again, its first
  handle then stopped a second time, one held by a to-be-closed variable whose
  metatable holds one function under both names, one kept, and one whose
  callback stops its own hook on its first packet, from softirq. Every marked
  ping goes through; the kept hook, the one registered again, once, and the
  first packet of the self-stopping one are reported, the rest are not, and no
  line of `luanetfilter`'s reaches the log, though the hooks stay registered
  until the runtime closes and each packet still reaches the binding. The cases
  run on a plain runtime and on a percpu set, whose runtimes share each hook,
  stop each their own callback and register a stopped one again in their own
  runtime, with every ping sent from CPU 0 but one more to the self-stopping
  hook from the last CPU, which the plain runtime does not report and the
  percpu set reports from that CPU's runtime, whose callback still runs. Needs
  `taskset`.
- **release**: releasing a hook returns only once every callback in progress has,
  since such a callback reads the hook the release frees. A hook of another
  runtime stays 200 ms with each marked ping of the last CPU, and as it takes one,
  CPU 0 releases a hook no packet reaches, on ARP's `FORWARD`: the stop of a
  runtime, the stop of a percpu set, and the unwinding of a script that raises
  after it registered the hook, plain and percpu, must each find that callback
  gone from its packet as they return. Then a `LOCAL_OUT` hook whose callback
  stays 500 us with a packet and returns a mark under a mask is created and
  stopped in a loop, as a runtime and as a percpu set, under pings from every
  online CPU: each ping gets through, and leaves with the mark it was sent with or
  the callback's bits under the mask. That race is not forced, and only a kernel
  with KASAN shows for certain a read of a freed hook in it. Skips where the
  loaded `luanetfilter` does not call `synchronize_net`, on one CPU, and without
  `CONFIG_NETFILTER_FAMILY_ARP`. Needs `taskset`.
- **synchronize**: `rcu.synchronize()` returns only once every packet whose walk of
  the hooks began before it has left that walk. A `LOCAL_OUT` hook of a percpu set
  reads a flag as its callback starts, stays 10 ms and counts, as it ends, the
  packets whose flag it read set, under pings from every online CPU. A process
  runtime sets the flag until a callback of each of those CPUs has counted one
  and one that read it set is in progress, clears it, waits and reads the counts,
  which must not grow afterwards in any of 20 rounds; the same rounds without the
  wait must see them grow. Skips on one CPU. Needs `taskset`.

### netlink

Tests for netlink: the `AF_NETLINK` address family in `socket`, and the
higher-level `netlink.*` modules built on top of it.

- **rtnl**: `netlink.channel.new` and a channel's `stop` from a netdevice
  callback are refused, probed from the replay of a `notifier.netdevice`
  registration: registering or unregistering the family takes a lock a request
  holds while its handler may wait on the RTNL that task holds. Once the
  registration returned, a channel is accepted, the one whose stop was refused
  still multicasts, and its stop is accepted. A build without the refusal hangs
  only if such a request is in flight, which the test cannot rule out, so it
  skips unless the loaded `luanetlink` is the installed one.
- **stop**: a channel's `stop` unregisters its family while the script body
  loads, its `__close` is that stop, and the stop is refused once an
  interrupt-context runtime is armed. A softirq runtime the runner keeps
  creates three channels: one stopped twice, whose `multicast` and `unicast`
  then raise, one held by a to-be-closed variable whose metatable holds one
  function under both names, and one kept, whose stop from a resume past the
  body is refused with "not allowed once the runtime is armed", since
  unregistering sleeps. `genl ctrl` resolves the kept family alone, until its
  runtime stops. The same script resumed past its body stops the kept channel
  in a process runtime (skips without `genl`).

- **socket**: opens an `AF_NETLINK` socket; a bind/`getsockname` round-trip
  exercises the address translation, and an `RTM_GETLINK` dump exercises send
  (which attaches the kernel destination) and receive.
- **message**: builds a message with attributes and parses it back, asserting
  the round-trip preserves the type and attribute values; and the edges:
  malformed wire data parses to nothing, empty attribute sets round-trip
  empty, and a non-u32 number value raises; and that a parse given no position
  starts at the body's first byte. An attribute body cut inside its last
  attribute's header or payload, or whose last `nla_len` is shorter than the
  header or runs past the body, parses to the attribute before it alone and
  never raises, from the first byte and from a position past it. A whole message
  followed by one whose `nlmsg_len` is shorter than the header parses to the
  first alone and never raises.
- **session**: over a fake socket, `dump()` terminates (does not hang) on an
  empty read; `talk()` drains the reply up to the kernel acknowledgment,
  keeping a data reply and passing a zero error code; `talk()` raises the
  bare symbolic error name on a kernel error reply; and the flags come last and
  optional: `request()` without them sends `NLM_F_REQUEST` alone, and `talk()`
  sends the ones it is given beside `NLM_F_ACK`; `netlink.genl`'s `talk()`
  sends its command in the generic netlink header and the flags it is given;
  and `netlink.nl80211.wiphy`'s `list()`, fed wiphys 1 and 0, lists them in
  index order.
- **genl_family**: `genl.family("nlctrl")` resolves the generic netlink
  controller family to `GENL_ID_CTRL`; then on the same instance a `GETFAMILY`
  `talk()` round-trip (regression for the orphaned-ACK desync), a `GETFAMILY`
  `dump()` that lists every family (with `nlctrl` among them),
  `linux.genl.ctrl.attr` holding the controller's attributes and none of the
  nested `CTRL_ATTR_OP_`, `MCAST_GRP_` and `POLICY_` ones, and an unknown
  family raising.
- **umbrella**: `require("netlink")` carries `rt`, `genl` and `nl80211`
  without loading `luanetlink`: a runtime that requires `netlink.channel` raises
  the module's refcnt by one until its stop, and one that requires `netlink`
  alone leaves it where it was while it runs.
- **link_list**: `rt.link():list()` lists interfaces; asserts loopback (`lo`,
  ifindex 1) is present with a non-zero MTU and the `type` `ARPHRD_LOOPBACK`.
- **link_updown**: `rt.link():set()` brings a down dummy interface up and
  asserts `IFF_UP` appears in its dump flags, then brings it down and asserts
  the flag is cleared.
- **link_netns**: the pid a session takes (`socket.new`'s fourth argument):
  `rt.link()` without one lists the initial namespace, `lo` and not the dummy
  device the test put in a namespace of its own; `rt.link(pid)` with the pid of
  a process kept there lists that dummy; the pid of a reaped process answers
  `nil` and `ESRCH`, from `socket.new`, `rt.link` and `nl80211.interface`, a
  pid out of range raises, and so does a protocol past `MAX_LINKS`
  in that namespace. The script then kills the process, the last task in a
  namespace whose name the test already deleted, and lists the dummy again
  through the session it holds: the socket keeps its namespace alive. Once the
  script has closed its sockets, the one the kernel refused having kept no
  reference, the namespace goes, and with it the veth pair the test gave it,
  whose end in the initial namespace disappears (skips without `nsenter`,
  network namespaces, the dummy driver or veth, and from a pid namespace other
  than the initial one, whose pids are not the ones `socket.new` and
  `signal.kill` read). On a kernel where `socket.new` refuses a task's
  namespace with `EOPNOTSUPP`, the script says so and the five namespace cases
  skip on that message.
- **addr_list**: `rt.addr():list()` lists addresses; asserts `127.0.0.1` is
  present on loopback with `prefixlen == 8` and no `peer`. On a dummy
  interface, `192.0.2.1 peer 192.0.2.2` and `2001:db8::1 peer 2001:db8::2`
  report the local address as `address` and the other end as `peer`;
  `192.0.2.3 peer 0.0.0.0`, which the kernel dumps without `IFA_ADDRESS`, and
  `2001:db8::3/64`, which it dumps without `IFA_LOCAL`, report their address
  without a `peer` (skips without the dummy driver or IPv6).
- **route_list**: `rt.route():list()` returns at least one route with its
  `family`, `scope` and `type` fields populated.
- **route_adddel**: `rt.route():add()` creates a dummy `192.0.2.0/24` route via
  `lo` in an isolated table whose id is > 255 (exercising the `RTA_TABLE`
  attribute path), confirms it in a dump, asserts a duplicate add raises
  (`NLM_F_EXCL`), then `del()` removes it; the same prefix added with `type`
  `RTN_BLACKHOLE` lists that type (skips where the kernel keeps no IPv4 FIB
  rules, and so no table but local and main).
- **rule_adddel**: `rt.rule():add()` creates a FIB rule directing lookups to an
  isolated table whose id is > 255 (exercising the `FRA_TABLE` attribute),
  confirms it in a dump, asserts a duplicate add raises (`NLM_F_EXCL`), then
  `del()` removes it; a second add/del round uses a table id that fits the u8
  header field, exercising the header-side id path (no `FRA_TABLE`); it skips
  where the kernel keeps no IPv4 FIB rules.
- **list_family**: `list{family = ...}` on `rt.addr`, `rt.route` and `rt.rule`
  lists, given `AF_INET` or `AF_INET6`, at least one record and only records
  of that family, where a dump without a family carries both (skips where `lo`
  holds no `::1` and where the kernel keeps no FIB rules of a family).
- **channel**: a softirq runtime registers a generic netlink family, unicasts
  to an absent port id (which returns `false`), and installs a `PRE_ROUTING`
  netfilter hook that, on received traffic (NET_RX softirq), both multicasts to
  the group and unicasts to a fixed port id; a userspace subscriber bound to
  that port id and joined to the group receives both, proving kernel-to-
  userspace multicast and unicast delivery from softirq; on its first packet the
  hook calls `netlink.channel.new`, which must raise there, and the same script run
  percpu or in a hardirq runtime is refused at load (skips without
  `gcc`/`genl`). The script's body
  refuses as out of bounds a port id past 32 bits or negative and a command past
  8 bits or negative, by values whose low bits a truncating build would send
  to, and takes both at the top of their range; a family name with a NUL, inside
  it or at its start, is refused with `contains zeros` and leaves no family under
  the part before the NUL, and one of `GENL_NAMSIZ` bytes is refused for its
  length; it refuses a unicast to port id
  0 and a family named with the empty string, with `GENL_NAMSIZ` bytes or with
  the name it registered (`EEXIST`), and registers the longest name. Once the
  script stops, `genl` finds neither family. Three calls meet two of `new`'s
  refusals, and the case asserts that the earlier one answers: a percpu hardirq
  run raises the percpu one, and a call from a hardirq runtime or a percpu
  softirq set resumed past its body the armed one.
- **nl80211**: loads `mac80211_hwsim` (simulated wifi), then
  `netlink.nl80211.interface` lists the simulated `wlan` interfaces over the
  nl80211 generic netlink family
  (asserting one is present, in `STATION` mode and with its fields decoded),
  lists them given an options table too, of which an interface reads nothing,
  and asserts both simulated wiphys come out of `netlink.nl80211.wiphy`'s
  fragmented `GET_WIPHY` dump (skips without `mac80211_hwsim`).
- **nl80211_iface**: `netlink.nl80211.interface():add()` creates an AP interface
  on the first simulated wiphy, asserts it returns the new `ifindex` and the
  interface shows up as an AP in a dump, asserts a second add of the same
  interface raises, then `del()` removes it (skips without `mac80211_hwsim`).
- **nl80211_ap**: creates an AP interface on the first simulated wiphy, brings
  it up (`rt.link():set`), then `netlink.nl80211.ap():start()` begins beaconing
  with a minimal open-AP beacon on channel 1, asserts a second start raises,
  and `stop()` ends it — the whole AP bring-up staying in the kernel (skips
  without `mac80211_hwsim`).
- **nl80211_station**: over a beaconing AP, `netlink.nl80211.station():add()`
  adds a station and asserts it appears in `list()`, a duplicate add raises,
  `set{authorized = true}` is accepted (the `STA_FLAGS2` path), and `del()`
  removes it (skips without `mac80211_hwsim`).

The three tests that create the AP interface move the simulated wiphy into a
network namespace of their own, and every session of their scripts takes the
pid of the process kept there, so no process of the initial namespace, a
network manager's included, acts on the interface under the test; the wiphy
comes back when the namespace goes (they skip without `iw` or `nsenter`, and
from a pid namespace other than the initial one, whose pids are not the ones
`socket.new` reads).

### notifier

- **context_mismatch**: calling a hardirq-class constructor (e.g.
  `notifier.keyboard`) from a process runtime must error with "runtime
  context mismatch: notifier needs hardirq" without oopsing during `__gc`
  (skips without a `/sys/class/tty/tty0`, which only `CONFIG_VT` creates).

- **init_dispatch**: `notifier.netdevice(cb)` at script init must handle
  the synchronous `NETDEV_REGISTER` replay `register_netdevice_notifier`
  performs for the devices the namespace already has.

- **netns_scope**: `notifier.netdevice` reports the devices of every network
  namespace, each with the inode number of its namespace, which `linux.netns()`
  gives for the initial one and `linux.netns(pid)` for a task's: pid 1's is the
  initial namespace's, the pid of the process kept in a second namespace gives
  that one's, a reaped pid and a zombie, which has left its namespaces though
  it keeps its pid, answer `nil` and `ESRCH`, and pid 0, one past
  `PID_MAX_LIMIT` and one that would truncate to the holder's are out of bounds.
  The script runs from a CLI in a pid namespace of its own, which holds none of
  those pids, so the second namespace's number proves the pid is read in the initial
  pid namespace, as `task:pid()` returns it. With that namespace holding a
  homonym of every device, `lo` is replayed once per namespace with its own
  number, a dummy device created and deleted on both sides is reported on
  register and on unregister with the number of its side, and one moved across
  is unregistered with the number of the namespace it leaves and registered
  with the number of the one it joins (skips without `nsenter` or pid
  namespaces, and from a pid namespace other than the initial one).

- **replay**: a flag the script clears once `notifier.netdevice` returns
  tells the events `register_netdevice_notifier` delivers itself for the
  devices the namespace already has from the live ones: a dummy device brought
  up before the script runs is replayed as a `REGISTER` and an `UP`, both under
  the flag; one created, brought up and deleted afterwards is reported live,
  none under it; and none is flagged once the registration has returned. A
  callback that returns `notify.BAD` for a replayed `REGISTER` fails the
  registration, which raises `EPERM`, the errno `notifier_to_errno` makes of it.

- **inside**: `notifier.netdevice` registers only from a softirq runtime's body
  outside a netdevice callback. A process runtime is refused with `runtime
  context mismatch: notifier needs softirq`; a registration from inside a
  callback is refused, in both the contexts the callback runs in: the replay the
  registration delivers on its own task, and a live event on another task. A
  coroutine resumed from the callback is refused too, since the refusal keys on
  the task that holds RTNL and not on a Lua state, and so is `linux.schedule`
  from the replay, which `lunatik_checkarmed` refuses under RTNL though the body
  has not armed the runtime; a registration made once the
  callback has returned, or raised, is accepted, and `notifier:stop()` from
  inside the callback is accepted and ends delivery. A tree without the guard
  wedges the host rather than failing the test, so it never runs against one:
  the discrimination is the message it asserts; it skips unless the loaded
  `luanotifier` lists `luanotifier_netdevice_call`, which sets the task, in
  `/proc/kallsyms`. Stopping the script leaves `luanotifier`'s use count as it
  was.

- **code**: a netdevice callback's return reaches the chain only when it is a
  `linux.notify` code. A number past the codes, 5000, which `notifier_to_errno`
  would turn into an errno past `MAX_ERRNO`, `notify.BAD` spelled as a string,
  one past `notify.BAD` and -1 each let a dummy device register and log
  `invalid notify code`, and `notify.BAD` still vetoes one.

- **chain_continues**: a netdevice block whose runtime is being torn down
  returns `notify.DONE`, not the `-ENXIO` of `lunatik_run`, whose
  `NOTIFY_STOP_MASK` bit stopped the chain: a device created while one
  runtime holds its teardown reaches the block a second runtime registered
  after it.

- **vt**: `notifier.vt` from a `hardirq` runtime hands its callback a
  character written to `/dev/tty1` twice, as a `linux.vt.event` `PREWRITE` and as a
  `WRITE`, each with the character and console 0, inside the write, and the
  `UPDATE` that ends the write with no character. Opening `/dev/tty63` and
  `deallocvt` reach it as an `ALLOCATE` and a `DEALLOCATE` of console 62, each
  with no character: the kernel leaves it uninitialized for those two, 0 on a
  kernel that zeroes its stack, so the case asserts nil (skips without a
  `/dev/tty1`, which only `CONFIG_VT` registers, and the allocation cases
  without `deallocvt` or with `/dev/tty63` held by the host).

- **unsupported**: on a kernel without `CONFIG_VT`, `notifier.keyboard` and
  `notifier.vt` raise `EOPNOTSUPP` from a `hardirq` runtime (runs only without
  a `/sys/class/tty/tty0`, which only `CONFIG_VT` creates).

### probe

- **aggregate**: a target another kprobe already holds is aggregated by the
  kernel, and every handler attached to that address runs on a hit. One plain
  hardirq runtime registers two probes on the `personality` syscall and the test
  calls it once, between two calls of another task that the handlers, reading the
  task's `comm`, do not count: the second `probe.new` succeeds, both handlers
  print once, the kprobe list grows by two lines over one more address, since an
  aggregate lists each member separately, and the stop gives all of it back. The
  target is the same address twice, not two names the kernel resolves to one,
  which is arm64-specific and needs an unimplemented syscall.

- **argument**: the `probe.regs` a handler receives: on a probe on `vfs_read`,
  `regs:argument` reads the byte count the caller asked for and raises on a
  negative index, `regs:dump` prints the registers with the reader's task line,
  both methods refuse a `data` object, an `rcu.table` refuses the object, the
  next hit receives the same object and takes the handler out of the table, and
  a finalizer at the stop, which runs outside any handler and after hits that
  found none, finds both methods raising `closed object`, read through
  `argument(-1)`, which checks the object before the index and so reads no
  register, before `dump` is called.

- **armed**: `probe.new`, `stop`, `enable` and `disable` all reach a kprobe
  call that sleeps, so each is allowed while the script loads, in process
  context, and refused from a handler, where the runtime is in hardirq: the
  script registers, disables, enables and stops a probe on the way in, then
  probes `vfs_read` and calls all four from its own handler. Do not run it
  against a build without the guard, which would reach `synchronize_rcu` with
  interrupts off.

- **dropreason**: the kprobe target the kernel's drop path offers and the
  argument its reason arrives in, which moved together at v6.11, where
  `kfree_skb_reason` became a static inline over `sk_skb_reason_drop`: the
  script probes whichever symbol `linux.lookup` finds, and the shell checks
  that name against `/proc/kallsyms` and that the handler counts the
  `NO_SOCKET` drops of a batch of datagrams sent to a closed UDP port, which
  a handler reading the wrong argument counts none of; a failure gives the
  count the handler reached. Skipped without
  `CONFIG_KPROBES` or `CONFIG_HAVE_FUNCTION_ARG_ACCESS_API`, on a kernel that
  carries neither symbol, and when something holds the port.

- **handlers**: which handler a hit runs, over the four handlers tables
  `probe.new` takes: only `pre`, only `post`, both, and neither. Each script
  probes the `personality` syscall, which the test calls once, between two calls
  of another task that the handlers, reading the task's `comm`, do not count, so
  the handler the table defines runs once and the one it does not never runs;
  the empty table has nothing to print, so what it asserts is that `probe.new`
  still succeeds, and each of those rows checks the kprobe it armed on load and
  gave back on stop. This is the only test that registers a `post` handler.
  Two further rows cover what `probe.new`
  reads from that table: of a `pre` and a `post` added to it after `probe.new`,
  the `pre` fires and the `post` does not, and a percpu script whose runtimes
  disagree about one is refused, leaving no kprobe armed. Two more cover the
  probe's state: one disabled on load stays registered and runs nothing, and
  one disabled and enabled again runs its `pre` once. A last row asks
  `probe.new` for a `pre` and a `post` that are a number, a string and a
  table, each refused with `function expected` and the field's name.

- **kprobe_concurrent**: registers kprobes on every syscall, each handler
  counting into an `rcu.table` and a `data` buffer, and runs one forking
  load generator per CPU; `lunatik stop` must complete within 30 s with no
  kernel errors under concurrent handler firings.

- **percpu_probe**: the runtimes of a percpu script share one kprobe on
  the `personality` syscall: a pinned call of the test's, made between two of
  another task that the handlers, reading the task's `comm`, do not count, is
  handled exactly once, by the runtime of the CPU it ran on, with the address
  the script gave, and no runtime is reached through a kprobe it did not
  register;
  the set arms that one kprobe however many runtimes it has, and unregisters
  it when it stops; a call pinned to the CPU whose runtime is published last
  is dropped while the runtimes are still being created, and counted once they
  are up; the same script run as a plain runtime drops a call that reaches its
  kprobe before the script body returned, the path where readiness is the only
  thing between arming and the handler;
  one set holds a kprobe per target, and a second probe on the same
  symbol in one runtime is refused, leaving no kprobe armed; `stop`, `enable`
  and `disable` are refused in a percpu runtime, where the object owns the
  kprobe; a probe from a handler, after the script loaded, is refused; the same
  script probes as a plain hardirq runtime, arming its own kprobe and
  unregistering it when it stops; a plain runtime stops its own probe, twice
  with no effect, is refused an `enable` and a `disable` afterwards, and refuses
  a probe on a symbol the kernel does not have with `ENOENT`;
  and a set whose last runtime errors releases the kprobe the earlier ones
  shared, leaving no kprobe armed, no script registered and no use-count on the
  probe module.

- **raise**: a hit looks its handler up, pushes the handler's arguments and
  runs it in one protected call. Two probes on the `personality` syscall, which
  the test calls twice, each between two calls of another task, whose hits find no
  handler by the task's `comm`: a `pre` handler that raises on the first hit and
  a `post` handler that raises on the second have each error logged once with
  the handler's name, and the regs the `post` kept on the raising hit, the last
  handler the runtime runs, raise `closed object` in a finalizer at the stop; a
  handlers table whose `__index` raises when the first hit looks up `pre` has
  its error logged once with the handler's name, and the second hit runs the
  handler. A build that looks the handler up outside a protected call raises
  with no handler, a `BUG` in hardirq, so the test skips unless the loaded
  `luaprobe` lists `luaprobe_dohandler` in `/proc/kallsyms`.

### rcu

- **foreach_values**: `rcu.foreach()` iterates booleans, integers, userdata,
  mixed types, and skips nil (deleted) entries.

- **foreach_foreign**: `rcu.foreach()` refuses an object of another class
  instead of walking its private data as a table.

- **index_whole**: an index matches the whole key. On a one-bucket table, a
  prefix of a stored key reads `nil` and an assignment to it adds an entry
  instead of replacing the longer one, the empty key reads `nil` until it is
  set, and two keys alike up to an embedded NUL are told apart.

- **foreach_next**: `rcu.foreach()` walks inside an SRCU read-side critical section,
  so the callback may sleep, and it skips an entry a writer unlinked under it.
  On a one-bucket table, a callback that removes the other entries on its
  first visit is called once, one that replaces them is never handed a value
  they lost, and one that adds an entry is called for the three the table had; a key with an embedded NUL reaches
  the callback whole; an error the callback raises is `rcu.foreach()`'s, with no
  visit after it; one that returns false and true in turn is called for all
  three; and a table nothing but the call holds stays through a
  collection the callback forces, which it checks through a weak reference,
  and is visited whole.
- **foreach_grace**: the callback removes the other entries and sleeps past a
  grace period on its first visit, and the walk ends with that visit; skipped
  unless the loaded `luarcu` carries `luarcu_freeentry`, the SRCU callback,
  since without it the walk resumes from an entry freed under it.
- **bounds**: `rcu.table()` defaults to a usable table, accepts the bucket
  counts it serves, and refuses zero (`roundup_pow_of_two()` is undefined
  there), a negative, and the counts whose byte size wraps; a count it can
  size but no allocator serves is a memory error with no kernel warning
  behind it. A key under `LUARCU_MAXKEY` bytes is stored and one at it is
  out of bounds where it arrives, not a memory error.

- **cycle**: storing an `rcu.table` raises `ELOOP` when it is the table it is
  stored in or holds that table, directly, through others or as
  `lunatik._ENV`, and the refused store leaves the table as it was; a table
  that reaches others but not that one is stored. An entry overwritten with a
  table, or whose table is replaced, deleted or overwritten with an integer,
  counts what it holds after the store. The walk takes `LUARCU_MAXWALK` tables
  that hold tables and refuses one more; a table that holds none is not
  counted, and one held under several keys is counted once.

- **synchronize**: `rcu.synchronize()` returns nothing in a process runtime, from
  the script's body and from the callback of `rcu.foreach()`, and raises
  `runtime context mismatch: rcu.synchronize needs process` in a softirq and in a
  hardirq runtime, whose script body makes the call. That the wait waits is the
  netfilter suite's **synchronize**.

- **cycle_release**: two tables a refused store kept apart are released once
  their handles go, which a kprobe on `luarcu_release` counts, and a build that
  accepts the store releases neither. From a kprobe on the `personality`
  syscall in a hardirq runtime, the store that closes the cycle is refused, the
  one after the edge is deleted is taken, and deleting the entry that held a
  table's last reference releases it on a kernel worker once the handler
  returns.

- **foreach_sync**: `rcu.foreach()` walks a table while another kthread reads it
  by index. The walking thread is the one that changes the table: it stores an entry on
  every turn and removes the old ones from the walk's callback. An error raised in
  either thread, a kernel warning or an oops fails the case. A walk against a writer
  on another kthread is **object_grace**'s.

- **newobject_oom**: a failed private allocation in `lunatik_newobject()`
  surfaces as a graceful error without the `__gc` finalizer running on
  uninitialized memory. The failure is forced on the `GFP_ATOMIC` path,
  where a bucket count past `KMALLOC_MAX_SIZE` cannot be served by
  construction.
- **bigtable_free**: a large `rcu.table()` whose private exceeds `KMALLOC_MAX`
  is backed by `vmalloc`; releasing it must free with `kvfree`, not `kfree`,
  so the teardown leaves the kernel alive.

- **entry_release**: the value an entry drops is released after the table's
  spinlock, on the writing task. Two children, each holding `byteorder`, are
  stored as the only reference their entries hold; removing one entry and
  replacing the other closes each child there, and the module's use count is
  back when the body returns. A kprobe on `lunatik_releaseobject` says where
  each close ran: a hit taken with bottom halves off carries `b` in its flags,
  `D` where the handler also masks interrupts, so a build that puts under the
  lock fails the read on any kernel, with or without
  `CONFIG_DEBUG_ATOMIC_SLEEP`; the children hold nothing that sleeps on close,
  so that build fails the test and not the host.

- **object_grace**: a reader takes its reference on an entry's object under
  `rcu_read_lock` alone, and a writer replacing the entry puts the object's
  last reference at once: the object's memory outlives the grace period and
  the reader takes the reference unless the count is zero, reading the entry
  as gone. A reader thread reads one key, by index and through `rcu.foreach`, and
  touches the object each hands it, while a writer thread replaces that key's
  `data` object on every iteration, for a few seconds; every read is a usable
  object or nil, the reader saw the entry replaced while it read, and `dmesg`
  carries no refcount warning or oops. A stress, not a forced window; skips
  unless the loaded core carries `lunatik_trygetobject`.

- **foreach_overflow**: `rcu.foreach()` takes its reference on an entry's
  object inside the handle's protected call, so a call that overflows the
  200-slot Lua stack before the callback is reached leaves none held. One
  `data` object in a one-bucket table is walked from a function carrying a
  swept count of stack slots, from zero to past where the call itself
  overflows, so the walk's own entry fits while the handle's does not at some
  counts; a kprobe on `luadata_release` counts a release for every object,
  since the script keeps no handle on it, and kprobes on `luarcu_lforeach`
  and `luarcu_foreach_handle` show a walk entered whose handle never ran, the
  window where a build that takes the reference before the pcall leaves it
  held and pins `luadata`. A chunk runs the script, since `lunatik run` walks
  the runner's table first and the kprobes would count that walk.

- **srcu_init**: a write's first free allocates nothing for SRCU. `luarcu` hands
  each entry a write replaces or removes to `call_srcu`, which an scx callback
  makes under its CPU's runqueue lock, and a `srcu_struct` initialised there
  allocates its node tree with `GFP_ATOMIC`, whose kswapd wakeup takes a
  runqueue lock, where the kernel sizes the tree at init (128 CPUs, or
  `srcutree.convert_to_big=1`). The CLI frees an entry before it runs a
  script, so the case unloads the modules and a `kmem:kmalloc` tracepoint, in
  an instance of the test's own filtered to the tasks named `lunatik`, is on
  before `lunatik run` loads them again: every free the CLI's task makes since
  `luarcu` loaded, the runner's and the one the script makes by replacing an
  entry, falls inside the trace, which records the entries' allocations and
  none from SRCU. Skips where `/sys/module/srcutree/parameters/convert_to_big`
  says the kernel sizes a tree only once contended. 7.0 and later defer the
  tree where the caller cannot sleep, so the case cannot fail on them.

### runtime

Regression tests for `lunatik_newruntime` and cross-runtime plumbing.

- **refcnt_leak**: module use-count leak when a script errors after a
  successful `netfilter.register()` call. The fix, under the runtime
  spinlock, nulls `runtime->private`, calls `lua_close(L)` to fire the
  hook finalizer (`nf_unregister_net_hook` + `symbol_put_addr`), and
  then releases the runtime. The percpu case errors on the last runtime, so
  the rollback has the hooks of the earlier ones, which the shared registration
  holds, to release; it needs more than one CPU and skips otherwise.

- **resume_shared**: `runtime:resume()` passes shared (monitored) objects
  across runtime boundaries. Push into a shared `fifo`, resume a
  sub-runtime with it, assert the value pops on the other side.

- **resume_results**: `runtime:resume()` returns what the resumed script
  yields, and what it returns: one object, then two in the order they were
  yielded, then the returned one. A yielded value that is not a Lunatik
  object, and a yielded `SINGLE` one, are refused by name and leave the
  runtime suspended and resumable; a number given to `resume()` is refused
  the same way; and a runtime whose body has returned is dead to the next
  `resume()`. The first `resume()` carries two objects the script checks it
  got in order, so the values come back off the resumed stack rather than
  from a slot indexed by the caller's argument count, and one round carries
  more objects than `LUA_MINSTACK`, in both directions.

- **resume_foreign**: `runtime:resume()` refuses an object of another class
  instead of reading its private data as a Lua state.

- **foreign_method**: `device:stop`, `notifier:stop`, `probe:stop`,
  `probe:enable`, `probe:disable` and the `rcu.table` index metamethods refuse
  an object of another class instead of reading its private data as their own,
  and `netlink.channel:stop` refuses one instead of closing it.

- **foreign_checker**: a method of every class a process runtime can construct
  (`data`, `fifo`, `completion`, `set`, `crypto.shash`, `crypto.skcipher`,
  `crypto.aead`, `crypto.rng`, `crypto.sig`, `task`, `thread`, `lunatik.runtime`,
  `fsnotify.watch`), called through the class's metatable, refuses an object
  of another class naming both classes, refuses `nil` and refuses a userdata
  of another library; `rcu.foreach` refuses `nil`; and a method on a closed
  runtime or fifo is refused instead of dereferencing its NULL private;
  this case skips where the kernel serves no algorithm the `crypto.shash`,
  `crypto.skcipher`, `crypto.aead`, `crypto.rng` or `crypto.sig` row allocates,
  `ecdsa-nist-p256` without `CONFIG_CRYPTO_ECDSA` among them, and where the
  kernel's configuration lacks the option of one of those classes,
  `CONFIG_CRYPTO_HASH2`, `CONFIG_CRYPTO_SKCIPHER2`, `CONFIG_CRYPTO_AEAD2`,
  `CONFIG_CRYPTO_RNG2` or `CONFIG_CRYPTO_SIG2`.
  A close of another class, `fifo`'s `close` on a thread, a device and a
  runtime, and the runtime's `stop` on a thread, a device and a fifo, is
  refused, and each object then answers its own methods; a `crypto.shash`
  closes through its `__close`. The close case skips unless the loaded core is
  the installed `lunatik.ko` and that file carries the refusal, since a build
  without it closes the thread under a stop that dereferences NULL, and where
  the kernel serves no `sha256` or its configuration lacks `CONFIG_CRYPTO_HASH2`.

- **resume_percpu**: `percpu:resume()` delivers the objects it is given to
  every runtime of a process set and of a softirq one, each marking its own
  CPU id in the shared `rcu.table`s it receives, and two of them are marked in
  the order they were passed; what a runtime yields is dropped, and the next
  `resume()` carries the runtimes past their yield; a hardirq set, whose
  runtimes resume under `spin_lock_irqsave`, receives what it is given and
  raises when it is given nothing; the error a runtime raises comes back naming
  it and leaves that runtime dead, so the next `resume()` fails on it again,
  while a value that cannot cross is refused without consuming the yield; and
  it refuses a stopped object, whose runtimes have no state left, and an object
  of another class.

- **resume_mailbox**: `completion` objects pass through `runtime:resume()`
  to enable the mailbox pattern. Sub-runtime sends via `fifo` +
  `completion`; main runtime receives.

- **rcu_shared**: `rcu.table()` is clonable into `lunatik._ENV` and
  retrievable from another runtime.

- **opt_guards**: `lunatik_opt_t` guards reject `SINGLE` objects in
  `resume()` / `_ENV[key] = obj` and accept `MONITOR`/`NONE`; the runtime
  that refused the `SINGLE` object is the one that then takes the others.

- **opt_skb_single**: `skb`, `skb:data()` and `skb:copy():data()` are
  `SINGLE`, cannot be stored in `_ENV`; exercised through a `LOCAL_OUT`
  netfilter hook on loopback.

- **require_cloneobject**: an object resumed into a runtime that never
  called `require()` for its module arrives with its class metatables,
  which `lunatik_cloneobject` creates there from the class's methods
  without opening the library or adding a `package.loaded` entry: `data`,
  `crypto.shash` and `crypto.skcipher` into a softirq runtime, where the clone
  must not sleep, and `set`, the crypto classes and the `bpf` maps into a
  process one. The `bpf` case skips where bpftool cannot pin a map, and
  the first where the kernel serves no `sha256`, `cbc(aes)`, `gcm(aes)`,
  `stdrng` or `lz4`, or where the kernel's configuration lacks the option of
  one of the crypto classes, `CONFIG_CRYPTO_HASH2`, `CONFIG_CRYPTO_SKCIPHER2`,
  `CONFIG_CRYPTO_AEAD2`, `CONFIG_CRYPTO_RNG2` or `CONFIG_CRYPTO_ACOMP2`.

- **require_reopen**: a library opened in a state that already has its
  classes (the `_ENV` object's clone creates the `rcu.table` metatables,
  the script's `require("rcu")` opens `luarcu` afterwards) keeps the
  metatables the clone created, and `package.loaded` has no `rcu.table`.

- **module_owner**: an object holds the module of its class from its creation
  to its release, and a state that a clone creates the class's metatables in
  holds it until it closes. A set left in `lunatik._ENV` by a runtime that
  required `set` and stopped keeps `luaset`'s refcnt one above where it was; a
  runtime that never required `set` takes it out twice, clears the entry and
  collects, and keeps the refcnt one above while it runs, for the metatables
  the first clone created there and the second found; once it stops, the
  refcnt is back. The test reads the refcnt and removes no module, since a
  build without the references would run the set's release in a removed module.

- **percpu**: `run --percpu <script>` registers one object holding a
  runtime per possible CPU id, and runs the script once per runtime,
  each seeing its own id via `lunatik.cpu()`, which a plain runtime
  sees as `nil`; the script is listed once, by name; `stop` drops every
  runtime and lets it run again; `spawn`, which takes a context where
  `run` takes its options, refuses a table asking for percpu without
  creating any runtime; and a script that fails on one runtime rolls
  back the ones already created before the run returns.

- **percpu_object**: `lunatik.percpu()` runs the script once per possible
  CPU id, each runtime stamping its own id; `stop` closes every runtime
  and the object can be created again; and `stop` refuses an object of
  another class, a runtime, naming `lunatik.percpu` and `lunatik.runtime`.

- **percpu_refuse**: a registration a percpu runtime cannot own fails
  at load, naming percpu, with a clean rollback, and the same script
  runs as a plain runtime: `device.new`, whose registration is global.

- **spawn_refuse**: a spawn whose thread cannot start leaves nothing
  registered. A runtime created for `softirq` or `hardirq` is refused by
  `thread.run`, which cannot start a thread on an IRQ runtime, and `lunatik
  list` must be empty afterwards; the same script spawns and stops as a
  process runtime.

- **run_context**: `runner.run` gives the runtime the context its second
  argument names, spelled as a string or as the `context` field of a table. A
  script that creates a socket is refused in a `softirq` runtime, leaving
  nothing registered, and runs in a `process` one, in either spelling.

- **hardirq**: a hardirq runtime is created by each route to one, the CLI's
  `run -c hardirq`, `lunatik.runtime` and `lunatik.percpu`, and its script's
  body runs; on a kernel built with `CONFIG_PREEMPT_RT`, which `uname -v`
  names, each is refused with `hardirq runtime not allowed on PREEMPT_RT, where
  a spinlock sleeps` before the body runs, leaving nothing registered, and the
  CLI exits 1 with that message after `lunatik:`.

- **spawn_suffix**: a script spawned with its `.lua` suffix registers its
  thread under the trimmed name `runner.stop` looks up, so the stop reaches
  the thread before it closes the runtime, whose lock the body holds while
  it runs.

- **spawn_name**: a spawned script whose name carries an underscore names its
  thread after the last two components of its path, `runtime/my_body` for
  `tests/runtime/my_body`, and not after the text past the underscore; so does
  one whose name and directory carry a hyphen and a period, `my-dir.d/a-b.c`
  for `tests/runtime/my-dir.d/a-b.c`, which the test makes; a script with no
  directory, here the library `class`, names its thread after its one
  component; a name longer than the 15 characters a task's comm holds,
  `thread/shouldstop`, is cut to `thread/shouldst` there, and
  `/proc/<pid>/comm` shows it whole while the body runs, a case that skips
  outside the initial pid namespace; the checks read each comm through the
  thread `lunatik._ENV.threads` holds.

- **percpu_netfilter**: the runtimes of a percpu script share one
  `LOCAL_IN` hook: with the ping pinned to the last online CPU, each marked
  request is counted exactly once, by the runtime of that CPU; a burst that
  reaches the hook while the runtimes are still being created is accepted
  without being counted, and one whose ping dies or outlasts its bound fails
  the case by ping's exit status, not as a lost packet; one set holds a hook
  per target, a hook without a
  mark and one with a mark of 0 being two, as are two on one mark under
  different masks, and a second registration of the same one in a runtime is
  refused; a registration from a
  callback, after load, is refused, in a percpu script and in a plain softirq
  runtime, and so is one from a body a driver resumes; and the same script
  registers as a plain softirq runtime.

- **collected**: a runtime, and a percpu set, whose last handle the collector
  takes closes. Its child requires `byteorder`, which holds the module until
  the child's state closes, so the module's refcnt counts the children open:
  the child run on its own raises it by one until its stop, and a driver that
  creates a runtime and a percpu set of it, keeps neither handle and collects
  leaves it where it was when its body returns.

- **closing**: a finalizer that runs as its runtime closes registers nothing,
  and what it creates or reads is released by the end of the close. A sentinel
  that registers a netfilter hook in a softirq runtime, an fsnotify watch or a
  kernel thread in a process one as `lunatik stop` closes it gets "not allowed
  while the runtime closes", and so does the thread when the collector closes
  its runtime through its last reference. Without the refusal the hook or the
  watch outlives the runtime into its module's unload, so those cases skip
  unless the loaded module is the installed one and that file carries the
  message. A `completion:wait`, which registers nothing, answers from a
  sentinel as `lunatik stop` closes a process runtime and as the collector
  closes one through its last reference, and raises "runtime context mismatch:
  completion needs process" as a softirq or a hardirq one stops. Lua arms no
  `__gc` on what the finalizers `lua_close` runs create,
  so the state holds the reference such a `__gc` would drop until every
  finalizer has run: a child counts itself open and closed in `lunatik._ENV`,
  a runtime whose sentinel reads one from an `rcu.table`, takes one back from
  a `resume`, or creates one as a runtime or a percpu set is stopped, the
  rcu.table case also collected, and every child counted open is counted
  closed once the close returns.

- **deferred**: a runtime whose last reference drops in atomic context closes
  on a kernel worker, where its finalizers may sleep. A child that requires
  `byteorder`, held only by an `rcu.table` entry, is dropped by a softirq
  runtime, then a hardirq one, resumed to remove the entry under its own lock:
  a kprobe on `lunatik_releaseruntime` reads both closes on a kworker with
  bottom halves on, and the module's use count comes back. The children run
  nothing as they close, so a build that closes them under the writer's lock
  fails that read and not the host. Children whose finalizer sleeps in
  `linux.schedule` are then dropped the same way and report a kworker, and two
  children dropped in one resume each wait in their finalizer for the other's
  and neither wait runs out, so a close that sleeps holds no other; those cases
  run only after the first passed, and the test skips unless the loaded core
  carries `lunatik_deferirq`.

- **vfree**: a block the runtimes' allocator took from `vmalloc` and frees
  with interrupts off goes back on a kernel worker. A data and a string a page
  past `KMALLOC_MAX_SIZE`, which `kvmalloc` always takes from `vmalloc`, are
  freed by a hardirq runtime, the string collected and the data resized to a
  byte, which moves it: once resumed by a process runtime, under the hardirq
  runtime's lock, and once from a handler on the personality syscall, which
  frees on the test's own call and not on another task's, told by its `comm`. The
  function tracer, filtered to `vfree`, reads no free on a task with interrupts
  off, a kprobe on `vfree` none inside the handler, which the kernel counts as
  a miss, and `/proc/vmallocinfo` reads every block back. A build that frees
  in place fails those reads on arm64; the test skips unless the loaded core
  exports `lunatik_free`, since a core without it frees in place in the
  handler, where `vfree` may sleep.

- **self_stop**: a runtime cannot be stopped, resumed, threaded or dispatched
  to from under its own lock. A child resumed with its own handle, and a percpu
  set resumed with its own, call `stop()` and `resume()` on it from the resumed
  body, the runtime `thread.run` on itself too, and get "not allowed from the
  runtime itself"; the driver stops both afterwards, off the lock, and is
  accepted. A device's `read` stops, resumes and threads the runtime that made
  it through the runner's registry and gets the same refusals, opens its own
  node through `io.open` and fails, since `lunatik_run` answers `EDEADLK` to a
  dispatch on the task that holds the runtime's lock, and opens the node of a
  device another runtime made and succeeds. Without the checks each case waits on
  the lock its own task holds, so the test skips unless the loaded core is the
  installed one and that file carries the refusal.

- **errobj**: an error object that is not a string reaches the caller and the
  kernel log as "error object is not a string", read without converting it. A
  script that raises a table or a number as it loads is refused by
  `lunatik.runtime` with that message, the number not converted, and a body
  that raises a table when resumed by `resume`; a device `read` that raises
  one fails with `ECANCELED` and logs the message with the
  operation; and a spawned thread body that raises one logs the message.
  Converting such an object allocates, and an allocation that fails outside a
  protected call is a `BUG`; the test sees the message, since that failure
  needs the allocation to fail at the instant of the log.

- **killable**: a wait on a runtime's lock that a script starts ends with
  `EINTR` when its kernel thread is stopped or its task takes a fatal signal.
  A spawned holder keeps its runtime's lock, and that of the first runtime of
  a percpu set whose body sleeps, for ten seconds. A spawned waiter stopped
  from the command line leaves `resume`, `thread.run`, `stop` and the set's
  `resume` and `stop`; a device read that resumes the holder's runtime leaves
  when its reader is killed; and a thread that waits on the lock of the
  devices' runtime is stopped by a read that holds that lock. The test skips
  unless the loaded core carries `lunatik_closekillable`, the symbol only the
  fixed build has, since a build whose waits ignore a stop would wait forever
  on the stop from under the lock; that stop also runs only after the first
  two cases passed, which such a build fails once the holder lets go.

- **close**: a device, a notifier, an fsnotify watch and a probe each offer
  `__close` equal to their `stop`, and a to-be-closed variable holding one
  stops it at the end of its scope. Each handle's metatable holds one function
  under both names; after the scope, a device of the same name is created
  again, which `device_create` refuses while the first holds the name, a watch
  refuses a mark with "closed object", and a notifier takes a second stop. The
  notifier is stopped by a softirq runtime while its body loads, the context
  `notifier.netdevice` requires, and the probe by a hardirq runtime, where its
  stop may sleep, and its kprobe refuses an enable with "closed object".

- **close_irqs**: `lunatik_closeobject`, the `close` and `__close` of every
  class that takes it, refuses a call made with IRQs disabled and closes
  everywhere else, read on a fifo. A softirq runtime resumed past its body,
  with bottom halves off and IRQs on as in a netfilter or XDP hook, closes a
  fifo through `close` and another at the end of the scope of a to-be-closed
  variable, which a refusal keyed on the context rather than on IRQs would
  raise. A hardirq runtime's body, which runs with IRQs on, closes a fifo both
  ways, and the pre handler of a kprobe on the personality syscall, which
  `setarch` makes, sees both raise `not allowed with IRQs disabled` and then
  pushes into the fifo the refusals left open. The fifo's buffer is kmalloc'd,
  so a module without the refusal closes it in the handler and fails the case,
  as does one that refuses after the release (skips without `CONFIG_KPROBES`
  or `setarch`). No case closes in a softirq callback entered with IRQs
  off, the same `lunatik_checkirqs` branch: a softirq runtime runs there only
  from a hook the kernel calls with IRQs off, a hid `raw_event` that a USB host
  controller completes with IRQs off, which a case could drive only as a HID
  gadget on `dummy_hcd`, a driver Ubuntu's kernels do not build, and a hardirq
  runtime, whose `lunatik` module is the stub, cannot resume a softirq one.

- **cstack**: a recursion that crosses C raises "C stack overflow" once it has
  used the kernel stack the core allows past where it entered Lua. The driver's
  body recurses through `pcall`, through `coroutine.wrap`, whose coroutines each
  hold a Lua stack of their own, through an `__index` function and through
  `rcu.foreach`; loads a chunk whose parentheses nest past the budget; recurses
  through an `__index` function that collects garbage with a finalizer at each
  level, where some level's collection runs within a finalizer's frames of the
  budget, and checks that every finalizer ran once it is over; creates a
  runtime whose script creates itself, each a new state
  whose count of C levels starts over; and resumes a child whose body recurses
  through `pcall`. Under `xpcall`, a message handler that recurses through C
  past the budget ends the call with "error in error handling". A spawned
  thread's body, which the core enters through `lunatik_run`, recurses through
  `pcall` and returns. Each reports whether the error it caught is the expected
  one. A build without the budget overflows the kernel stack instead, so the
  test skips unless the loaded core has `lunatik_maxccalls`.

### scx

Regression tests for `luascx`: the attach guards, and the dispatch path
through a struct_ops scheduler whose `enqueue` calls `bpf_luascx_run`.
The unsupported case runs only on a kernel without sched_ext
(`/sys/kernel/sched_ext`); the others skip there, when the module lacks BTF,
or when `bpftool`, `clang` or `taskset` is unavailable.

- **scx unsupported**: on a kernel without sched_ext, `scx.attach()` raises
  `EOPNOTSUPP` and `scx.detach()` returns nothing.

- **scx attach**: `scx.attach()` refuses a sleepable runtime with
  `runtime context mismatch: scx.ctx needs hardirq`.

- **scx defaults**: `linux.scx.dsq.GLOBAL` and `linux.scx.slice.DFL` hold the
  values `linux/sched/ext.h` gives, compared in a script body: they are what a
  nil dispatch queue and a nil slice take, so no pass case tells them from nil.

- **scx runqueue**: a scheduler of its own, whose `select_cpu` dispatches
  nothing so that every wakeup reaches its `enqueue`, runs the callback with
  the runqueue lock held, one step per enqueue. There `print`, `warn` and a
  collection whose finalizer raises write their lines, the last as the VM's
  `Lua warning: error in __gc`, and the callback goes on; `complete` and a
  mailbox's `send` raise `not allowed under the runqueue lock`, the message
  left queued, which the callback records in an `rcu.table` of `_ENV`; the
  dispatch still logs an error the callback raises, a dispatch queue that is
  not a number as `invalid task class` and the enqueue after it detaches as
  `no callback attached`, the last one the scheduler calls the kfunc for. A
  kprobe on `vprintk_emit` reads the level of each of those writes, which must
  be `LOGLEVEL_SCHED`, the level that leaves the console to an irq_work; that
  case skips where the kprobe cannot be placed. A step concatenates strings,
  whose buffer the allocator moves as it grows, records that the result kept
  its bytes, drops them and collects, and a tracing instance of the test's own
  reads where its blocks went back: the function tracer sees no `kvfree` from
  `lunatik_free` nor `krealloc` from `lunatik_alloc` with interrupts off, and
  sees `lunatik_kvfreedeferred`, the finalizer of a block `lunatik_defer` hands
  the core's work, run at least once with interrupts on, after the dispatch,
  and never with them off, while the runtime's stop, off the marker, still
  frees through `kvfree` at once; that case skips before 7.0, where the callback
  frees at once, and where tracefs has no function tracer. The record is read
  once the scheduler is unregistered and its runtime stopped.

- **scx reattach**: a hardirq runtime attaches, re-attaches (replacing the
  callback) and detaches without a Lua error.

- **scx pass**: a struct_ops scheduler whose `enqueue` calls `bpf_luascx_run`
  records in a pinned map what the kfunc returned and left in `cls` for each
  task the suite starts, which the callback tells apart by
  `ctx:task():comm()`. One case per decision the callback can make: nothing
  and a raise return -1 and leave `cls` as it was, a nil dispatch queue or
  slice takes `SCX_DSQ_GLOBAL` or `SCX_SLICE_DFL`, a dispatch queue as a
  string or a slice that is not a number is refused the same way,
  `linux.scx.dsq` `LOCAL`, `GLOBAL` and `LOCAL_ON` ORed with the task's CPU
  reach `cls` with `slice.INF` or a slice of the callback's own, a callback
  that detaches still decides for its task, and the next task finds -1. One
  callback keeps its ctx and task object: once the scheduler is unregistered,
  the runtime is resumed outside its callbacks, where the kept ctx must raise
  `ctx is not set` and the kept task object `closed object`. The
  records are compared with the values `linux/sched/ext.h` gives once the
  scheduler is unregistered and its runtime stopped; the cases skip while
  another sched_ext scheduler is enabled.

- **scx alloc**: during the pass cases' registration the callback, for each
  task no cell names and under its CPU's runqueue lock, writes an `rcu.table`
  entry and builds a table; the `kmem:kmalloc` events of a tracing instance
  of the suite's own show that `luarcu` and the Lua allocator asked there for
  `__GFP_HIGH` without `__GFP_KSWAPD_RECLAIM`, and `luarcu` for
  `__GFP_NOWARN`, so an allocation under memory pressure fails, with no
  warning logged, rather than wake kswapd, whose wakeup takes that lock. A
  second case reads, as the script loads, the events of its body, which
  writes the entry off the lock: there `luarcu` asks for `GFP_ATOMIC` and the
  Lua allocator for `GFP_KERNEL`, both with the flag. Both skip where the pass
  cases do or tracefs has no `kmem:kmalloc` event.

### signal

Covers the `signal` module (`luasignal`): the bounds on a signal number and a
pid, what a valid call does, and where it refuses to run.

- **signal/kill**: with a child sleeping in the background and a pid the shell
  has reaped, `kill(child, 0)` finds the child and answers `true`,
  `kill(reaped, 0)` answers `nil` and `ESRCH`, a pid of 0, one past
  `PID_MAX_LIMIT` and one that would truncate to the child's, and a signal that
  would truncate to `TERM`, raise `out of bounds`, and `kill(child, TERM)`
  answers `true` and signals the child, and the shell then sees the child end
  on `SIGTERM`. The truncation
  cases target the child on every build, so a module without the bound signals
  the child and fails the case, never a stranger. The script runs from a CLI in
  a pid namespace of its own, which holds neither pid, so reaching the child
  proves the pid is read in the initial pid namespace, as `task:pid()` returns
  it (skips without pid namespaces, and from a pid namespace other than the
  initial one).

- **signal/softirq**: a softirq runtime resumed past its body, with bottom
  halves off and IRQs on as in a netfilter or XDP hook, finds pid 1 with
  `kill(1, 0)`, which a refusal keyed on the context rather than on IRQs would
  raise.

- **signal/probe**: a hardirq runtime's body, which runs with IRQs on, finds
  pid 1 with `kill(1, 0)`, and the pre handler of a kprobe on the personality
  syscall, which `setarch` makes, sees the same call raise `not allowed with
  IRQs disabled`. Signal 0 never reaches the target's siglock, so a module
  without the refusal answers in the handler and fails the case rather than
  spinning (skips without `CONFIG_KPROBES` or `setarch`).

- **signal/absent**: `kill(pid_max, TERM)` answers `nil` and `ESRCH`, with
  `pid_max` read from `/proc/sys/kernel/pid_max`: the kernel gives a new task
  only a pid below it, so the signal reaches none (skips where a task created
  before `pid_max` was lowered still holds that pid, and from a pid namespace
  other than the initial one).

### set

- **data**: `set.fromdata` over a `data` the script writes, the members first
  and their offsets and labels where the layout puts them, which answers what
  `set.new` answers over a table of the same members and labels, the empty set
  and a `"single"` data among them. The data is read only from then on, its
  setters and `resize` raising `read only` while `#`, the getters,
  `tostring` and `checksum` keep reading, and stays so when the layout is
  refused. A layout field outside the data and an array past it or at an
  offset not a multiple of 4 each raise `out of bounds`; a member whose offsets
  reach past the data, far past it or end before they start answers as no
  member, read nowhere outside the data; a layout that is not a table raises
  naming it and leaves the data writable, one that lacks a field raises naming
  it; an object other than a data raises `data expected` and a value other than
  a table or an object `invalid object`; and `set.new` refuses a data at its
  first argument. A set whose data no handle of the script holds, once
  collected, answers from a softirq runtime it is passed to.
- **image**: `set.image` over the images `write.lua` writes in userspace, a
  list's and a map's, whose `#`, `has` and `match` answer what `set.new`
  answers over the same members and labels, the label 2^32 - 1 among them,
  and an empty list's and an empty map's, the empty set. `set.image.load`
  raises what `data.load` raises, `EFBIG` one byte under the file and
  `ENOENT`. Copies of a valid file broken at one rule each raise the rule,
  after the path: a magic other than `LSET` or a file shorter than the header,
  not a set image; version 2, unsupported; a flag past bit 0, unknown; a byte
  short, a byte past, a count of 2^32 - 1 and a length past the members, a
  size mismatch; and an offset above the next or past the file, whose member a
  lookup answers as none.
- **set**: `set.new` from a list, sorting unsorted input without reordering the
  table, and binary-search membership (`has`); size (`#`), a duplicate counted
  once; the empty-set and empty-string-member edges; `match` on a list answering
  1 for a member or a key below one. From a map: `match` answering the label of
  the longest member a key ends in at a level, alone (0 on a miss), and not a
  member inside a level; `has` as exact membership; the empty-string member
  reached by a trailing separator; labels across the 32-bit range; and the raises
  (non-string member of a list or a map, label outside [1, 2^32), a list and a
  map in one table).
- **view**: a `LOCAL_OUT` netfilter hook, reached by a ping to the loopback
  address, passes its `skb:data()` to `set.fromdata`, which refuses the view as
  `external memory`.

### skb

- **connmark**: a `LOCAL_OUT` netfilter hook exercises `skb:connmark` (get/set)
  on a tracked UDP flow — the smallest and the largest mark, an overwrite, a read
  given `nil` as given no argument, a value
  negative or past 32 bits, which raises `out of bounds` and leaves the mark, a
  Lua-composed masked set that preserves out-of-mask bits, and a clear —
  cross-checked in the conntrack table with `conntrack -L`; a second `notrack`'d
  flow asserts `connmark` returns nil for read and write without conntrack, and
  still refuses a value past 32 bits. On the tracked flow, `skb:copy()` reads
  `connmark` nil while the skb it was made from reads its mark: a copy carries no
  conntrack entry. Conntrack is engaged via an nft `ct state` rule; skips cleanly
  if `nf_conntrack` is unavailable.
- **bounds**: a `LOCAL_OUT` netfilter hook sets `skb:mark` and `skb:priority` to 0
  and to 0xffffffff and reads each back, reads a value back given `nil` as given
  no argument, and asks each for -1, 2^32 and 2^32 plus
  the value it holds, which raise `out of bounds` and leave the field as it was,
  where a build that keeps the low bits takes the last one without an error.
- **hash**: a `LOCAL_OUT` netfilter hook prints `skb:hash` for two UDP datagrams of
  each of three flows, told apart by their priority: an unconnected socket's read 0,
  since nothing hashed them, where a build that computes the hash as `skb_get_hash`
  does answers a nonzero one; each connected socket's read the one nonzero hash
  `connect()` drew for it, and the two connected sockets read two different ones.
  The `skb:copy()` of each datagram reads the original's hash, where a build whose
  copy clears it reads 0 on the connected sockets' copies. Skips without `socat`.
- **ifname**: a veth pair joins the initial namespace to one of the test's own, and
  once the script is loaded the initial end gets a VLAN sub-interface enslaved to a
  bridge. A datagram the other namespace sends over its own sub-interface arrives
  untagged on that port, and the bridge's `PRE_ROUTING` hook reads its name with
  `skb:ifname()`; renamed to a name of `IFNAMSIZ - 1` bytes, the port reads that
  name whole on the next datagram, where a build that bounds the copy a byte short
  reads it cut. A datagram sent to `127.0.0.1` reaches the IPv4 `LOCAL_OUT` hook
  before `ip_output` gives it a device, and reads nil. Skips without `socat`, veth,
  a bridge or 8021q, or where the kernel's configuration lacks
  `CONFIG_NETFILTER_FAMILY_BRIDGE`, the bridge's hook table, which `CONFIG_BRIDGE`
  does not select.
- **resize**: a `LOCAL_OUT` netfilter hook resizes non-linear skbs, the TCP
  segments over loopback whose payload sits in page fragments, one case per
  sender picked by its `SO_PRIORITY`: a shrink inside the payload, a shrink
  below the linear head, a grow, a grow past any tailroom, which answers `false`,
  a negative length, which raises `out of bounds`, and a shrink to the IPv4
  header alone, which answers `false` too, since the segment leaves
  `CHECKSUM_PARTIAL` and `pskb_trim_rcsum` refuses to cut the check field the
  stack still fills; a linear skb, a UDP datagram of the same size, takes a
  shrink, and a second one is shrunk and grown back over its own payload. Each
  resize that answers `true` reads back `#skb` and `#skb:data()` at the
  requested length, a grow reads the bytes it added as zeros, one that answers
  `false` leaves `#skb` as it was, and dmesg carries no `WARNING`. Skips without `socat`.
- **checksum**: a `LOCAL_OUT` netfilter hook calls `skb:checksum()` on one packet
  per sender, picked by its `SO_PRIORITY`. A UDP datagram over `127.0.0.1` and one
  over `::1`, sent without a checksum and so `CHECKSUM_NONE`, their checksum fields
  zeroed, are summed: the IPv4 header sums to 0 and each datagram verifies against
  its pseudo-header. A TCP segment over `127.0.0.1` and a UDP datagram over `::1`
  sent with a checksum leave `CHECKSUM_PARTIAL`, and their zeroed field gets the
  pseudo-header sum alone, which the device completes, where a build that writes
  the complete checksum there leaves one the completion sums twice. A TCP
  segment whose `tot_len` is one byte short of its header, a TCP segment and a
  UDP datagram shrunk with `skb:resize`, whose IP length then runs past their
  end, and a UDP datagram carrying a destination options header, whose
  `payload_len` counts that header past where the UDP sum starts, are left
  unchanged, as are a UDP datagram over `127.0.0.1`, sent without a checksum so
  that `resize` may cut it, shrunk to 26 bytes with `tot_len` rewritten to fit,
  short of its check field, and a TCP segment whose IHL reads 4. A UDP datagram over
  `::1` sent without a checksum whose sum folds to 0 gets the check field `0xffff`, `CSUM_MANGLED_0`,
  which an IPv6 receiver accepts where it drops a 0. A UDP datagram over `::1`
  from an `IPPROTO_RAW` socket, which reaches `LOCAL_OUT` with its transport
  header at the IPv6 header, is summed as the first one is, from past its IPv6
  header. A build that sums a length past the packet hits `skb_checksum`'s
  `BUG_ON` and panics the host, and its check has no symbol or message, so the
  packets past their end are sent only once the loaded `luaskb` left the short
  `tot_len` unchanged, a stimulus such a build sums and survives. Skips
  without `socat`, and the IPv6 cases where `lo` has no `::1`.
- **checksum_offload**: `skb:checksum()` on packets whose checksum the stack
  completes after the hook, read where they reach the wire. Two namespaces of the
  test's own, SRC and DST, join the initial one by veth pairs; the end towards DST
  has tx checksum offload off, so a `CHECKSUM_PARTIAL` packet is completed there in
  software and a GSO one segmented with each segment's checksum computed, and DST
  verifies every packet and counts a wrong one in `InCsumErrors`. A `POST_ROUTING`
  hook calls `checksum()` on what leaves through that end and counts the packets and
  the GSO skbs, until a datagram of its own length closes the case. Each case passes
  when the hook saw its packets, a GSO skb for a GSO case, and DST counted no error:
  a TCP segment and a bulk TCP stream the host sends over IPv4 and IPv6, which leave
  `CHECKSUM_PARTIAL` and get the pseudo-header sum, where a build that writes the
  complete checksum has DST count errors; a UDP datagram over each, which leaves
  `CHECKSUM_NONE` and gets the complete one; a UDP datagram, a `UDP_SEGMENT` GSO one
  and a bulk TCP stream SRC sends with tx offload on, forwarded; a UDP datagram over
  a VXLAN device with outer checksums, whose outer checksum `checksum()` leaves as
  it is, since the one pending is the inner one; and a `UDP_SEGMENT` datagram SRC
  sends over a bridge whose port segments it in software, which fraglist GRO
  aggregates into one `CHECKSUM_UNNECESSARY` FRAGLIST GSO skb, forwarded with no
  `WARNING`, where a build that sets it `CHECKSUM_NONE` has its segmentation warn of
  a bad offload. Forwarding is on for the test's devices only, over IPv4. Skips
  without veth, `socat` or `ethtool`; the IPv6 cases where IPv6 is off, the VXLAN
  case without `vxlan` and the fraglist case without fraglist GRO on veth.

- **forward**: a ping over an ipip tunnel reaches `LOCAL_OUT` with the outer
  packet's MAC header at the inner IPv4 header, past `skb->data`: `skb:forward()`
  raises "MAC header past the data" and the hook drops the packet. A ping to the
  loopback address reaches `PRE_ROUTING` on `lo` with its MAC header before
  `skb->data`: `forward()` sends a copy back out through `lo`, and the hook sees
  it arrive. The tunnel's remote end is its local one, so a second ping over it
  comes back decapsulated to `PRE_ROUTING` on the tunnel with its MAC header at
  `skb->data`: `forward()` sends a copy back into the tunnel, and the hook sees
  that one arrive too. The hook flips the last byte of the original through its
  view after `forward()`, and each copy arrives with the byte as it was; on `lo` it
  also writes a byte drawn per run into the Ethernet source address before
  `forward()` and flips it after, and the copy arrives with the drawn byte. A
  build that sends a clone, whose head `lo` transmits as the original's, fails
  the `lo` case, and so does one that leaves the copy's MAC header unwritten;
  `ip_tunnel_xmit` gives a clone a head of its own before the write, so the
  tunnel's case passes either. A second ping to the loopback address has the hook
  take a copy and its views, `forward()` the copy, `skb:resize` it and only then
  write through those views, and the copy's frame arrives with both bytes as they
  were: a build whose `forward()` leaves the copy's head shared, which the resize
  then reallocates under the views, fails there. The tunnel runs over loopback; its cases skip without
  `ipip`, and unless the loaded `luaskb` is the installed one and carries the
  refusal, since a module without it panics the host. A TCP segment to the loopback
  address, whose payload `tcp_sendmsg` keeps in page frags, is forwarded from
  `PRE_ROUTING` with no call that would linearize it, and dropped, and the peer reads
  from the copy, which shares those frags, the bytes that were sent: a build whose copy
  loses them fails there. A `net_dev_start_xmit` event counts two transmissions of the
  whole payload in frags for each segment forwarded, the original and its copy, so a
  segment linearized before `forward()`, or a copy sent linear, fails too. That case
  skips without `socat` or the event.

- **data**: a ping to the loopback address reaches `LOCAL_OUT` with no MAC header
  yet, where `skb:data("mac")` is nil, and `PRE_ROUTING` on `lo`, where
  `#skb:data("mac")` is `#skb` plus the Ethernet header. A ping over an ipip tunnel
  reaches `LOCAL_OUT` with the outer packet's MAC header at the inner IPv4 header:
  `#skb:data()` and `#skb:data("net")` equal `#skb` and `#skb:data("mac")` is
  shorter by the outer header, all ending at the tail. Taken together, the three are
  three views: the view with no layer and the "net" view keep their length, and the
  "net" view the outer header's protocol, after the "mac" view is taken, on the
  packet and on a copy of it. Trimmed below the outer header with `skb:resize`, the
  packet makes `skb:data("mac")` nil. A second tunnel ping's first callback finds
  the three views of the outer packet with length 0, and, after a full collection,
  the three views of the copy it dropped, reading their lengths alone, so a build
  that leaves one set fails without reading the packet it viewed. The hooks never
  read a "mac" view, so a build that returns one where the header is absent fails
  without an out-of-bounds access. The tunnel runs over loopback; its cases skip
  without `ipip`.
- **shared**: a packet socket for every ethertype on `lo` takes a clone of a small
  UDP datagram on the way out and another on the way in, so a `PRE_ROUTING` hook
  receives a linear skb whose head the two clones share. The datagram is sent from
  a kernel script with no UDP checksum and a mark that picks one hook, to a socket
  of the script's own, and once it is delivered the script reads the frames the
  packet socket holds: a write through `skb:data("net")` reaches the delivered
  datagram and no frame, and `skb:checksum()` alone leaves each frame's checksum
  0. A build whose `data()` or `checksum()` writes into the shared head, as one
  that linearizes and does not unshare, fails the case of that method. Skips
  without `AF_PACKET`.

- **copy**: a veth pair joins the initial namespace to one of the test's own, the
  initial end aggregating UDP with fraglist GRO and the other segmenting UDP in
  software. A datagram sent there with `UDP_SEGMENT` leaves as its segments in one
  transmit and arrives at `PRE_ROUTING` as one FRAGLIST GSO skb: `skb:copy()`
  raises "FRAGLIST GSO skbs cannot be copied", where a build without the check
  raises "not enough memory" after skb_copy's `WARN_ON_ONCE`. A lone datagram
  arrives as a plain skb, and its copy has the length of the original. With the
  segmentation turned back on, a datagram crosses the veth as one UDP GSO skb of
  another type, which GRO passes as it came, and its copy has the length of the
  original too. Skips without veth, `socat` or `ethtool`, or on a veth without
  fraglist GRO. Once refused, the FRAGLIST GSO skb is forwarded with no call that
  linearizes it, and a packet socket on the other end reads, from the copy, which
  shares its `frag_list`, the payload drawn per run: a copy that loses, repeats or
  reorders a segment fails there. A `net_dev_start_xmit` event counts one
  transmission with every segment past the first outside the head, the copy's, so an
  skb linearized before `skb:forward()`, or a copy sent linear, fails too. That case
  skips without `AF_PACKET` or the event.
- **copy_view**: a data view of an skb copy is valid while the copy lives, and is
  cleared when the copy goes. A `LOCAL_OUT` netfilter hook takes one step per
  marked ping, with a full collection after what a step drops, and kprobes on
  `luaskb_release` and `luadata_release` count the skb objects and the data
  objects freed, once the releases that collection hands to a kernel worker
  have run: a copy dropped with no view goes, which shows the kprobe
  counts it; a copy kept while its view is dropped stays, and a view taken again
  reads its bytes; trimmed, the copy returns on a second `data()` call the object
  the first returned, which ends at the new tail; dropped while its view is kept,
  the copy goes, the view then has length 0 and raises "out of bounds", and goes
  once it is dropped too; a copy kept with its view goes when the runtime stops,
  with its view and the hook's own skb and views. A build whose view keeps the
  copy alive, or whose copy leaves its view set, fails at the step that drops the
  copy, on the view's length, so no view of a freed copy is read; one whose skb
  keeps a dropped view registered fails there on the data count.
- **copy_device**: a copy reads the device of the skb it was made from while the
  callback that received the original runs, and keeps the packet but not the
  device once it returns. `PRE_ROUTING` netfilter hooks take one step per echo
  request and drop it: on `lo`, a copy and a copy of it name the device with
  `ifindex()` and `ifname()`, and `forward()` sends each back out through `lo`,
  where a hook sees it arrive, while a third copy dropped and collected in the
  callback goes; on a veth of the test's own, a copy names the veth inside the
  callback, the ping from its namespace sent with a deadline, a request a second
  until one is answered, since the host's own network management can take the
  first; from a later callback the three copies have no `ifindex()` nor
  `ifname()`, their `forward()` raises "skb has
  no device" and their `data()` reads the echo request, as a copy made of each
  then does; and once the veth is deleted, which waits on no copy, they answer the
  same. A build whose copies keep the device fails at the later callback, before
  the test deletes the veth, and one that clears it as the copy is made fails
  inside the callback. Skips without veth.
- **copy_offload**: a copy carries no skb extension, so its `forward()` refuses a
  packet its device encrypts by IPsec offload. A netdevsim port offloads an
  outbound ESP state in transport mode, and a ping its policy covers reaches
  `POST_ROUTING` as the ESP packet carrying the state's offload: a copy's
  `forward()` raises "copy would leave unencrypted", where the packet's own
  reaches "MAC header past the data", the next refusal, and a build without the
  refusal fails on the copy's. A ping to an address no policy covers leaves the
  same port with no state, and a copy's `forward()` passes the refusal to raise
  "MAC header not set". Skips without netdevsim or its ESP offload.

### socket

- **setsockopt**: `socket:setsockopt()` sets an integer option (`SO_RCVBUF`)
  and a packed struct option (`SO_RCVTIMEO_NEW` built with the `timeval`
  layout codec); with the receive timeout set, a receive with no data answers
  `nil` and `"EAGAIN"` instead of blocking forever.

- **again**: what `socket:receive()` and `socket:accept()` answer when their
  wait ends with nothing, which the kernel reports as `EAGAIN`: `nil` and
  `"EAGAIN"`, alone, both for a nonblocking call (`MSG_DONTWAIT`,
  `O_NONBLOCK`) and for one a receive timeout bounds, and through
  `inet.udp:receivefrom()`. A wait that finds a message or a connection answers
  it, and a failure other than `EAGAIN` still raises its errno's name:
  `ENOTCONN` for a receive on a listener and `EINVAL` for an accept on a socket
  that does not listen. `socket:send()` answers `false` when a send timeout ends
  its wait with nothing queued, sending to an AF_UNIX datagram peer whose queue is
  full through `unix.dgram:sendto()` and on a TCP stream whose buffers are full
  through `inet:send()`, and the length of what it queued when the timeout left
  part of the message queued; a UDP send with no destination still raises
  `EDESTADDRREQ`. `socket:connect()` and `socket:send()` still raise `EAGAIN`
  where it names a failure: the implicit bind of a UDP socket whose port range,
  `IP_LOCAL_PORT_RANGE`, is the one port another socket holds, and once that
  socket closes the send binds the port and answers the message's length. An
  AF_INET6 send raises the same `EAGAIN`, a case of its own that skips where the
  kernel does not carry the family.

- **packet**: the AF_PACKET address a `socket:send()` with a destination builds.
  A `SOCK_DGRAM` send on loopback names the protocol and the interface, and the
  kernel reads the rest of `struct sockaddr_ll` from the same storage: the frame,
  read back on a `SOCK_RAW` socket bound to the same ethertype, must carry as its
  destination hardware address the zeros the binding declares. The same frame
  pins the protocol `socket.new` takes in host order and converts to the
  `__be16` `packet_create` reads: an unbound socket created with the ethertype
  receives it, one created with it already in network order does not (skipped
  on a big-endian host, where the two orders are one), and a
  protocol past 16 bits is refused as out of bounds. `socket.new` refuses
  `SOCK_PACKET`, whose address is a `struct sockaddr_pkt` no method spells, on
  `AF_PACKET` and on `AF_INET`, which `__sock_create` turns into `AF_PACKET`.

- **raw**: `socket.raw`'s `new` binds the socket it creates to the ethertype
  and the interface it names, and in place of one it does not name to every
  ethertype or every interface, as `getsockname()` reads them back. When the
  bind raises, `ENODEV` on an interface index no device holds or the refusal of
  one out of bounds, it raises that error unchanged once it has closed the
  socket: `new` creates it with no ethertype for the bind to name, so one left
  to the collector, which the script stops, stays listed in `/proc/net/packet`
  as a `SOCK_RAW` socket with no ethertype and no interface, and the test reads
  the sockets listed that way before and after the run.

- **address**: what `getsockname()`, `getpeername()` and `receivefrom()`
  answer with, per family. The kernel reports how many bytes it filled and the
  answer is those bytes: 26 for an AF_INET6 socket, unpacked field by field,
  against the 126 of the whole storage. An AF_PACKET address is five values, the
  protocol in host order, the interface, the packet type, the hardware type and
  the hardware address, compared on an unbound socket, on one bound to loopback
  and on a received frame, whose 6-byte hardware address is the length the
  kernel names and not the 8 of the name it widens; its `getpeername()` is
  refused with `EOPNOTSUPP`. AF_INET and
  AF_NETLINK guard the arms that answer with integers, an unconnected
  `getpeername()` is refused with `ENOTCONN`, and a connected TCP socket, which
  names no sender, answers with the message alone, as `receive()` does on a
  datagram that names one; `socket.inet`'s `udp:receivefrom()` answers with
  the sender's address as a string. The AF_PACKET and AF_INET6
  cases skip where the kernel does not carry the family.

- **bounds**: an integer a socket hands the kernel is refused as out of bounds
  past the type that takes it, not passed on with its low bits: `socket.new`'s
  family, type and protocol either side of an `int`; an AF_INET address past 32
  bits or negative, through `bind`, `connect` and `send`; an AF_NETLINK port id
  or group mask past 32 bits or negative, through `bind` and `connect`; a
  `receive` length below 0 or past `INT_MAX`;
  the flags of `receive`, `connect` and `accept` and the backlog of `listen` past
  an `int`; and `setsockopt`'s level, name and integer value past 32 bits. Each
  value past 32 bits carries low bits a truncating build accepts. `SO_MARK`
  takes a value past `INT_MAX`, up to the `u32` it is, and one below 0.
  `net.aton` reads four decimal octets from 0 to 255, the bounds included, and
  raises `invalid IPv4 address` on an octet past 255, three octets or five, a
  leading zero, a sign, surrounding spaces, an empty or hexadecimal octet, a
  name and the empty string.

- **inet**: `socket.inet`'s `getsockname()` and `getpeername()`: a TCP listener
  bound to `127.0.0.1` on an ephemeral port answers with that address as a
  string and the port, and a client connected to it answers with the same pair
  as its peer.

- **connect**: which argument `socket:connect()` reads as its flags, and what it
  answers. An AF_INET address is spelled as two arguments, so a call with no flags
  must not have its port read as one: the test connects to port 6922, whose value
  carries the `O_NONBLOCK` bit, and a connect answers `true` where a port read as
  flags answers `nil` and `"EINPROGRESS"`. A flag given past the port must still
  reach the kernel, and an AF_UNIX path, spelled as one argument, must not have
  the path itself read as the flags. `inet:connect()` hands the answer through,
  and a connect the peer refuses still raises `ECONNREFUSED`. A connect called
  again on a socket a nonblocking one left connecting answers `true` once the
  handshake completes, and raises `ECONNREFUSED` once the peer refused it. The
  AF_UNIX listener's backlog is 0, which the connect to a path fills, and a
  connect past it finds no room and answers `false`: at once with `O_NONBLOCK`
  given past the path, which pins that the flag reaches the kernel, and through
  `unix:connect()` once a send timeout ends its wait. A spawned connect that waits
  for room under a timeout of seconds answers `true` once another thread accepts
  the connection that filled the backlog.

- **stop**: the stop of a spawned thread ends its wait in `receive`, `accept`,
  `send` and `connect`, which raises `EINTR` under a receive or a send timeout and
  `ERESTARTSYS` with none. Each is a spawn of its own over AF_UNIX streams in the
  abstract namespace: a receive with nothing to read, an accept with no connection
  pending, a send into a full buffer and a connect to a listener with a full
  backlog. The send runs once more over TCP, on the loopback, into full send and
  receive buffers. The timeout is past the stop, so the body ends on its own when no
  stop comes. A stop that did not end a wait with no timeout would hold
  `/dev/lunatik` until a reboot, so each call waits with none only once its case
  under a timeout passed, and skips otherwise.

- **inprogress**: what a TCP socket answers when a send timeout ends its wait for
  a handshake that does not complete, over the loopback of a namespace of the
  test's own where an nft rule drops every segment to the port: a connect answers
  `nil` and `"EINPROGRESS"`, a connect called again while the handshake runs
  answers `nil` and `"EALREADY"`, under the timeout as under `O_NONBLOCK`, and a
  send on the same socket, which waits for the handshake before it queues
  anything, answers `false`. The stop of a spawned thread that calls the connect
  again ends its wait for the handshake, which raises `EINTR` under a timeout past
  the stop. It skips without `nft`, `nsenter` or a namespace, outside the initial
  pid namespace, and where the kernel refuses a task's namespace.

- **orphan**: a socket holds its network namespace for as long as the kernel
  keeps the socket, not only for as long as the script does. A TCP socket closed
  with its FIN unanswered stays in the kernel as an orphan, retransmitting the
  FIN on a timer until `net.ipv4.tcp_orphan_retries` gives up. The script opens
  a listener and a client over the loopback of a namespace of the test's own,
  where an nft rule drops every FIN and RST, connects and accepts, kills the
  last task in the namespace, whose name the test already deleted, and closes
  the sockets. The veth end the test left in the initial namespace still exists
  once the script is stopped, since the two orphans hold the namespace, and goes
  once the retries run out and the kernel frees them. The script runs from a CLI
  in a pid namespace of its own, which does not hold the pid of that last task,
  so reaching its namespace proves `socket.new` reads the pid in the initial pid
  namespace, as `task:pid()` returns it (skips without `nsenter`, `nft`, pid or
  network namespaces or veth, and from a pid namespace other than the initial
  one; on a kernel where `socket.new` refuses a task's namespace with
  `EOPNOTSUPP`, the three cases skip on that message).

- **unix/stream**: `socket.unix` STREAM server (bind/listen/accept) and
  client (connect/send/receive), both using the path stored at
  construction.

- **unix/dgram**: `socket.unix` DGRAM server (`receivefrom` with
  `DONTWAIT`) and client (`sendto` using the stored path).

- **unix/abstract**: AF_UNIX names in the abstract namespace (a leading NUL).
  `/proc/net/unix` publishes the whole registered name, so the characters it
  prints pin the address a bind declares: the name the script gave, and the
  longest one `UNIX_PATH_MAX` admits. Also the refusals — a second bind of one
  name, a name past `UNIX_PATH_MAX`, and the empty name, which autobinds and
  connects to nothing — and, where there is `gcc`, a userspace peer
  connecting to the bound name, and a lunatik client reaching by connect and by
  send the names that peer bound.

- **unix/address**: the AF_UNIX name `getsockname()`, `getpeername()` and
  `receivefrom()` answer with. The kernel counts a pathname's terminator and an
  abstract name's bytes alone, so a pathname comes back as the script spelled it, an
  abstract name keeps its leading NUL, an autobound one is the NUL and the five
  hexadecimal digits the kernel picked, and an unbound socket is the empty string.
  `getpeername()` answers with those same names read across a connection, and a
  connected stream, unlike TCP, names its sender whenever that peer bound. A
  `receivefrom()` from a peer the kernel names no address for answers with the
  message alone.

### struct

- **test**: the `struct` codec derives a `string.pack` format from a layout
  descriptor — inter-field padding, signed fields, trailing pad, and
  out-of-order fields, which the codec's `fields` lists in offset order — with a
  pack/unpack round-trip, `fieldsize` reporting
  a named field's width, the overlapping-fields (union) guard, a field marked
  `bigendian` packed big-endian, the format switching order for it alone, and
  bitfields leaving the format as the fields alone make it.
- **view**: a codec's view over a `data` object, at a base past its first
  bytes, reads every field of every width and sign as `unpack` reads it off
  the same bytes, two fields named `data` and `at`, as what the view is handed,
  included; a field marked `bigendian` of each width wider than a byte, one
  signed, reads its first byte as the most significant; a bitfield, unsigned
  or signed, out of a load of one byte or two, reads its bits shifted and
  masked out of that load. A field past the end of the data raises "out of
  bounds" while one before it reads, a big-endian one and a bitfield too, an
  assignment raises "struct: a view is read-only" and leaves what the field
  reads, and a name the layout lacks raises.

### task

Covers the `task` module (`luatask`).

- **task**: `task.current()` returns a usable task object from process
  context; `comm()` reports the caller's command name (`lunatik`, the CLI
  process that issues the script via the device's `write(2)` callback);
  `pid()`/`tgid()` are positive and match for the single-threaded caller;
  `prio()` stays within the kernel's dynamic priority range; `cpu()` returns
  one of the CPUs `cpu.online()` yields; and independent `current()`
  calls agree and remain usable across garbage collection of another reference.
- **softirq**: `task` loads in a softirq-flagged runtime and
  `task.current()` allocates correctly using the class's softirq-safe
  allocation flags, without crashing the kernel.

### tc

Regression tests for `luatc`. The suite builds real TC/eBPF programs that call
`bpf_luatc_run`, attaches them with `tc` on the egress of a veth pair
whose peer sits in a network namespace, with the neighbor entries pinned so
ARP never competes with ICMP for the verdict; skipped when the module lacks
BTF, or `bpftool`, `clang` or `tc` is unavailable. Before the first case, with
no program attached, the namespace pings the host for up to 5 s; a host that
answers none fails the suite there, printing its ICMP echo counters before and
after the ping, the route a reply would take, the nft ruleset and `lunatik list`,
so a ping case that fails after it points at the tc path. The pass, drop, reattach
and kept cases also fail on a "no callback attached" line: `tc.attach` detaches
whatever was bound before, and a first attach, which finds nothing, logs nothing.

- **tc pass**: the callback inspects `ctx:skb()` (IPv4 ethertype and the
  ICMP protocol byte of the ping) and `ctx:argument()` (a magic word the
  eBPF program passed through), sets the packet's priority and mark and reads
  them back, failing on a mismatch, and the `action.OK` it returns lets the
  packet reach its destination; the runtime is plain, covering the plain-name
  kfunc lookup.
  Every callback that reads the packet acts only on the ping, through the
  suite's `packet.isping`, since the namespace emits autoconf traffic of its own.

- **tc drop**: a returned `action.SHOT` blocks the ping; the runtime is percpu,
  covering the dispatch to a percpu runtime.

- **tc reattach**: the script attaches one callback and then a second in the
  same runtime; the ping passes because only the last callback runs, exercising
  the re-attach path. The same script first runs without a program, with a kprobe
  on `luadata_release` counting the data objects freed: its body collects twice
  after the second attach, and the context the re-attach replaced frees its skb's
  three views and its argument, four objects; a build whose skb leaves its views
  registered frees one. That case skips where the kprobe cannot be placed.

- **tc detach**: the callback drops the first ping and calls `tc.detach()`
  from inside the callback, letting other traffic through; traffic resumes
  because `bpf_luatc_run` then returns `-1` and the eBPF program falls back
  to `TC_ACT_OK`, and the kfunc, which reaches the runtime with nothing
  attached, reports "no callback attached". After detaching, the callback holds
  its context only in a weak table, drops its parameter and collects: the
  dispatcher clears that context after the callback returns, so it must survive
  the collection, and the case fails when the weak table lost it.

- **tc kept**: the program on the ingress of the host's veth end, where the callback
  keeps its ctx in an upvalue and passes the ping's echo request, which then reaches
  a netfilter hook the same script registers. There `ctx:skb()` and `ctx:argument()`
  must each raise "ctx is not set". The hook reports the pass, so the case fails when
  the echo request never reaches it.

- **tc attach**: `tc.attach` refuses a sleepable runtime with "runtime
  context mismatch: tc.ctx needs softirq".

- **tc zero-key**: an eBPF program calling `bpf_luatc_run` with a
  zero-sized key (which the verifier accepts) is rejected in the kfunc
  instead of underflowing the length into an out-of-bounds access. The program
  drops on rejection, so a working guard blocks the ping, proving the
  kfunc ran and returned without crashing.

- **tc data**: on the echo reply, whose `skb->data` sits at the MAC header in
  the classifier, `#skb:data()` and `#skb:data("mac")` both equal `#skb`, the
  frame's length, and `skb:data("net")` starts at the IPv4 header, shorter by
  the Ethernet header: each view ends at the packet's tail, and the three are
  three objects. A copy shortened into the Ethernet header has no "net" view:
  `data("net")` is nil.

- **tc nonlinear**: the host sends a TCP segment to a listener in the
  namespace, whose payload `tcp_sendmsg` keeps in page fragments, picked by
  its sender's `SO_PRIORITY`. Handed to the callback as it is, `skb:data()`
  reads the whole packet from a copy: `#skb:data()` is `#skb`, the last
  payload byte, a `getuint32` and a `getint64` across the payload's start and
  a `getstring` of the whole packet read what the sender wrote, as `tostring`
  does, the view's `checksum` is a flat copy's of the same bytes, the "net" and
  "mac" views read the same bytes from their headers to the packet's end, a
  read past it raises "out of bounds" and a `setbyte`, a `setstring` and a
  `resize` "read only"; `skb:copy()`, `skb:resize()` and `skb:checksum()`
  raise "skb is not linear". Handed again after the program's
  `bpf_skb_pull_data(skb, skb->len)`, the view the first callback kept reads
  nothing, and the callback writes the linear skb's view, reads and copies the
  whole packet and shrinks it, then drops it. TCP sends it again, non-linear as
  it was and under another IP ID, and `skb:data()` reads that segment from a
  copy of its own, where a build whose skb keeps the first callback's copy
  reads the first segment's bytes. Skips without `socat`.

- **tc checksum**: the host sends a UDP datagram to the namespace without a
  checksum (`SO_NO_CHECK`), picked by its sender's `SO_PRIORITY`. The callback
  zeroes its IP and UDP checks and calls `skb:checksum()` on a frame whose
  `skb->data` is the MAC header: read through `skb:data("net")`, the IPv4
  header sums to 0 and the datagram verifies against its pseudo-header. A build
  that counts the segment's offset from `skb->data` sums it from 14 bytes too
  early. Skips without `socat`.

- **tc copy**: four pings, one step of the callback on each echo reply. On the
  first it keeps a copy, whose `ifindex()` is the hook's skb's; on the second
  that copy has no `ifindex()`, its `forward()` raises "skb has no device" and
  its `data()` reads the first echo reply. On the third it keeps another copy,
  calls `tc.detach()`, attaches a second callback and collects, which finalizes
  the hook's skb the detach unregistered while the copy holds its object, as a
  weak table shows; on the fourth the second callback finds that copy without its
  device too. A build whose copies read the hook's device in a later callback
  fails at the second echo reply.

- **tc resend**: the callback forwards the echo reply to a ping from the
  namespace, flips its ICMP type through the view it read the reply by and
  drops it, so the ping is answered only if the frame `forward()` sent left with
  the type it had. A build whose `forward()` sends a clone, which shares the head
  the callback writes, fails the ping. The frame `forward()` sent crosses the same
  program while the runtime is held, and the program lets it out only when
  `bpf_luatc_run` returns exactly `-1`, so a build that returns the `-EDEADLK` of
  `lunatik_run` instead fails the ping too.

- **tc shared**: the program on the ingress of the host's veth end, where a packet
  socket a second script holds open there takes a clone of each frame before the
  classifier, so the echo request of a ping from the namespace reaches the callback
  with a head the clone shares: `skb:data()` returns a view that reads it and whose
  setters raise "read only", and `skb:resize()` and `skb:checksum()` raise "skb is
  not writable". Each call writes, if at all, the bytes the frame holds, so a build
  that writes into the shared head fails without changing a frame.

- **tc macsec**: the program on the egress of a netdevsim port a MACsec SecY
  offloads to, set up as the kernel's rtnetlink selftest sets one; one ping goes
  through the SecY and one out of the port itself, each to an address a permanent
  neighbor entry resolves. The SecY hands its frame to the port with its metadata
  dst, the one mlx5 encrypts from; netdevsim encrypts nothing, so the case reads
  `forward()` and not the wire: a copy's raises "copy would leave unencrypted"
  there, while a copy of the port's own frame goes out. A build whose `forward()`
  reads no metadata dst sends the first copy. Skips without netdevsim or its MACsec
  offload.

- **tc teardown**: the copy program on the egress of a veth end in a namespace of
  its own, whose conntrack an nft rule engages; its first step keeps a copy of the
  echo reply to a ping from the host, and the case deletes that namespace, then a
  second one, and reads that the second's veth end goes within ten seconds while
  the script still holds the copy. A namespace's teardown runs on one workqueue
  and conntrack's loops while an entry of it is held, so a build whose copy keeps
  the reply's conntrack entry holds the second deletion until the script stops,
  which collects the copy. Skips without nft or conntrack.

- **tc route**: probes on `luaskb_copy`'s entry and return and on `dst_release`
  count the routes released on a CPU between a copy's entry and its return. The
  copy program's first step keeps a copy of one echo reply, whose route the copy
  drops as it is made: one release. A build whose copy keeps the route releases
  none there. Skips where the probes cannot be placed.

- **tc verdict**: one ping per case, whose payload size picks what the callback
  returns for its echo reply: nothing, a value that is not a number, an action
  as a string, a number past `TRAP` or below `UNSPEC`, one whose low 32 bits
  are `SHOT`, or a raise. Each makes `bpf_luatc_run` return `-1`, on which the
  program lets the reply out; it returns anything else as it came, so a value the
  kfunc let through would drop the reply or go unlogged. The five that are not
  an action log "invalid action" and the raise logs its message.

- **tc compiled pass**, **tc compiled drop**: the same two verdicts from a
  program `make install` compiled out of `compiled_pass.bpf.lua` and
  `compiled_drop.bpf.lua`, with no C program, no kernel script and no callback:
  `lunatik run --dev=` attaches it on tcx egress, `bpftool net show` names it
  there, the ping decides the verdict and `lunatik stop` takes it down. Both read
  the packet through `packet.isping`, compiled as a subprogram. Skipped where
  the CLI's loader names a libbpf older than 1.3.0, which has no tcx attach.

- **tc ifname**: the pass program sits on the egress of the peer, in the
  namespace, so the skb holds a device of a namespace other than the initial one;
  on the echo reply to a ping from the host, the line the pass callback prints
  carries `skb:ifname()` and `skb:ifindex()`, the name and the index the peer
  carries there, which no device of the initial namespace carries. Skips without
  `nsenter`, which runs `tc` in the namespace.

- **tc reload**: the pass program stays attached across `lunatik reload`, which
  replaces `lunatik_run` and its `_ENV` while the program holds `luatc` loaded. A
  ping before the reload has the kfunc find the pass script; after it, the script
  run again gets the ping only if the kfunc looks it up in the new
  `_ENV.runtimes`, and not in the table it found first, which the runner emptied.
  The case runs last, since the reload replaces every module nothing holds.

### thread

Regression tests for `luathread`.

- **shouldstop**: `thread.shouldstop()` returns `false` in a `run`
  (non-kthread) context without crashing, and `true` in a `spawn`
  (kthread) context when stop is requested.

- **self_stop**: `thread:stop()` from under the lock of the thread's runtime is
  refused, since the body runs under that lock and the stop waits for it. A
  spawned driver threads a runtime whose body yields and resumes it with the
  thread object: the stop from the resumed body is refused, and the one from
  the driver's body accepted. A spawned script whose body calls `runner.stop`
  on its own name is refused, and the command line stops it. A build without
  the refusal accepts the resumed stop, whose thread has already returned, and
  the test ends there, before the self stop that build would wait on forever.

- **foreign_object**: `thread.run()` refuses an object of another class
  instead of using its private data as a Lua state.

- **run_args**: `thread.run()` passes its extra arguments, which must be
  Lunatik objects, to the function the script returned, in the order they
  were given: the body receives a `fifo` and a control block, and pushes a
  marker through the fifo once it reads the driver's token in the control
  block. A number in their place is refused with "invalid object" and a
  `SINGLE` object with "cannot share SINGLE object", neither reaching the
  runtime, which the run that follows proves still usable; a runtime already
  stopped is refused with "stopped runtime"; and a second run carries more
  objects than `LUA_MINSTACK`, which the body sees in order.

- **run_during_load**: `runner.spawn()` called from a script's top-level
  code must error instead of hanging the kernel, and leave the runtime it
  created unregistered.

- **name**: the name `thread.run()` is given reaches the kernel task as
  written, conversions included, instead of being taken as the format; a name
  that holds a NUL starts the thread too, named by what precedes the NUL.

- **task**: `thread:task()` returns a `task` object: for a spawned thread,
  reached through `lunatik._ENV.threads`, one reporting that thread (its `comm` is the
  thread name, its `pid` is not the caller's); and for a thread whose body has
  returned, one still reporting that thread, since `thread.run` holds a
  reference to the task until the thread object is collected. Stopping that
  exited thread leaves no kernel complaint, and the object `task()` returns
  after the stop has no task: its methods raise.

- **release**: a thread holds its runtime until `stop` releases it, even once
  its body has returned, and the runtime that started the thread keeps it. A
  spawned driver threads a runtime whose handle it drops, and whose body leaves
  a sentinel that completes a completion and logs when the runtime closes:
  after the body returned and the driver collected, the runtime stays open
  until the stop, which reads the owner of its lock; a second thread, whose
  handle the driver drops, keeps its runtime through a collect, and the
  driver's end closes it. A build that puts the runtime as the body returns
  fails the first case before the stop, and one that does not keep the thread
  fails the second at the collect.

- **module**: a thread whose body ends the runtime that started it runs on
  until its body returns, and gives `luathread` back as it exits. A spawned
  driver has a creator runtime thread a runtime whose body leaves a sentinel
  that completes a completion when the runtime closes, waits for a go and stops
  the creator; the driver drops and collects the thread and that runtime's
  handle, and gives the go. The creator's end, made on the thread's own body
  under its runtime's lock, leaves the thread to that body, which returns, and
  the kernel thread's put is the thread's last, which releases it and closes its
  runtime. Once the driver is stopped, `luathread`'s refcnt, read after the
  CLI's driver collects the handles `lunatik stop` drops, is back where it was
  before the driver ran, which a thread that keeps the reference it took fails.

- **stop**: a thread's `__close` is its `stop`, and a to-be-closed variable
  holding a thread stops it at the end of its scope. A spawned driver threads a
  runtime whose body returns at once, finds one function under `__close` and
  `stop` in the thread's metatable, which the monitor of this shared class
  leaves unwrapped under both names, lets a to-be-closed variable holding the
  thread go out of scope, and reads the task gone afterwards, as after a stop;
  a second stop does nothing. The stop returns `true` for a thread whose body
  returns at once, whether it ran or not, and for one already stopped, and
  `false` for one whose body raised, stopped once the body told the driver it
  runs. A stop that drops the last reference to the thread's runtime closes it
  outside the thread's lock: a finalizer of that runtime that stops the thread
  again, through a table the driver stored it in, gets `true`. A stop of a
  thread another stop holds returns `true` at once: a body that outlasts its
  stop, sleeping uninterruptibly until the driver releases it or three seconds
  pass, is stopped by a second thread, and the driver, once the body sees that
  stop, reads no task from the thread and stops it again before releasing it;
  the body is released before its bound, and the first stop returns `true` once
  the thread has exited.

- **keep**: `thread.run` keeps the thread for the runtime that calls it. A
  spawned driver threads a runtime whose body returns at once into a weak
  table: a collect leaves it there, and after the driver stops it a second
  collect takes it. A second handle of a thread the driver started, read back
  from an `rcu.table`, is collected without stopping the thread, whose body
  waits three seconds at most for a stop. A creator runtime threads a runtime
  with that body and hands the thread to the driver: the creator's end stops
  the thread before the driver's stop of it, which then returns `true`. A
  thread the driver stops from outside its creator stops, and the creator's
  end then finds it stopped. A build that does not keep the thread fails at
  the first collect, one that stops it when any of its handles there is
  collected fails the second case, and one whose end does not stop it fails
  the third before the driver's stop ends the body.

- **atomic**: the end of a runtime that started a thread, when a softirq or
  hardirq runtime's write drops its last reference, stops the thread, and
  nothing sleeps under that write. A spawned driver has a creator runtime start
  a thread whose body waits three seconds at most for a stop, stores the
  creator in an `rcu.table`, drops its own handles, and resumes a softirq
  runtime, then a hardirq one, that removes the entry: the put runs under that
  runtime's lock, with BH off and then with IRQs off, so the creator closes on
  a kernel worker, where its end stops the thread, and the body sees the stop.
  The kernel log carries no "BUG: scheduling while atomic", which a stop made
  under that lock prints as it waits for the body; a core that closes the
  creator there makes that stop, so the test skips unless the loaded `lunatik`
  lists `lunatik_deferirq` in `/proc/kallsyms`.

- **died**: a body raising a bare errno re-raises at level 0, so its message
  carries no position and the Lua pattern cannot match it; `luathread`'s own
  log is what names the death, at error level. Its three benign stops carry the
  same text at warning level, and the second case writes one of those itself,
  since a thread stopped before it was ever scheduled is not on demand; it
  skips where that line does not reach the kernel log, as on a host with
  `printk.devkmsg=off`, which refuses the write to `/dev/kmsg`. Without
  the first every suite that spawns stays green over a thread that died;
  without the second a check on the text alone fails `name.sh` at random.

### xdp

Regression tests for `luaxdp`. The suite builds real XDP programs that call
`bpf_luaxdp_run`, pins them via `bpftool` and attaches them to a veth pair
whose peer sits in a network namespace, with the neighbor entries pinned so
ARP never competes with ICMP for the verdict; skipped when the module lacks
BTF, or `bpftool` or `clang` is unavailable. The pass, drop, reattach and kept
cases also fail on a "no callback attached" line: `xdp.attach` detaches whatever
was bound before, and a first attach, which finds nothing, logs nothing.

- **xdp pass**: the callback inspects `ctx:packet()` (IPv4 ethertype and the
  ICMP protocol byte of the ping) and `ctx:argument()` (a magic passed by the
  eBPF program, then the `ingress_ifindex` and `rx_queue_index` it read from
  `struct xdp_md`, which `ctx:ingress()` and `ctx:queue()`
  must answer alike), and the `action.PASS` it returns lets the packet reach its
  destination; the runtime is plain, covering the plain-name kfunc lookup.

- **xdp drop**: a returned `action.DROP` blocks the ping; the runtime is percpu,
  covering the dispatch to a percpu runtime.

- **xdp reattach**: the script attaches one callback and then a second in the
  same runtime; the ping passes because only the last callback runs, exercising
  the re-attach path.

- **xdp detach**: the callback drops the first ping and calls `xdp.detach()`
  from inside the callback, letting other traffic through; traffic resumes
  because `bpf_luaxdp_run` then returns `-1` and the eBPF program falls back
  to `XDP_PASS`, and the kfunc, which reaches the runtime with nothing
  attached, reports "no callback attached". After detaching, the callback holds
  its context only in a weak table, drops its parameter and collects: the
  dispatcher clears that context after the callback returns, so it must survive
  the collection, and the case fails when the weak table lost it.

- **xdp kept**: the callback keeps its ctx in an upvalue and passes the ping,
  which then reaches a netfilter hook the same script registers. There
  `ctx:packet()`, `ctx:argument()`, `ctx:ingress()` and `ctx:queue()` must each
  raise "ctx is not set". The hook reports the pass, so the case fails when the
  ping never reaches it.

- **xdp attach**: `xdp.attach` refuses a sleepable runtime with "runtime
  context mismatch: xdp.ctx needs softirq".

- **xdp zero-key**: an eBPF program calling `bpf_luaxdp_run` with a
  zero-sized key (which the verifier accepts) is rejected in the kfunc
  instead of underflowing the length into an out-of-bounds access. The program
  drops on rejection, so a working guard blocks the ping, proving the
  kfunc ran and returned without crashing.

- **xdp process**: a process-context runtime registered under the key of an
  eBPF program is refused by the kfunc, which logs it and leaves the verdict
  to the program, instead of taking the runtime's mutex in softirq.

- **xdp percpu**: with the ping pinned to the last online CPU, which is where
  the veth runs the receive softirq, the callback of a percpu script reports
  that CPU as its own id, and no other; skipped on a single CPU.

- **xdp verdict**: one ping per case, whose payload size picks what the callback
  returns: nothing, a value that is not a number, an action as a string, a
  number past `REDIRECT` or below `ABORTED`, one whose low 32 bits are `DROP`,
  or a raise. Each makes `bpf_luaxdp_run` return `-1`, on which the program
  passes the ping; it returns anything else as it came, so a value the kfunc
  let through would drop the ping or go unlogged. The five that are not an
  action log "invalid action" and the raise logs its message.

- **xdp closing**: a ping passes through the callback, then the script is stopped,
  a finalizer holds the stop, and a second ping reaches the kfunc while the
  runtime is closed and still registered. `bpf_luaxdp_run` returns exactly `-1`,
  the one value on which the program drops the ping, and not the `-ENXIO`
  `lunatik_run` returned. The case also fails when the stop ended before the ping
  did, since a script no longer registered gets `-1` too.

- **xdp compiled pass**, **xdp compiled drop**: the same two verdicts from a
  program `make install` compiled out of `compiled_pass.bpf.lua` and
  `compiled_drop.bpf.lua`, with no C program, no kernel script and no callback:
  `lunatik run --dev=` attaches it, `bpftool prog show` names the program the
  device carries, the ping decides the verdict and `lunatik stop` takes it
  down. Both read the packet through `packet.isping`, compiled as a subprogram.

- **xdp reload**: the pass program stays attached across `lunatik reload`, which
  replaces `lunatik_run` and its `_ENV` while the program holds `luaxdp` loaded. A
  ping before the reload has the kfunc find the pass script; after it, the script
  run again gets the ping only if the kfunc looks it up in the new
  `_ENV.runtimes`, and not in the table it found first, which the runner emptied.
  The case runs last, since the reload replaces every module nothing holds.

