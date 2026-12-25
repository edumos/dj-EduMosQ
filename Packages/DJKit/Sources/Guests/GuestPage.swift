/// The page guests open on their phones. One self-contained file: no
/// libraries, nothing loaded from the internet. Everything that comes from
/// other people (titles, the event's name) is written as text, never as HTML.
enum GuestPage {
    static let html = #"""
<!doctype html>
<html lang="es">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>La fiesta</title>
<style>
:root{--bg:#05070d;--panel:#0a1420;--line:#22e3ff;--hot:#ff3dd4;--go:#9bff4a;--text:#d9f4ff;--dim:#8aa9bd}
*{box-sizing:border-box}
body{margin:0;background:var(--bg);color:var(--text);font:16px/1.4 -apple-system,system-ui,sans-serif;padding:16px;max-width:560px;margin:0 auto}
h1{font-size:24px;margin:8px 0 2px;color:var(--line);letter-spacing:.5px}
h2{font-size:13px;letter-spacing:2px;text-transform:uppercase;color:var(--dim);margin:0 0 10px}
section{background:var(--panel);border:1px solid rgba(34,227,255,.35);padding:14px;margin:14px 0}
#now{color:var(--dim);min-height:22px}
input,button{font:inherit;color:inherit}
input{width:100%;padding:12px;background:#03060c;border:1px solid rgba(34,227,255,.4);border-radius:0}
button{padding:11px 14px;background:rgba(34,227,255,.1);border:1px solid var(--line);color:var(--line);font-weight:600;min-height:44px;cursor:pointer}
button:disabled{opacity:.45}
.row{display:flex;gap:10px;align-items:center;padding:9px 0;border-top:1px solid rgba(255,255,255,.07)}
.row:first-child{border-top:0}
.row .t{flex:1;min-width:0}
.row .t b{display:block;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.row .t span{color:var(--dim);font-size:14px}
.vote{display:block;width:100%;text-align:left;margin:8px 0;border-color:var(--hot);color:var(--text);background:rgba(255,61,212,.08);position:relative;overflow:hidden}
.vote.mine{border-color:var(--go)}
.vote i{position:absolute;left:0;top:0;bottom:0;background:rgba(255,61,212,.28);z-index:0}
.vote span{position:relative;z-index:1}
#note{position:fixed;left:16px;right:16px;bottom:16px;padding:12px;background:#0d2412;border:1px solid var(--go);color:var(--go);display:none;text-align:center}
#note.bad{background:#2a0d14;border-color:#ff4d6a;color:#ff8fa1}
.two{display:flex;gap:8px;margin-top:8px}
.two input:first-child{flex:0 0 34%}
</style>
</head>
<body>
<h1 id="title">La fiesta</h1>
<div id="now"></div>

<section id="pollbox" hidden>
<h2>Vota la siguiente</h2>
<div id="poll"></div>
</section>

<section>
<h2>Pide una canción</h2>
<label for="q" hidden>Buscar</label>
<input id="q" type="search" placeholder="Busca por título o artista" autocomplete="off" maxlength="60">
<div id="results"></div>
</section>

<section>
<h2>Manda un mensaje a la pantalla</h2>
<label for="text" hidden>Mensaje</label>
<input id="text" placeholder="¡Feliz cumple!" maxlength="80" autocomplete="off">
<div class="two">
<label for="name" hidden>Tu nombre</label>
<input id="name" placeholder="Tu nombre" maxlength="20" autocomplete="off">
<button id="send" type="button">Enviar</button>
</div>
</section>

<div id="note" role="status"></div>
<script>
(function () {
  var id = null;
  try { id = localStorage.getItem('guest'); } catch (e) {}
  if (!id || !/^[A-Za-z0-9]{8,40}$/.test(id)) {
    var bytes = new Uint8Array(12);
    (window.crypto || window.msCrypto).getRandomValues(bytes);
    id = Array.prototype.map.call(bytes, function (b) { return ('0' + b.toString(16)).slice(-2); }).join('');
    try { localStorage.setItem('guest', id); } catch (e) {}
  }
  var requested = [];
  var $ = function (x) { return document.getElementById(x); };

  function note(text, bad) {
    var box = $('note');
    box.textContent = text;
    box.className = bad ? 'bad' : '';
    box.style.display = 'block';
    clearTimeout(note.timer);
    note.timer = setTimeout(function () { box.style.display = 'none'; }, 3500);
  }

  function send(path, data, done) {
    data.c = id;
    fetch(path, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(data) })
      .then(function (r) { return r.json(); })
      .then(function (r) {
        if (r.ok) { done(); } else { note(r.error || 'No se pudo.', true); }
      })
      .catch(function () { note('Sin conexión con la cabina.', true); });
  }

  function element(tag, className, text) {
    var node = document.createElement(tag);
    if (className) { node.className = className; }
    if (text !== undefined) { node.textContent = text; }
    return node;
  }

  function showResults(tracks) {
    var box = $('results');
    box.textContent = '';
    tracks.forEach(function (track) {
      var row = element('div', 'row');
      var words = element('div', 't');
      words.appendChild(element('b', '', track.title));
      words.appendChild(element('span', '', track.artist));
      var button = element('button', '', requested.indexOf(track.id) >= 0 ? 'Pedida' : 'Pedir');
      button.type = 'button';
      button.disabled = requested.indexOf(track.id) >= 0;
      button.onclick = function () {
        send('/api/request', { track: track.id }, function () {
          requested.push(track.id);
          button.textContent = 'Pedida';
          button.disabled = true;
          note('¡Pedida! El DJ la verá.');
        });
      };
      row.appendChild(words);
      row.appendChild(button);
      box.appendChild(row);
    });
    if (!tracks.length) { box.appendChild(element('div', 'row', 'No hay nada con ese nombre.')); }
  }

  function search() {
    fetch('/api/search?q=' + encodeURIComponent($('q').value))
      .then(function (r) { return r.json(); })
      .then(function (r) { showResults(r.tracks || []); })
      .catch(function () {});
  }

  function showPoll(options, voted) {
    $('pollbox').hidden = !options;
    if (!options) { return; }
    var total = options.reduce(function (sum, o) { return sum + o.votes; }, 0);
    var box = $('poll');
    box.textContent = '';
    options.forEach(function (option, index) {
      var button = element('button', 'vote' + (voted === index ? ' mine' : ''));
      button.type = 'button';
      var bar = element('i');
      bar.style.width = (total ? Math.round(100 * option.votes / total) : 0) + '%';
      button.appendChild(bar);
      button.appendChild(element('span', '', option.title + ' · ' + option.artist + '  (' + option.votes + ')'));
      button.onclick = function () { send('/api/vote', { option: index }, refresh); };
      box.appendChild(button);
    });
  }

  function refresh() {
    fetch('/api/state?c=' + id)
      .then(function (r) { return r.json(); })
      .then(function (state) {
        $('title').textContent = state.title || 'La fiesta';
        $('now').textContent = state.now ? 'Ahora suena: ' + state.now : '';
        requested = state.requested || [];
        showPoll(state.poll || null, state.voted);
      })
      .catch(function () {});
  }

  var typing;
  $('q').addEventListener('input', function () {
    clearTimeout(typing);
    typing = setTimeout(search, 300);
  });
  $('send').onclick = function () {
    send('/api/message', { text: $('text').value, name: $('name').value }, function () {
      $('text').value = '';
      note('Enviado. Saldrá en pantalla cuando el DJ lo apruebe.');
    });
  };
  refresh();
  search();
  setInterval(refresh, 4000);
})();
</script>
</body>
</html>
"""#
}
