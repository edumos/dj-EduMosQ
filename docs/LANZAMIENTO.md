# Lanzamiento

Qué falta para publicar la app y en qué orden. Hasta hoy el código solo se ha
compilado y probado de forma automática: nadie la ha oído ni tocado.

## 1. Primer arranque (Mac y iPad)

1. Instala Xcode y XcodeGen (`brew install xcodegen`).
2. En `project.yml` cambia `bundleIdPrefix` por tu dominio invertido y, si no
   se va a llamar Cabina, `name`, `CFBundleDisplayName` y el esquema.
3. `xcodegen generate`, abre `Cabina.xcodeproj` y elige tu equipo de firma.
4. Ejecuta en el iPad.

## 2. Pruebas en el dispositivo

Cada punto es algo que las pruebas automáticas no cubren. Anota lo que falle.

**Sonido**

- [ ] Ajustes → tono de prueba: se oye limpio. Apunta búfer y latencia.
- [ ] Cargar y reproducir MP3, M4A, WAV y FLAC, a 44,1 y 48 kHz.
- [ ] Sin cortes al mover controles, cambiar de app o bloquear la pantalla.
- [ ] Llamada entrante o alarma: la música se detiene y vuelve.
- [ ] Conectar y desconectar auriculares y Bluetooth mientras suena.

**Análisis** (con 20 pistas de las que conozcas BPM y tonalidad)

- [ ] BPM correcto, o a la mitad o al doble. Apunta los fallos.
- [ ] La rejilla de beats cae sobre los golpes al principio y al final.
- [ ] Tonalidad: compara con otra app.
- [ ] SYNC deja dos pistas a compás durante al menos un minuto.

**Tacto**

- [ ] Scratch sobre el waveform: respuesta, sonido al mover rápido y al soltar.
- [ ] Key lock a ±8 %: calidad con voces y con bombo.
- [ ] Loops de 1/16 a 32, loop roll, beat jump, hot cues.
- [ ] Los seis efectos, con el eco y la reverb apagándose solos.
- [ ] La pantalla cabe y se usa bien en horizontal, vertical y pantalla dividida;
      y en un iPhone.

**Biblioteca y grabación**

- [ ] Importar 50 pistas: el análisis en segundo plano termina y no molesta.
- [ ] Cerrar y abrir: siguen las pistas, playlists y hot cues.
- [ ] Grabar diez minutos y reproducir el archivo desde Archivos.
- [ ] Automix con una playlist de cinco pistas.
- [ ] Stems activados: tiempo de carga y memoria con pistas largas.

**Hercules Inpulse 300**

- [ ] El iPad la reconoce (aparece en Ajustes → Controlador MIDI).
- [ ] Sale máster por la salida principal y pre-escucha por auriculares. Si la
      app se cierra al conectarla, desactiva "Usar la salida de auriculares de
      la interfaz" con la consola desconectada.
- [ ] Cada botón, fader y perilla hace lo que dice. Sentido del fader de tempo.
- [ ] Platos: scratch al tocar, empuje desde el borde, sensibilidad.
- [ ] Luces de play, cue, pads y auriculares.

## 3. Decisiones tuyas antes de publicar

- **Nombre.** "Cabina" es provisional. Comprueba que esté libre en el App Store
  y que no choque con una marca registrada.
- **Precio y modelo**: gratis, de pago o con compras dentro de la app.
- **Idiomas.** Todo el texto está en español y escrito dentro del código. Para
  publicar en inglés hay que extraerlo a un catálogo de traducciones.
- **Stems de verdad** (voces, bajo, batería, resto): requieren un modelo de red
  neuronal con licencia que permita tu uso.
- **Icono.** El actual lo genera `Scripts/make-icon.py`; sirve para publicar,
  pero un diseñador lo haría mejor.

## 4. Publicación

1. Alta en el Apple Developer Program (99 USD al año).
2. En App Store Connect: crear la app con el mismo identificador de paquete.
3. En Xcode: Product → Archive → Distribute App → App Store Connect.
4. TestFlight: prueba tú y con algunos DJ antes de enviar a revisión.
5. Ficha de la tienda:
   - Capturas de iPad de 13" y de iPhone de 6,9".
   - Categoría: Música.
   - Privacidad: "No se recopilan datos". La app no se conecta a ningún
     servidor; lo declara `App/PrivacyInfo.xcprivacy`.
   - Cifrado: ninguno propio (ya declarado en `project.yml`).
   - URL de soporte y de política de privacidad: las pide Apple aunque no se
     recopile nada.
6. Enviar a revisión. Si mencionas la Hercules en la ficha, di "compatible
   con", sin usar su logotipo.

## Borrador de la ficha

> **Cabina — mezcla con dos decks**
>
> Dos decks, mezclador completo y tu música, en el iPad y el iPhone.
>
> - Waveforms a color con rejilla de beats, BPM y tonalidad automáticos
> - Sync, key lock, hot cues, loops, beat jump, slip y scratch
> - Ecualizador de tres bandas, filtro, seis efectos y sampler de ocho pads
> - Biblioteca con playlists, búsqueda y sugerencias de pistas compatibles
> - Automix: deja que una lista se mezcle sola
> - Pre-escucha por auriculares y grabación de la mezcla
> - Controladores MIDI, con mapeo para Hercules DJControl Inpulse 300
>
> Sin cuentas, sin anuncios y sin conexión: la app no recopila ningún dato.

Revisa cada línea contra lo que de verdad funcione tras las pruebas del
apartado 2 antes de publicarla.
