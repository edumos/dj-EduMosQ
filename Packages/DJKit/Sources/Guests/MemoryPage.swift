import Foundation

/// The page guests take home at the end: what was played, what they asked
/// for, the messages and the photos. Self-contained like the party page, and
/// everything that comes from people is written as text, never as HTML.
enum MemoryPage {
    static let html = template.replacingOccurrences(of: "/*WORDS*/", with: GuestWords.script)

    private static let template = #"""
<!doctype html>
<html lang="es">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Recuerdo de la fiesta</title>
<style>
:root{--bg:#05070d;--panel:#0a1420;--line:#22e3ff;--hot:#ff3dd4;--text:#d9f4ff;--dim:#8aa9bd}
*{box-sizing:border-box}
body{margin:0 auto;background:var(--bg);color:var(--text);font:16px/1.45 -apple-system,system-ui,sans-serif;padding:16px;max-width:640px}
h1{font-size:26px;margin:8px 0 2px;color:var(--line)}
h2{font-size:13px;letter-spacing:2px;text-transform:uppercase;color:var(--dim);margin:0 0 10px}
p{color:var(--dim);margin:4px 0 0}
section{background:var(--panel);border:1px solid rgba(34,227,255,.35);padding:14px;margin:14px 0}
ol,ul{margin:0;padding-left:26px}
li{padding:4px 0}
li b{color:var(--hot);font-weight:600;margin-left:6px}
#photos{display:grid;grid-template-columns:1fr 1fr;gap:8px}
#photos img{width:100%;display:block;background:#03060c}
a{color:var(--line)}
</style>
</head>
<body>
<h1 id="title">Recuerdo de la fiesta</h1>
<p>Guarda esta página o haz capturas antes de irte: solo funciona mientras sigas en la wifi de la fiesta.</p>

<section id="photobox" hidden>
<h2>Fotos</h2>
<div id="photos"></div>
<p>Mantén pulsada una foto para guardarla.</p>
</section>

<section id="playedbox" hidden>
<h2>Lo que sonó</h2>
<ol id="played"></ol>
</section>

<section id="requestedbox" hidden>
<h2>Las más pedidas</h2>
<ol id="requested"></ol>
</section>

<section id="chorusbox" hidden>
<h2>El coro de la noche</h2>
<p id="chorus"></p>
</section>

<section id="scorebox" hidden>
<h2>Adivina la canción</h2>
<ol id="scores"></ol>
</section>

<section id="messagebox" hidden>
<h2>Mensajes</h2>
<ul id="messages"></ul>
</section>

<p><a href="/">Volver a la fiesta</a></p>
<script>
/*WORDS*/
(function () {
  var $ = function (x) { return document.getElementById(x); };

  function fill(box, list, items, extra) {
    $(box).hidden = !items.length;
    var target = $(list);
    target.textContent = '';
    items.forEach(function (item) {
      var line = document.createElement('li');
      line.textContent = extra ? item.name : item;
      if (extra) {
        var count = document.createElement('b');
        count.textContent = extra(item.points);
        line.appendChild(count);
      }
      target.appendChild(line);
    });
  }

  fetch('/api/memory')
    .then(function (r) { return r.json(); })
    .then(function (memory) {
      $('title').textContent = memory.title || t('Recuerdo de la fiesta');
      fill('playedbox', 'played', memory.played || []);
      fill('requestedbox', 'requested', memory.requested || [], function (n) { return '×' + n; });
      fill('scorebox', 'scores', memory.scores || [], function (n) { return n + t(' puntos'); });
      fill('messagebox', 'messages', memory.messages || []);
      $('chorusbox').hidden = !memory.chorus;
      if (memory.chorus) {
        $('chorus').textContent = memory.chorus.points + ' / 100' + (memory.chorus.name ? ' · ' + memory.chorus.name : '');
      }
      var count = Math.min(memory.photos || 0, 200);
      $('photobox').hidden = !count;
      for (var index = 0; index < count; index += 1) {
        var picture = document.createElement('img');
        picture.loading = 'lazy';
        picture.alt = t('Foto ') + (index + 1);
        picture.src = '/photo/' + index;
        $('photos').appendChild(picture);
      }
    })
    .catch(function () {
      $('title').textContent = t('No se pudo cargar el recuerdo');
    });
})();
</script>
</body>
</html>
"""#
}
