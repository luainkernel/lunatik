# fsmonitor

[fsmonitor](monitor.lua) uses the `fsnotify` module to log what changes in one directory: an
entry created or deleted, a file written or its attributes changed, each line carrying the entry name,
its inode number and the pid that did it.

The mark is an inode mark on the directory `WATCHED` names, carrying `EVENT_ON_CHILD` so that events on
the files inside it are reported too. That flag is one level deep: nothing under a subdirectory arrives.
It also reaches a file only through its parent in the directory cache, so a write to a file opened by handle
with `open_by_handle_at` after the cache dropped its entry, or a change to its attributes, is not reported.

## Usage

```
sudo make install                          # installs Lunatik and the examples
mkdir -p /tmp/lunatik-fsmonitor             # the directory it watches
sudo lunatik run examples/fsmonitor/monitor # runs fsmonitor
echo data > /tmp/lunatik-fsmonitor/file
touch /tmp/lunatik-fsmonitor/file
rm /tmp/lunatik-fsmonitor/file
sudo lunatik stop examples/fsmonitor/monitor # stops fsmonitor
sudo dmesg -t                               # prints what it logged
fsmonitor: created file ino 29188808 pid 2983821
fsmonitor: modified file ino 29188808 pid 2983821
fsmonitor: attributes file ino 29188808 pid 3003974
fsmonitor: deleted file ino 29188808 pid 3003975
```

The shell's redirection creates the file and then writes it, so one command logs two lines; over a file
that exists, it truncates the file on open and then writes it, and logs two modifications. An event on
the directory itself, its own `chmod` or `touch`, carries no entry name and prints `?`, and a control byte
in an entry name, a newline among them, prints as `?` too.

