# proportional-jump.yazi

Salto vertical proporcional inteligente (33% por defecto) con deteccion de frontera entre carpetas y archivos y ajuste exacto a los extremos.

## Comportamiento
- Calcula saltos del 33% sobre el bloque activo (por ejemplo, en 90 canciones salta ~30 -> ~60 -> 90; en 1000 salta ~330 -> ~660 -> 1000).
- Nunca se detiene en la penultima ni en la segunda posicion: si el salto cae cerca del extremo, aterriza exactamente en el primero o en el ultimo elemento.
- Cuando una carpeta mezcla directorios arriba y archivos abajo, aterriza limpiamente en la frontera (primer archivo al bajar / bloque de carpetas al subir).

## Atajos (`keymap.toml`)
- `<C-Down>` / `<C-j>`: `plugin proportional-jump -- 33 down`
- `<C-Up>` / `<C-k>`: `plugin proportional-jump -- 33 up`
