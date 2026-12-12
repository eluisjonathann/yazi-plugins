# pin-tabs.yazi

Persistent pinned tabs for [Yazi](https://github.com/sxyazi/yazi) (`>= 26.x`) inspired by FreeCommander. Cross-platform (Windows, Linux, macOS).

## Features

- **Immutable Pinned Root (`t p`):** Pin the current tab to its root directory. Navigating into subdirectories keeps the pin intact.
- **Persistent Tab Renaming (`t r`):** Rename any tab; pinned tabs persist their custom name in `pinned-tabs.toml` (or `pestanas-fijas.toml` if present).
- **Quick Return (`<C-Space>`):** Jump back to the pinned root directory at any time.
- **Accidental Close Protection:** Blocks `Ctrl+c` / `Ctrl+w` on pinned tabs using atomic `tab_close` with `tab.id` deduplication.
- **Deterministic Restore:** Restores pinned tabs in exact order (`1..N`) on startup without stealing focus or overwriting external instances (delta read-merge-write).

## Installation

```sh
ya pkg add eluisjonathann/yazi-plugins:pin-tabs
```

Or copy `pin-tabs.yazi/` into your Yazi `plugins/` directory.

## Setup

In `init.lua`:

```lua
require("pin-tabs"):setup()
```

In `keymap.toml`:

```toml
[[mgr.prepend_keymap]]
on = [ "t", "p" ]
run = "plugin pin-tabs -- toggle"
desc = "Pin/unpin current tab"

[[mgr.prepend_keymap]]
on = [ "t", "r" ]
run = "plugin pin-tabs -- rename"
desc = "Rename current tab"

[[mgr.prepend_keymap]]
on = "<C-Space>"
run = "plugin pin-tabs -- home"
desc = "Return to pinned root"
```
