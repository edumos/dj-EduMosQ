import Foundation

/// The guests' pages in English. The pages are written in Spanish; a guest
/// whose phone is in any other language gets these words instead, swapped in
/// by the page itself, which also translates the answers of the booth.
public enum GuestWords {
    /// Spanish text → English text.
    public static let english: [String: String] = [
        "La fiesta": "The party",
        "¿Qué canción suena?": "Which song is playing?",
        "Vota la siguiente": "Vote for the next one",
        "Mar de luces": "Sea of lights",
        "Encender mi móvil con la música": "Light up my phone with the music",
        "Sube el brillo y levanta el móvil. La pantalla cambia de color con el ritmo: no lo uses si te molestan las luces que parpadean.": "Turn the brightness up and hold your phone high. The screen changes colour with the beat: do not use it if flashing lights bother you.",
        "Pide una canción": "Request a song",
        "Buscar": "Search",
        "Busca por título o artista": "Search by title or artist",
        "Manda un mensaje a la pantalla": "Send a message to the screen",
        "Mensaje": "Message",
        "¡Feliz cumple!": "Happy birthday!",
        "Tu nombre": "Your name",
        "Enviar": "Send",
        "Manda una foto a la pantalla": "Send a photo to the screen",
        "Elegir o hacer una foto": "Choose or take a photo",
        "Sale en la pantalla cuando el DJ la apruebe.": "It shows on the screen once the DJ approves it.",
        "Recuerdo de la fiesta": "Party memories",
        "Ver las canciones, las fotos y los mensajes de la noche": "See the night's songs, photos and messages",
        "Toca para salir": "Tap to leave",
        "No se pudo.": "That did not work.",
        "Sin conexión con la cabina.": "No connection to the DJ booth.",
        "Pedida": "Requested",
        "Pedir": "Request",
        "¡Pedida! El DJ la verá.": "Requested! The DJ will see it.",
        "No hay nada con ese nombre.": "Nothing with that name.",
        "¿Quién gana?": "Who wins?",
        "Respuesta enviada. ¡Suerte!": "Answer sent. Good luck!",
        "Cuanto antes aciertes, más puntos.": "The sooner you get it right, the more points.",
        "No era esa.": "That was not it.",
        "Se acabó el tiempo.": "Time is up.",
        "Esa foto no se puede usar.": "That photo cannot be used.",
        "Foto enviada. Saldrá cuando el DJ la apruebe.": "Photo sent. It will show once the DJ approves it.",
        "Ahora suena: ": "Now playing: ",
        "Enviado. Saldrá en pantalla cuando el DJ lo apruebe.": "Sent. It will show on the screen once the DJ approves it.",
        "Hay demasiada gente conectada. Prueba más tarde.": "Too many people are connected. Try again later.",
        "Esa canción ya no está en la lista.": "That song is no longer on the list.",
        "Ya la habías pedido.": "You had already requested it.",
        "La lista de peticiones está llena.": "The request list is full.",
        "Ahora no hay votación.": "There is no vote right now.",
        "Esa opción no existe.": "That option does not exist.",
        "Escribe algo primero.": "Write something first.",
        "Espera un momento antes de mandar otro mensaje.": "Wait a moment before sending another message.",
        "Hay muchos mensajes en cola. Prueba en un rato.": "Many messages are waiting. Try again in a while.",
        "Espera un momento antes de mandar otra foto.": "Wait a moment before sending another photo.",
        "Hay muchas fotos en cola. Prueba en un rato.": "Many photos are waiting. Try again in a while.",
        "Ahora no hay ninguna ronda.": "There is no round right now.",
        "Ya habías respondido.": "You had already answered.",
        "Petición no válida.": "Invalid request.",
        "Guarda esta página o haz capturas antes de irte: solo funciona mientras sigas en la wifi de la fiesta.": "Save this page or take screenshots before you leave: it only works while you are on the party's Wi-Fi.",
        "Fotos": "Photos",
        "Mantén pulsada una foto para guardarla.": "Press and hold a photo to save it.",
        "Lo que sonó": "What was played",
        "Las más pedidas": "Most requested",
        "Adivina la canción": "Guess the song",
        "Mensajes": "Messages",
        "Volver a la fiesta": "Back to the party",
        "No se pudo cargar el recuerdo": "The memories could not be loaded",
        "Foto ": "Photo ",
        " puntos": " points",
        "¡Canta!": "Sing!",
        "El coro de la noche": "The night's best sing-along",
    ]

    /// Texts with a number in them: a pattern and what replaces it.
    static let patterns: [(String, String)] = [
        (#"^Ya pediste (\d+) canciones\. ¡Deja algo para los demás!$"#, "You already requested $1 songs. Leave some for the others!"),
        (#"^Ya mandaste (\d+) fotos\. ¡Deja sitio a los demás!$"#, "You already sent $1 photos. Leave room for the others!"),
        (#"^¡Correcto! \+(\d+) puntos$"#, "Correct! +$1 points"),
    ]

    /// The script that puts a page in the guest's language. Defines `t(text)`
    /// for the texts the page writes later.
    static let script: String = {
        let options: JSONSerialization.WritingOptions = [.sortedKeys, .withoutEscapingSlashes]
        let data = (try? JSONSerialization.data(withJSONObject: english, options: options)) ?? Data("{}".utf8)
        // Inside a script element, nothing may look like its closing tag.
        let words = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "</", with: "<\\/")
        let rules = patterns.map { "[/\($0.0)/, '\($0.1)']" }.joined(separator: ", ")
        return """
        var EN = \(words);
        var RULES = [\(rules)];
        var english = !/^es/i.test(navigator.language || 'es');
        function t(text) {
          if (!english || typeof text !== 'string') { return text; }
          if (Object.prototype.hasOwnProperty.call(EN, text)) { return EN[text]; }
          for (var i = 0; i < RULES.length; i += 1) {
            if (RULES[i][0].test(text)) { return text.replace(RULES[i][0], RULES[i][1]); }
          }
          return text;
        }
        (function () {
          if (!english) { return; }
          document.documentElement.lang = 'en';
          document.title = t(document.title);
          var walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT, null, false);
          var nodes = [], node;
          while ((node = walker.nextNode())) { nodes.push(node); }
          nodes.forEach(function (one) {
            var words = one.nodeValue.trim();
            if (words && one.parentNode.nodeName !== 'SCRIPT' && Object.prototype.hasOwnProperty.call(EN, words)) {
              one.nodeValue = EN[words];
            }
          });
          Array.prototype.forEach.call(document.querySelectorAll('[placeholder]'), function (field) {
            field.placeholder = t(field.placeholder);
          });
        })();
        """
    }()
}
