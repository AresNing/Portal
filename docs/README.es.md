# Portal

[English](../README.md) · [简体中文](README.zh-Hans.md) · [繁體中文](README.zh-Hant.md) · [繁體香港](README.zh-HK.md) · [日本語](README.ja.md) · [한국어](README.ko.md) · [Español](README.es.md)

Mantén a la vista una compilación o una diapositiva. Portal muestra una región de una ventana en un panel flotante y lo despliega cuando detecta un cambio importante.

![Portal](library.png)

## [Descarga](https://github.com/AresNing/Portal/releases/latest) · Apple Silicon · macOS 14+

Descarga el ZIP arm64 y SHA256SUMS. Ejecuta el comando en la carpeta de descargas. Tras verificar el archivo, descomprímelo y mueve Portal a Aplicaciones.

```sh
shasum -a 256 -c SHA256SUMS
```

Esta versión tiene firma ad hoc y no está notarizada por Apple. macOS puede bloquearla. Permite la grabación de pantalla en Ajustes del Sistema y reinicia Portal si se solicita.

## Portal

- **⌃⌥P** Selecciona un área dentro de una sola ventana. Pulsa Retorno para confirmar o Esc para cancelar.
- **⌃⌥A** Busca paneles, crea grupos o muestra todo el grupo.
- **⌃⌥,** Abre los ajustes para cambiar o restablecer atajos. Dentro de Portal también funciona ⌘,.

Pulsa el ojo y repliega el panel. Un cambio importante durante unos 350 ms genera una sola alerta. Vuelve a pulsar para vigilar de nuevo. Arrastra la esquina inferior derecha para ajustar el tamaño.

**Versión en desarrollo. Procesamiento local en memoria, sin audio ni subidas. La vigilancia continúa al ocultar y se cancela al congelar. Los espejos de una ventana comparten captura. Sin demanda normal se solicita detenerla tras un segundo. El puntero puede activar una vista previa. El espejo sigue la ventana al cambiar de pestaña. Usa el menú contextual para volver a vincularlo. Al salir se borran los espejos y grupos.**

[Build & CI](RELEASING.md) · [Issues](https://github.com/AresNing/Portal/issues)
