# spyglass

**spyglass**
is a kernel script that implements a _keylogger_ inspired by the
[spy](https://github.com/jarun/spy) kernel module.
This kernel script logs the ASCII character of the pressed keys in a device (`/dev/spyglass`).
If the character is printable, `spyglass` logs the character itself;
otherwise, it logs a mnemonic of the ASCII code, (e.g., `<del>` stands for `127`, Backspace, and
`<cr>` for `13`, Enter).
A key with no ASCII character, such as an arrow, a function key, Shift or an accented letter, logs nothing.
Of the keypad, Enter, `+`, `-`, `*` and `/` are logged, but not the digits or the decimal point: Num Lock,
which the notifier does not report, decides whether these type themselves or act as cursor and editing keys.

The keyboard notifier fires in hardirq context, whereas the device requires
process context; spyglass splits across two runtimes
([`device.lua`](device.lua) in process and
[`notifier.lua`](notifier.lua) in hardirq) sharing captured
chars via a [`fifo`](../../lib/luafifo.c).
It needs a kernel built with `CONFIG_VT`, and only the keys of a local keyboard
reach the notifier, not input over ssh or a pty.

## Usage

```
sudo make install                         # installs Lunatik and the examples
sudo lunatik run examples/spyglass/device  # runs spyglass
sudo tail -f /dev/spyglass                 # prints the key log
sudo lunatik stop examples/spyglass/device # stops spyglass
```

