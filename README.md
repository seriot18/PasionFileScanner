# Pasión File Scanner

Fuente TWAIN virtual para Windows x86, orientada a aplicaciones de captura C# de 32 bits.

## Funciones incorporadas en esta primera implementación

- Identidad TWAIN visible como **Pasion File Scanner**.
- Selector nativo de Windows con selección múltiple.
- Filtros para JPG/JPEG, PNG, BMP y TIFF.
- Cola de archivos seleccionados para entregarlos al host como páginas de un alimentador virtual.
- MSI x86 con instalación bajo `%WINDIR%\twain_32\PasionFileScanner` y desinstalación mediante Windows Installer.

## Compilación

GitHub Actions descarga el ejemplo oficial de TWAIN Working Group, aplica las adaptaciones de este repositorio, compila la fuente de 32 bits y empaqueta sus dependencias en un MSI.

- Código de adaptación: `scripts/Apply-PasionPatch.ps1`
- Definición del instalador: `installer/PasionFileScanner.wxs`
- Flujo de compilación: `.github/workflows/build-x86.yml`

## Aviso de pruebas

Esta es una primera versión de integración y requiere validación en una aplicación TWAIN real de 32 bits. En particular, deben probarse la selección múltiple, las transferencias consecutivas, la cancelación del selector, la carga de TIFF multipágina y la desinstalación. La implementación actual carga cada archivo TIFF como una imagen; el soporte de páginas internas de un TIFF multipágina todavía no está implementado.

El MSI solo debe considerarse candidato de prueba cuando el flujo de GitHub Actions termine correctamente. No se afirma compatibilidad universal con todos los hosts TWAIN.

## Base de terceros

La base técnica es el ejemplo de fuente TWAIN:
https://github.com/twain/twain-samples/tree/master/TWAIN-Samples/Twain_DS_sample01

Se conservan los avisos y términos de licencia de sus componentes. Esta adaptación es independiente de TwainImporterPro y no modifica ni elimina licencias de terceros.
