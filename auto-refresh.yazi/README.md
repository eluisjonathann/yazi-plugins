# auto-refresh.yazi

Refresco automatico ligero de la carpeta activa en segundo plano para reflejar cambios externos sin bloquear la interfaz ni consultar unidades cloud.

## Comportamiento
- Ejecuta `refresh` cada `interval` segundos (por defecto 8 s en `init.lua`).
- Se pausa automaticamente en unidades de nube o red (`G:`, `H:`, `\\`) para evitar bloqueos y trafico innecesario.
- Se pausa durante seleccion visual activa (`mode.is_visual`) para no interrumpir selecciones.

## Activacion
En `init.lua`:
```lua
require("auto-refresh"):setup({ interval = 8 })
```
