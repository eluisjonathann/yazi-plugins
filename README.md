# yazi-plugins

Cross-platform Lua plugins for [Yazi File Manager](https://github.com/sxyazi/yazi) (`>= 26.x`), installable individually via `ya pkg`.

## Plugins

| Plugin | Description | Install |
| :--- | :--- | :--- |
| `pin-tabs.yazi` | FreeCommander-style persistent pinned tabs (`t p`, `t r`, `<C-Space>`), accidental close protection, and deterministic restore. | `ya pkg add eluisjonathann/yazi-plugins:pin-tabs` |
| `proportional-jump.yazi` | Jump 33% up/down respecting folder/file boundaries. | `ya pkg add eluisjonathann/yazi-plugins:proportional-jump` |
| `smart-create.yazi` | Centered create modal: creates a file if it has an extension, or a directory otherwise. | `ya pkg add eluisjonathann/yazi-plugins:smart-create` |
| `auto-refresh.yazi` | Event-driven throttled refresh (no stuck `1 left` background task) + `<F5>` hard refresh. | `ya pkg add eluisjonathann/yazi-plugins:auto-refresh` |
| `code-preview.yazi` | Code/text previewer with empty-file banner fallback. | `ya pkg add eluisjonathann/yazi-plugins:code-preview` |

## License

MIT License - see [LICENSE](LICENSE).
