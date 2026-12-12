# code-preview.yazi

Previsualizador para archivos de texto y codigo fuente en la tercera columna con deteccion visual de archivos vacios (0 bytes).

## Comportamiento
- Si el archivo tiene 0 bytes (`cha.len == 0`), muestra un banner centrado indicando archivo vacio en lugar de dejar el panel en blanco.
- Si tiene contenido, delega el renderizado y el desplazamiento (`seek`) al previsualizador nativo `code` de Yazi.

## Configuracion
Registrado en `[plugin].prepend_previewers` dentro de `yazi.toml` para `text/*`, scripts y formatos de configuracion.
