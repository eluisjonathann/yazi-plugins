# smart-create.yazi

Creacion inteligente de carpetas y archivos desde un unico cuadro de entrada.

## Comportamiento
- Si el nombre no tiene extension o termina en `/` o `\`, crea una carpeta (incluyendo subcarpetas anidadas con `fs.create("dir_all", ...)`).
- Si el nombre incluye extension (`.md`, `.txt`, `.py`, etc.) y no termina en barra, crea las carpetas padre necesarias y el archivo regular.

## Atajo (`keymap.toml`)
- `a`: `plugin smart-create`
