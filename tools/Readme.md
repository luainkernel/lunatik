# Additional tools

The tools Lunatik shares with luaebpf are the harness's, under `harness/tools/`, which
`harness/tools/Readme.md` describes.

## bench/

Measures refs of Lunatik on this host, as `doc/design/benchmark/plan.md` describes: each ref is built
in a worktree under the work directory, installed in place of what is installed, measured by each
set named, and removed, and the tree the driver lives in is installed and loaded again however the
run ends, as long as its terminal lasts: sudo keys its ticket to the terminal, so a run that may
outlive one goes in tmux or screen. The rounds rotate the order of the refs. A set is
`tools/bench/<set>.sh`; the scripts it runs are installed under `/lib/modules/lua/bench/` with the
table of names of the ref's API generation, `tools/bench/names/<tag>.lua`, the tag `git describe`
gives the ref.

```sh
bash harness/tools/lunatik-host bash tools/bench/bench.sh scratch/bench 3 footprint v4.4.1 v5.0 v5.1
```

Each round writes `round<n>.csv`, one row per sample, and the run ends with `summary.csv`, the median
and the interquartile range per ref, set, operation and context. The `footprint` set reads `size` of each module
installed, the Lua heap of a runtime in each context after a full collection, and the kmalloc memory
of an empty runtime in each context, 64 of them held against none. A ref is not built below 1024 MB
free under the work directory.

## examples-run.sh

Runs the installed examples a change touches, each driven as its README says, and prints a line for each,
as a pull request body says it. It is run as the user, calls `sudo` where it needs it, and takes the lock of
the host itself, or goes on under the cycle that calls it:

```sh
bash tools/checks/examples-touched.sh examples/echod/daemon.lua examples/xiaomi/driver.lua | bash tools/examples-run.sh
```

```
examples/echod: ran: a line sent to 127.0.0.1:1337 came back
examples/xiaomi: only loaded: needs the Xiaomi Silent Mouse
```

What drives an example is its `stimulus.sh`, a file beside its scripts that loads them, triggers them and checks
the effect its README shows; an example without one is not run. A new example brings its own, and the
header of `tools/examples-run.sh` lists the functions it calls. It acts on no interface but the ones it creates.
An error the kernel logged while an example ran is printed under its line, and the exit status is 0 only
when every example ran and none logged one.

## debian_kernel_postinst_lunatik.sh

Under Debian, copy this script into /etc/kernel/postinst.d/
to have Lunatik installed on kernel upgrade:

```sh
sudo cp debian_kernel_postinst_lunatik.sh /etc/kernel/postinst.d/zz-update-lunatik
sudo chmod +x /etc/kernel/postinst.d/zz-update-lunatik
```

To check it works:

```sh
sudo dpkg-reconfigure linux-image-`uname -r`
```

## kconfig-held.sh

Fails on an option requested of a kernel's configuration that its `.config` does not hold, which kconfig
drops without a word where a dependency is unmet. The Build and the CI test workflows run it, from the
kernel's tree, over the options each sets.

## kernel-source.sh

Fetches the newest point release of a kernel series from kernel.org, checks its sha256 and unpacks it
below the current directory. The Build and the CI test workflows build the tree whose path it prints.

