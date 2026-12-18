# Pasión File Scanner

Proyecto para desarrollar una fuente TWAIN virtual de 32 bits para Windows, destinada a aplicaciones anfitrionas C#.

## Objetivo funcional

- Seleccionar archivos locales JPG/JPEG, PNG, BMP y TIFF.
- Permitir selección múltiple.
- Transferir páginas a la aplicación anfitriona mediante TWAIN.
- Mantener TIFF multipágina como una secuencia de páginas cuando corresponda.
- Distribuir la fuente mediante un instalador MSI x86 y ofrecer desinstalación.

## Estado actual

Este repositorio acaba de iniciar. **Todavía no contiene una fuente TWAIN propia terminada ni un MSI listo para instalar.** No descargues ni instales ningún artefacto de CI como versión final hasta que se haya validado la enumeración TWAIN, la apertura, la transferencia de imágenes y la desinstalación en Windows x86.

## Base técnica

Se está evaluando el ejemplo oficial de fuente virtual TWAIN:
https://github.com/twain/twain-samples/tree/master/TWAIN-Samples/Twain_DS_sample01

El ejemplo oficial es una base de referencia, no el producto Pasión File Scanner. Su código y dependencias mantienen sus licencias y avisos originales. La adaptación deberá implementar el selector de archivos y validar la transferencia real en una aplicación anfitriona de 32 bits.

## Compilación

El flujo de GitHub Actions intenta preparar una compilación x86 de la fuente de referencia para comprobar la cadena de herramientas. Un artefacto de esa compilación no equivale al MSI final ni acredita compatibilidad con todas las aplicaciones TWAIN.
