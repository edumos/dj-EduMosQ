import Foundation

/// The page guests open on their phones. One self-contained file: no
/// libraries, nothing loaded from the internet. Everything that comes from
/// other people (titles, the event's name) is written as text, never as HTML.
enum GuestPage {
    static let html = template.replacingOccurrences(of: "/*WORDS*/", with: GuestWords.script)

    private static let template = #"""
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
.hint{color:var(--dim);font-size:14px;margin:8px 0 0}
.wide{display:block;width:100%}
.vote.right{border-color:var(--go);background:rgba(155,255,74,.16)}
.vote.wrong{border-color:#ff4d6a;opacity:.7}
#singbox{border-color:var(--hot);text-align:center}
#singline{font-size:26px;font-weight:700;line-height:1.25;color:#fff;min-height:66px}
#singnext{font-size:17px;margin-top:10px}
#clock{float:right;color:var(--hot);font-variant-numeric:tabular-nums}
#sea{position:fixed;left:0;top:0;right:0;bottom:0;z-index:10;background:#000;display:none;align-items:flex-end;justify-content:center;padding:24px;color:rgba(255,255,255,.55);font-size:14px}
a{color:var(--line)}
</style>
</head>
<body>
<h1 id="title">La fiesta</h1>
<div id="now"></div>

<section id="singbox" hidden>
<h2>¡Canta!</h2>
<div id="singline"></div>
<div id="singnext" class="hint"></div>
</section>

<section id="quizbox" hidden>
<h2><span id="clock"></span>¿Qué canción suena?</h2>
<div id="quiz"></div>
<div id="quiznote" class="hint"></div>
<div id="scores"></div>
</section>

<section id="pollbox" hidden>
<h2 id="polltitle">Vota la siguiente</h2>
<div id="poll"></div>
</section>

<section id="seabox" hidden>
<h2>Mar de luces</h2>
<button id="join" type="button" class="wide">Encender mi móvil con la música</button>
<p class="hint">Sube el brillo y levanta el móvil. La pantalla cambia de color con el ritmo: no lo uses si te molestan las luces que parpadean.</p>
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

<section>
<h2>Manda una foto a la pantalla</h2>
<input id="file" type="file" accept="image/*" hidden>
<button id="pick" type="button" class="wide">Elegir o hacer una foto</button>
<p class="hint">Sale en la pantalla cuando el DJ la apruebe.</p>
</section>

<section id="memorybox" hidden>
<h2>Recuerdo de la fiesta</h2>
<a href="/recuerdo">Ver las canciones, las fotos y los mensajes de la noche</a>
</section>

<div id="sea">Toca para salir</div>
<div id="note" role="status"></div>
<script>
/*WORDS*/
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
  var glow = null, offset = 0, best = null, seaOn = false, round = null, roundAt = 0, timer = null;
  try { document.getElementById('name').value = localStorage.getItem('name') || ''; } catch (e) {}
  function myName() {
    var name = document.getElementById('name').value;
    try { localStorage.setItem('name', name); } catch (e) {}
    return name;
  }
  var $ = function (x) { return document.getElementById(x); };

  function note(text, bad) {
    var box = $('note');
    box.textContent = t(text);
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
        if (r.ok) { done(); } else { note(r.error || t('No se pudo.'), true); }
      })
      .catch(function () { note(t('Sin conexión con la cabina.'), true); });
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
      var button = element('button', '', requested.indexOf(track.id) >= 0 ? t('Pedida') : t('Pedir'));
      button.type = 'button';
      button.disabled = requested.indexOf(track.id) >= 0;
      button.onclick = function () {
        send('/api/request', { track: track.id }, function () {
          requested.push(track.id);
          button.textContent = t('Pedida');
          button.disabled = true;
          note(t('¡Pedida! El DJ la verá.'));
        });
      };
      row.appendChild(words);
      row.appendChild(button);
      box.appendChild(row);
    });
    if (!tracks.length) { box.appendChild(element('div', 'row', t('No hay nada con ese nombre.'))); }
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
    $('polltitle').textContent = showPoll.battle ? t('¿Quién gana?') : t('Vota la siguiente');
    var total = options.reduce(function (sum, o) { return sum + o.votes; }, 0);
    var box = $('poll');
    box.textContent = '';
    options.forEach(function (option, index) {
      var button = element('button', 'vote' + (voted === index ? ' mine' : ''));
      button.type = 'button';
      var bar = element('i');
      bar.style.width = (total ? Math.round(100 * option.votes / total) : 0) + '%';
      button.appendChild(bar);
      button.appendChild(element('span', '', label(option) + '  (' + option.votes + ')'));
      button.onclick = function () { send('/api/vote', { option: index }, refresh); };
      box.appendChild(button);
    });
  }

  function label(option) {
    return option.artist ? option.title + ' · ' + option.artist : option.title;
  }

  // The quiz: four titles, one of them is what is playing.
  function showQuiz(quiz) {
    round = quiz;
    roundAt = Date.now();
    $('quizbox').hidden = !quiz;
    if (!quiz) { return; }
    var open = quiz.left !== undefined && quiz.left !== null;
    var answered = quiz.picked !== undefined && quiz.picked !== null;
    var box = $('quiz');
    box.textContent = '';
    quiz.options.forEach(function (option, index) {
      var style = 'vote';
      if (!open && index === quiz.correct) { style += ' right'; }
      else if (!open && index === quiz.picked) { style += ' wrong'; }
      else if (index === quiz.picked) { style += ' mine'; }
      var button = element('button', style);
      button.type = 'button';
      button.disabled = !open || answered;
      button.appendChild(element('span', '', label(option)));
      button.onclick = function () {
        send('/api/answer', { option: index, name: myName() }, refresh);
      };
      box.appendChild(button);
    });
    var words = '';
    if (open) { words = answered ? t('Respuesta enviada. ¡Suerte!') : t('Cuanto antes aciertes, más puntos.'); }
    else if (answered && quiz.picked === quiz.correct) { words = t('¡Correcto! +' + (quiz.points || 0) + ' puntos'); }
    else if (answered) { words = t('No era esa.'); }
    else { words = t('Se acabó el tiempo.'); }
    $('quiznote').textContent = words;
    var scores = $('scores');
    scores.textContent = '';
    (quiz.scores || []).forEach(function (score, place) {
      var row = element('div', 'row');
      row.appendChild(element('div', 't', (place + 1) + '. ' + score.name));
      row.appendChild(element('b', '', String(score.points)));
      scores.appendChild(row);
    });
    tickClock();
  }

  function tickClock() {
    var open = round && round.left !== undefined && round.left !== null;
    var left = open ? Math.max(0, Math.ceil(round.left - (Date.now() - roundAt) / 1000)) : null;
    $('clock').textContent = left === null ? '' : left + ' s';
  }
  setInterval(tickClock, 250);

  // Sea of lights: the screen glows in time with the music. The cabin says
  // when a beat falls on its clock; `offset` is how far this phone's clock is from it.
  function paint() {
    if (!seaOn) { return; }
    var now = Date.now() + offset;
    var colour = [34, 227, 255], level = 0.45 + 0.2 * Math.sin(now / 1400);
    if (glow && glow.colours && glow.colours.length) {
      colour = glow.colours[0];
      if (glow.beat && glow.every > 0) {
        var beats = (now - glow.beat) / glow.every;
        var whole = Math.floor(beats), through = beats - whole;
        var count = glow.colours.length;
        colour = glow.colours[((whole % count) + count) % count];
        // A soft swell on every beat, never a hard flash.
        level = 0.5 + 0.5 * (1 - through) * (1 - through);
      }
    }
    var red = colour[0] * level, green = colour[1] * level, blue = colour[2] * level;
    if (glow && glow.drop) {
      var since = now - glow.drop;
      if (since >= 0 && since < 1800) {
        // One burst of white that fades, when the track reaches full energy.
        var white = 1 - since / 1800;
        red += (255 - red) * white; green += (255 - green) * white; blue += (255 - blue) * white;
      }
    }
    $('sea').style.background = 'rgb(' + Math.round(red) + ',' + Math.round(green) + ',' + Math.round(blue) + ')';
    requestAnimationFrame(paint);
  }
  $('join').onclick = function () {
    seaOn = true;
    $('sea').style.display = 'flex';
    refresh();
    requestAnimationFrame(paint);
  };
  $('sea').onclick = function () {
    seaOn = false;
    $('sea').style.display = 'none';
  };

  // Photos are made small here, before they travel.
  function shrink(file, quality, done) {
    var address = URL.createObjectURL(file);
    var picture = new Image();
    picture.onload = function () {
      var scale = Math.min(1, 1280 / Math.max(picture.width, picture.height));
      var canvas = document.createElement('canvas');
      canvas.width = Math.max(1, Math.round(picture.width * scale));
      canvas.height = Math.max(1, Math.round(picture.height * scale));
      canvas.getContext('2d').drawImage(picture, 0, 0, canvas.width, canvas.height);
      URL.revokeObjectURL(address);
      canvas.toBlob(function (blob) {
        if (blob && blob.size > 560000 && quality > 0.4) { shrink(file, quality - 0.2, done); } else { done(blob); }
      }, 'image/jpeg', quality);
    };
    picture.onerror = function () { URL.revokeObjectURL(address); done(null); };
    picture.src = address;
  }
  $('pick').onclick = function () { $('file').click(); };
  $('file').onchange = function () {
    var file = $('file').files && $('file').files[0];
    $('file').value = '';
    if (!file) { return; }
    $('pick').disabled = true;
    shrink(file, 0.75, function (blob) {
      if (!blob || blob.size > 590000) {
        $('pick').disabled = false;
        note(t('Esa foto no se puede usar.'), true);
        return;
      }
      fetch('/api/photo?c=' + id + '&name=' + encodeURIComponent(myName()),
        { method: 'POST', headers: { 'Content-Type': 'image/jpeg' }, body: blob })
        .then(function (r) { return r.json(); })
        .then(function (r) {
          if (r.ok) { note(t('Foto enviada. Saldrá cuando el DJ la apruebe.')); } else { note(r.error || t('No se pudo.'), true); }
        })
        .catch(function () { note(t('Sin conexión con la cabina.'), true); })
        .then(function () { $('pick').disabled = false; });
    });
  };

  // The words of the song while the room sings: the line now, the one
  // after it, and the moment to change, on the cabin's clock.
  var singing = false, singTimer = null;
  function showSing(words) {
    clearTimeout(singTimer);
    singing = !!words;
    $('singbox').hidden = !words;
    if (!words) { return; }
    $('singline').textContent = words.line;
    $('singnext').textContent = words.next || '';
    if (words.next && words.at) {
      var wait = words.at - (Date.now() + offset);
      if (wait < 6000) {
        singTimer = setTimeout(function () {
          $('singline').textContent = words.next;
          $('singnext').textContent = '';
        }, Math.max(wait, 0));
      }
    }
  }

  function refresh() {
    var asked = Date.now();
    fetch('/api/state?c=' + id)
      .then(function (r) { return r.json(); })
      .then(function (state) {
        var back = Date.now(), trip = back - asked;
        // The quickest answers give the best idea of the cabin's clock.
        if (state.clock && (!best || trip <= best.trip || back - best.at > 30000)) {
          best = { trip: trip, at: back };
          offset = state.clock - (asked + back) / 2;
        }
        $('title').textContent = state.title || t('La fiesta');
        $('now').textContent = state.now ? t('Ahora suena: ') + state.now : '';
        requested = state.requested || [];
        showPoll.battle = !!state.battle;
        showPoll(state.poll || null, state.voted);
        showQuiz(state.quiz || null);
        glow = state.lights || null;
        $('seabox').hidden = !glow;
        if (!glow && seaOn) { $('sea').onclick(); }
        $('memorybox').hidden = !state.memory;
        var wasSinging = singing;
        showSing(state.sing || null);
        if (singing && !wasSinging) { window.scrollTo(0, 0); loop.soon(); }
      })
      .catch(function () {});
  }

  function loop() {
    clearTimeout(timer);
    refresh();
    // More often while something is against the clock.
    timer = setTimeout(loop, singing ? 1000 : seaOn || round ? 2000 : 4000);
  }
  // Switch to the quicker pace without asking again right now.
  loop.soon = function () {
    clearTimeout(timer);
    timer = setTimeout(loop, 1000);
  };

  var typing;
  $('q').addEventListener('input', function () {
    clearTimeout(typing);
    typing = setTimeout(search, 300);
  });
  $('send').onclick = function () {
    send('/api/message', { text: $('text').value, name: myName() }, function () {
      $('text').value = '';
      note(t('Enviado. Saldrá en pantalla cuando el DJ lo apruebe.'));
    });
  };
  loop();
  search();
})();
</script>
</body>
</html>
"""#
}
