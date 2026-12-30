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

**Funciones nuevas**

- [ ] Ecualizador de 10 bandas (botón EQ): cada banda se oye, sin chasquidos al
      moverlas; los ajustes se conservan al cerrar la app.
- [ ] Medir sala: pide permiso de micrófono, suena ruido unos segundos y deja
      una curva razonable. Al terminar, la música vuelve a sonar con normalidad
      (también con auriculares y con la Hercules conectada).
- [ ] Asistente de transición (botón Mezcla): la cuenta atrás coincide con las
      frases que oyes; "Entrar sola en la próxima frase" arranca a compás.
- [ ] Sesiones: graba una mezcla con REC, repítela desde Ajustes → Sesiones
      grabadas y comprueba que suena igual; prueba "Tomar el control".
- [ ] Aprender: los cuatro ejercicios se pueden completar y el medidor de
      desfase coincide con lo que oyes.
- [ ] Automix en modo DJ (Biblioteca → una playlist → Automix): el orden
      agrupa tempos y tonalidades y sube de energía; cada mezcla entra a
      compás al empezar una frase, cambia los graves a mitad y no se oyen dos
      bombos desfasados. Con stems activados, tampoco dos melodías a la vez.
      Comprueba también pistas de tempos muy distintos (fundido con filtro) y
      "Pasar a la siguiente".
- [ ] Interfaz HUD: al abrir, la secuencia de arranque dura unos dos segundos y
      deja paso a la cabina. El anillo de cada deck muestra las secciones de la
      pista, la aguja de posición, el compás y la frase; se lee bien a un metro.
- [ ] El anillo como plato: girarlo con el dedo mueve la pista (scratch) y al
      soltar sigue sonando; no se queda enganchado.
- [ ] Copiloto (barra superior): el mensaje coincide con lo que suena; "Entrar
      en la frase" arranca a compás y "Otra pista" abre la biblioteca.
- [ ] Modo actuación (barra inferior): solo quedan anillos, ondas, copiloto,
      transporte y crossfader; al salir vuelve todo.
- [ ] Voz del copiloto (Ajustes → Auriculares): con la Hercules o con split cue
      se oye solo en los auriculares, nunca por el máster ni en la grabación.
- [ ] En un iPad de 11 pulgadas todo cabe sin cortes (mezclador compacto).
- [ ] Pantalla del evento (botón Pantalla): la vista previa muestra visuales que
      siguen el compás; antes de cada subidón la pantalla se oscurece, cuenta
      4-3-2-1 y estalla en el golpe. Probar "Ver a pantalla completa".
- [ ] Con tele o proyector por HDMI (hub con HDMI, USB y carga) y por AirPlay:
      sale el show y no una copia del iPad, y el sonido sigue saliendo por la
      Hercules (Ajustes → "El sonido sale por").
- [ ] Plantillas: título y nombres en pantalla; Pastel, Brindis y Cuenta atrás
      aparecen y se van solos; la bocina suena si está activada.
- [ ] Fin de año: adelantar el reloj del iPad a las 23:58 del 31 y comprobar el
      reloj, los diez segundos finales, el saludo y que arranca el deck en espera.
- [ ] Fotos: elegir un álbum; cambian con cada frase y no hay tirones.
- [ ] Cámara: pide permiso, la imagen sale derecha y la música no se corta.
- [ ] Invitados: con dos móviles en la misma wifi, escanear el código, pedir una
      canción, votar y mandar un mensaje; nada sale en pantalla sin aprobarlo.
      Probar también con el iPad compartiendo su conexión.
- [ ] Coro: con una pista sonando, el aviso y la cuenta salen en pantalla, la
      música se hunde justo en el compás y vuelve al terminar. Probar el duelo,
      los cortes largos, una pista con archivo .lrc y cancelar a medias.
- [ ] Medidor de la sala: abrirlo corta el sonido solo un instante y la música
      sigue saliendo por la Hercules, el HDMI o AirPlay; la barra sube al cantar
      y no con el bombo.
- Comprobado en un iPad Pro M4 con Hercules Inpulse 300 y tele por AirPlay: al
  duplicar la pantalla el sonido se va a la tele aunque la app lo pida de
  vuelta; se recupera desconectando y volviendo a conectar el hub de la
  controladora, porque el sistema manda el sonido a lo último que se conecta.
- [ ] Sonido con AirPlay: al duplicar la pantalla en la tele, la música sigue
      saliendo por la controladora o el altavoz y no por la tele; probar
      también empezando con la tele ya conectada y con el ajuste desactivado.
- [ ] Mezcla como yo: grabar con REC tres o más mezclas hechas a mano; en el
      menú Automix aparece lo aprendido (duración, graves, filtro) y, con la
      opción activada, las mezclas automáticas duran lo mismo que las tuyas.
- [ ] Inglés: con el iPad en inglés sale todo en inglés, incluidos el manual y
      la voz del copiloto; con un móvil en inglés, la página de invitados y la
      de recuerdo también.
- [ ] A prueba de fiesta, silencio: dejar que un deck llegue al final con el
      otro parado; aviso a los 30 s, rescate a los 10 s (entra el otro deck con
      el crossfader). Repetir con el otro deck vacío (carga una pista) y con la
      biblioteca vacía (bucle). «Dejar que termine» lo evita.
- [ ] A prueba de fiesta, sonido: desconectar el hub en mitad de una pista y
      volver a conectarlo; recibir una llamada o una alarma. La música vuelve
      sola y el contador de recuperaciones sube.
- [ ] A prueba de fiesta, avisos: batería por debajo del 20 % sin cargar.
- [ ] Recorrido de bienvenida: sale en la primera apertura, hace parpadear los
      botones y se repite desde el engranaje. El ? de cada pantalla abre su
      capítulo.
- [ ] Letra en los móviles: con un .lrc y un coro en marcha, la letra sale en
      los móviles a la vez que en la tele; el mejor coro aparece en el recuerdo.
- [ ] Manual: engranaje → Manual; se abren los capítulos, el buscador encuentra
      temas y preguntas, y lo que dice coincide con lo que hace la app.
- [ ] Retraso de la tele: por AirPlay, ajustarlo hasta que los destellos y la
      cuenta atrás caigan con la música; el iPad no cambia.
- [ ] Fotos de invitados: mandar una foto desde iPhone y desde Android; llega a
      la lista del DJ, al aprobarla sale en pantalla y se queda en el muro.
- [ ] Mar de luces: con tres móviles, los colores cambian a la vez y con el
      ritmo; el estallido blanco coincide con el subidón.
- [ ] Adivina la canción: la pantalla oculta el título 20 s, los móviles
      responden, sale la correcta y el marcador suma entre rondas.
- [ ] Batalla de baile: votar dos bandos y cerrar; la pantalla anuncia quién gana.
- [ ] Recuerdo: activar la página, mostrar su código y abrirla en un móvil;
      salen las pistas, lo más pedido, los mensajes y las fotos.
- [ ] Vídeo para redes: se crea desde Ajustes → Grabación y se reproduce en
      Fotos con imagen y sonido.

**Hercules Inpulse 300**

- [ ] El iPad la reconoce (aparece en Ajustes → Controlador MIDI).
- [ ] Sale máster por la salida principal y pre-escucha por auriculares. Si la
      app se cierra al conectarla, desactiva "Usar la salida de auriculares de
      la interfaz" con la consola desconectada.
- [ ] Cada botón, fader y perilla hace lo que dice. Sentido del fader de tempo.
- [ ] Platos: scratch al tocar, empuje desde el borde, sensibilidad.
- [ ] Luces de play, cue, pads y auriculares.

## TestFlight desde GitHub

Para instalar la app en el iPad y publicarla sin un Mac reciente: GitHub la
compila con el Xcode actual, la firma con tu cuenta y la sube a TestFlight.
El flujo está en `.github/workflows/testflight.yml`. **Todavía no se ha
ejecutado nunca**: la primera vez puede pedir ajustes.

### Preparación (una sola vez)

1. **Cuenta.** Date de alta en el Apple Developer Program (99 USD al año).
2. **Identificador.** Elige el identificador de paquete, por ejemplo
   `com.tudominio.cabina`. No hace falta registrarlo a mano: lo hace el flujo.
3. **Clave de acceso.** En App Store Connect → Users and Access → Integrations
   → App Store Connect API → Team Keys → "+", con rol **Admin** (lo necesita
   para firmar). Descarga el archivo `.p8` (solo se puede una vez) y apunta el
   **Key ID** y el **Issuer ID**.
4. **Team ID.** En developer.apple.com → Membership details.
5. **GitHub.** En el repositorio → Settings → Secrets and variables → Actions:

   | Pestaña | Nombre | Valor |
   |---|---|---|
   | Secrets | `ASC_KEY_ID` | el Key ID |
   | Secrets | `ASC_ISSUER_ID` | el Issuer ID |
   | Secrets | `ASC_PRIVATE_KEY` | el contenido completo del `.p8`, con sus líneas BEGIN y END |
   | Secrets | `APPLE_TEAM_ID` | el Team ID |
   | Variables | `BUNDLE_ID` | el identificador del paso 2 |
   | Variables | `TESTER_GROUP` | opcional: nombre del grupo de testers (por defecto `Equipo`) |

6. **Primera ejecución.** Lanza el flujo (Actions → TestFlight → Run
   workflow). Registra el identificador y se detiene en "Check the App Store
   Connect app": es lo esperado, porque Apple no permite crear la ficha por
   API.
7. **Ficha de la app.** En appstoreconnect.apple.com → Apps → "+" → New App:
   plataforma iOS, el nombre, idioma español, el identificador (ya aparece en
   la lista) y un SKU cualquiera. Vuelve a lanzar el flujo.

La clave `.p8` da control sobre tu cuenta de desarrollador: pégala solo en
los Secrets de GitHub. No la subas al repositorio ni la envíes por chat o
correo, y guarda el archivo en un lugar seguro.

### Cada subida

1. En GitHub → Actions → TestFlight → Run workflow. Puedes indicar la versión
   visible; el número de compilación sube solo.
2. El flujo compila, firma y sube; espera a que Apple procese la compilación
   (de 5 a 30 minutos), la asigna al grupo de testers y pone como notas de
   prueba los cambios desde la subida anterior. Marca el commit con la
   etiqueta `testflight/<número>`.
3. La primera vez crea el grupo vacío: en App Store Connect → TestFlight →
   Equipo → Testers, añádete.
4. En el iPad, instala la app TestFlight desde el App Store, entra con tu
   Apple ID y descarga EduMosQ.

Las llamadas a App Store Connect las hace `Scripts/asc.py` (identificador,
espera, grupo y notas), con la misma clave y sin dependencias.

Si falla, el paso en rojo y su registro dicen por qué; lo más habitual la
primera vez es un secreto mal copiado, el rol de la clave o que el
identificador no coincida con el de la ficha.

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
3. Subir una compilación: con el flujo de TestFlight de GitHub (arriba), o en
   un Mac con Xcode actual: Product → Archive → Distribute App.
4. TestFlight: prueba tú y con algunos DJ antes de enviar a revisión.
5. Ficha de la tienda:
   - Capturas de iPad de 13" y de iPhone de 6,9".
   - Categoría: Música.
   - Privacidad: "No se recopilan datos". La app no se conecta a ningún
     servidor; lo declara `App/PrivacyInfo.xcprivacy`.
     El micrófono solo se usa para medir la sala y el audio no se guarda.
   - Cifrado: ninguno propio (ya declarado en `project.yml`).
   - URL de soporte y de política de privacidad: las pide Apple aunque no se
     recopile nada.
6. Enviar a revisión. Si mencionas la Hercules en la ficha, di "compatible
   con", sin usar su logotipo.

## Modelo de separación (stems con IA)

`App/Models/StemSeparator.mlpackage` es el modelo «4stems» de Spleeter (Deezer
Research, licencia MIT) convertido a Core ML con `Scripts/make-stems-model.py`,
que explica de dónde sale y comprueba que la red reconstruida responde igual
que la publicada. El aviso de licencia va en la app (engranaje → Stems →
Licencias). El 26-12-2026 el titular de la app comunicó que sus abogados
revisaron el uso del modelo y no ven problema.

- [ ] Stems con IA: cargar una canción con los dos interruptores activados;
      bajo «Todo» debe decir «IA» y los segundos que tardó. Apuntar el tiempo
      de la primera carga (prepara el modelo) y de las siguientes, y escuchar
      «Solo voz» y «Sin voz».
- [ ] Stems con IA y memoria: dos canciones largas a la vez sin que la app se
      cierre.
- [ ] Videos musicales: importar un MP4 y un MOV; deben analizarse y sonar
      como cualquier canción. Con la tele conectada, la imagen debe salir al
      dar Play, seguir al deck al cambiar el tempo, saltar a un cue y hacer un
      loop, y mezclarse con el crossfader cuando hay un video en cada deck.
      Mirar si la imagen va a la par del sonido y si el sonido sigue saliendo
      por la controladora o el altavoz, no por la tele.
- [ ] Karaoke (pestaña STEMS): la voz desaparece, la letra sale en la tele y
      en los móviles si hay un .lrc, y al tocarlo otra vez vuelve la voz.
- [ ] Mashup (pestaña STEMS): con stems en los dos decks, la voz de uno suena
      sobre la música del otro, a tempo; al tocarlo otra vez vuelven las dos
      canciones enteras. Mirar si los botones nuevos caben en el panel.
- [ ] Automix con stems en las dos canciones: la mezcla por capas no deja dos
      voces ni dos bajos a la vez y al terminar las dos canciones quedan enteras.
- [ ] Efectos al ritmo sobre el video, vídeo para redes con fotos de fondo y
      «Cargar sola la ganadora» en la votación.
- [ ] Aspectos (engranaje → Aspecto): los cinco se leen bien en todas las
      pantallas, los decks A y B se distinguen entre sí y de los avisos, la
      ventana se cierra al elegir y la música no se corta.
- [ ] Biblioteca: buscar «120-128», «#etiqueta» y un género; combinar los
      cuatro filtros; poner género y etiquetas a una pista; guardar una lista
      inteligente, cerrarla y abrirla, y ver que una pista nueva entra sola.
      Mirar si los géneros de los archivos se leen solos y si la barra de
      filtros cabe y no tapa la primera pista.
- [ ] Controladoras: la Hercules sigue con su mapeo tras actualizar (y con
      los cambios que tuviera). Asistente de mapeo de principio a fin; un
      fader que se sigue moviendo no se queda con el paso siguiente; invertir
      un fader; recorrido del plato. Los mapeos de Pioneer DDJ-FLX4 y DDJ-400,
      Numark Mixtrack Pro FX y Platinum FX y Reloop Ready y Buddy no se han
      probado en ningún aparato: hace falta alguien que tenga cada uno
      (nombre con que se presenta al iPad, sentido del tempo, plato, luces).
- [ ] Pide un set (Automix → «Pide un set…»): escribir y dictar varias
      frases y ver que «Lo que entendí» coincide; géneros de la biblioteca,
      «sin …» y un género que no existe; «Otra propuesta»; guardar como
      playlist. Tocarlo con un tiempo por canción (p. ej. 1:30): cambia a
      tiempo, en la frase y con mezcla corta, y la última suena entera. Con
      una biblioteca grande, mirar cuánto tarda «Armar el set».
- [ ] Repertorio de Automix («Variar las técnicas de mezcla»): escuchar al
      menos una mezcla de cada técnica nueva. Barrido de filtro: sin dos
      bajos a la vez. Redoble y entrada: el redoble va al compás, la subida
      del sampler no tapa, y la canción nueva entra justo en el golpe (ni
      antes ni después) y en su parte fuerte. Eco y corte: los ecos se oyen
      tras el corte y no queda eco ni EQ tocados al acabar. Tras cada mezcla
      el deck que salió recupera su efecto, su tamaño de loop y el slip. Ver
      que no repite técnica dos veces seguidas y cómo suena con tempos lejanos.
- [ ] Mezcla sobre un loop: el loop entra sin salto y al compás, la mezcla
      dura lo previsto aunque la canción se acabe, y al terminar el deck no
      queda en loop. Voz sobre la base nueva: se oye solo la voz vieja sobre
      la música nueva, sin dos bajos ni dos voces, y los stems vuelven a su
      sitio. Sonidos de transición: volumen frente a la música, que la
      subida acabe en el golpe, que no cansen; apagarlos con el interruptor.
- [ ] Carga y biblioteca rápidas: con stems activados, la pista queda lista
      al instante, la pestaña STEMS dice «Separando…» y los stems llegan
      solos sin corte ni salto, también con la pista sonando; cargar otra
      pista antes de que terminen no deja stems equivocados. Buscar y
      ordenar con la biblioteca completa: cada letra responde al momento y
      abrir la biblioteca no se queda parada. Carpeta vinculada de iCloud
      Drive: trae todo la primera vez (también lo que aún está en la nube),
      trae lo nuevo con «Buscar música nueva», no repite lo ya traído ni lo
      borrado, y sigue funcionando tras cerrar y abrir la app.

## Material de la tienda

En `docs/tienda/` está lo que pide App Store Connect, en borrador:

- `ficha.es.md` y `ficha.en.md`: nombre, subtítulo, texto promocional,
  descripción, palabras clave y notas para la revisión, dentro de los
  límites de caracteres.
- `privacidad.es.md` y `privacy.en.md`: política de privacidad para publicar
  en una URL.
- `capturas.md`: qué ocho capturas hacer, en qué tamaños y con qué texto.

El icono se dibuja con `Scripts/make-icon.py` (dos anillos de neón sobre una
onda). Quedan por decidir: nombre definitivo, precio, identificador de la app
y las URL de soporte y de privacidad.

## Borrador de la ficha (versión corta, anterior)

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
> - Ecualizador gráfico de 10 bandas que se ajusta solo a tu sala
> - Asistente de transición: te dice cuándo entrar y si las pistas encajan
> - Repite tus sesiones en los decks y aprende con ejercicios puntuados
> - Vídeos verticales de tus mezclas para compartir
> - Controladores MIDI, con mapeo para Hercules DJControl Inpulse 300
>
> Sin cuentas, sin anuncios y sin conexión: la app no recopila ningún dato.

Revisa cada línea contra lo que de verdad funcione tras las pruebas del
apartado 2 antes de publicarla.
