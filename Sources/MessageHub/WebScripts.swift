import Foundation

/// JavaScript vstreknutý do WhatsApp Web a Facebook Messages.
/// Webové rozhrania nemajú oficiálne API, takže selektory sú „best effort“
/// a môžu sa po zmene stránky zo strany Meta rozbiť (treba ich upraviť tu).
enum JS {

    // Spoločná časť: náhrada Notification API (notifikácie idú do macOS) + pomocné funkcie
    static let shim = #"""
    (function(){
      if (window.__hubShim) return; window.__hubShim = true;
      window.__hubPost = function(o){ try { window.webkit.messageHandlers.hub.postMessage(o); } catch(e){} };
      window.__hubTxt = function(el){ return ((el && (el.innerText || el.textContent)) || '').trim(); };
      function HubNotification(title, opts){
        window.__hubPost({type:'notification', title:String(title||''), body:String((opts && opts.body)||'')});
        this.close = function(){}; this.addEventListener = function(){}; this.removeEventListener = function(){}; this.onclick = null;
      }
      HubNotification.permission = 'granted';
      HubNotification.requestPermission = function(cb){ if (typeof cb === 'function') cb('granted'); return Promise.resolve('granted'); };
      try { Object.defineProperty(window, 'Notification', {value: HubNotification, configurable: true, writable: true}); }
      catch(e){ window.Notification = HubNotification; }
      window.__hubClick = function(el){
        ['mousedown','mouseup','click'].forEach(function(t){
          el.dispatchEvent(new MouseEvent(t, {bubbles:true, cancelable:true, view:window}));
        });
      };
      window.__hubInsertInto = function(box, text){
        box.focus();
        document.execCommand('selectAll', false, null);
        document.execCommand('delete', false, null);
        var parts = String(text).split('\n');
        for (var i = 0; i < parts.length; i++){
          if (i > 0) document.execCommand('insertLineBreak', false, null);
          if (parts[i]) document.execCommand('insertText', false, parts[i]);
        }
        box.dispatchEvent(new InputEvent('input', {bubbles:true}));
      };
      // príloha podľa ikony (data-icon) – WhatsApp pri nich nezobrazuje text
      window.__hubAttachLabel = function(root){
        var ics = root.querySelectorAll('[data-icon]');
        for (var i = 0; i < ics.length; i++){
          var d = (ics[i].getAttribute('data-icon') || '').toLowerCase();
          if (/contact|vcard|user-card/.test(d)) return '👤 Kontakt';
          if (/sticker/.test(d)) return 'Nálepka';
          if (/gif/.test(d)) return 'GIF';
          if (/ptt|audio|voice|mic/.test(d)) return '🎤 Hlasová správa';
          if (/video|camera-video/.test(d)) return '🎥 Video';
          if (/image|photo|camera/.test(d)) return '📷 Fotka';
          if (/location|pin|map/.test(d)) return '📍 Poloha';
          if (/doc|file|pdf|attach|clip/.test(d)) return '📄 Dokument';
          if (/poll/.test(d)) return 'Anketa';
        }
        return '';
      };
      // správa vyzerá ako skupinová, ak ukazovateľ náhľadu má tvar „Meno: text“
      window.__hubGroupish = function(preview){ return /^[^:\n]{1,30}:\s/.test(preview) && !/^(You|Ty|Vy|Ja|Du|Tu)\s*:/i.test(preview); };
    })();
    """#

    // MARK: WhatsApp Web
    static let whatsapp = #"""
    (function(){
      if (window.__hubWA) return; window.__hubWA = true;
      var txt = window.__hubTxt;
      function rows(){
        var r = document.querySelectorAll('#pane-side [role="listitem"]');
        if (!r.length) r = document.querySelectorAll('#pane-side [role="row"]');
        return Array.prototype.slice.call(r);
      }
      function unreadOf(row){
        var els = row.querySelectorAll('[aria-label]');
        for (var i = 0; i < els.length; i++){
          var t = txt(els[i]);
          if (/^\d{1,3}$/.test(t)) return parseInt(t, 10);
        }
        for (var j = 0; j < els.length; j++){
          if (/unread|nepre[cč][ií]t|nečít/i.test(els[j].getAttribute('aria-label') || '')) return 1;
        }
        return 0;
      }
      var timeRe = /^(\d{1,2}[:.]\d{2}(\s?[AP]M)?|yesterday|včera|today|dnes|pondelok|utorok|streda|štvrtok|piatok|sobota|nedeľa|monday|tuesday|wednesday|thursday|friday|saturday|sunday|\d{1,2}[\/.]\s?\d{1,2}[\/.]?\s?\d{0,4})$/i;
      function scan(){
        var out = [];
        rows().forEach(function(row){
          var nameEl = row.querySelector('span[title]');
          var name = nameEl ? (nameEl.getAttribute('title') || '').trim() : '';
          if (!name) return;
          var lines = (row.innerText || '').split(/\n+/).map(function(s){ return s.trim(); }).filter(Boolean);
          var time = '';
          var cand = [];
          lines.forEach(function(l){
            if (l === name) return;
            if (timeRe.test(l)) { if (!time) time = l; return; }
            if (/^\d{1,3}$/.test(l)) return;
            cand.push(l);
          });
          // samostatný riadok „Meno:“ = odosielateľ v skupine (správa je zvyčajne príloha)
          var sender = '';
          var rest = [];
          cand.forEach(function(l){
            if (/^[^:\n]{1,40}:$/.test(l) && !sender) sender = l.replace(/:$/, ''); else rest.push(l);
          });
          var preview = rest.sort(function(a, b){ return b.length - a.length; })[0] || '';
          var attach = window.__hubAttachLabel(row);
          if (!preview) preview = attach || '[príloha]';
          else if (attach && preview.length < 3) preview = attach;
          var fromMe = !!row.querySelector('span[data-icon^="msg-"]');
          var recent = /^\d{1,2}[:.]\d{2}(\s?[AP]M)?$/i.test(time);
          var isGroup = !!sender || !!row.querySelector('[data-icon*="group"]') || window.__hubGroupish(preview);
          if (sender) preview = sender + ': ' + preview;
          out.push({name:name, preview:preview, unread:unreadOf(row), fromMe:fromMe, recent:recent,
                    group: isGroup});
        });
        return out.slice(0, 40);
      }
      function post(){ window.__hubPost({type:'state', title:document.title, chats:scan()}); }
      setInterval(post, 4000);
      setTimeout(post, 1500);

      window.hubOpenChat = function(name){
        var rs = rows();
        for (var i = 0; i < rs.length; i++){
          var el = rs[i].querySelector('span[title]');
          if (el && (el.getAttribute('title') || '').trim() === name){ window.__hubClick(rs[i]); return true; }
        }
        return false;
      };
      window.hubReadThread = function(){
        var main = document.querySelector('#main');
        if (!main) return JSON.stringify({ok:false});
        var nodes = Array.prototype.slice.call(main.querySelectorAll('.message-in, .message-out')).slice(-16);
        var lines = [], names = {};
        nodes.forEach(function(n){
          var out = n.classList.contains('message-out');
          var parts = Array.prototype.slice.call(n.querySelectorAll('span.selectable-text')).map(function(s){ return txt(s); }).filter(Boolean);
          var t = parts.join('\n');
          if (!t){
            var lab = window.__hubAttachLabel(n);
            var raw = txt(n).split(/\n+/).filter(function(x){ return x && !/^\d{1,2}[:.]\d{2}/.test(x); }).slice(0, 2).join(' · ');
            t = lab ? (raw ? lab + ' (' + raw.slice(0, 80) + ')' : lab) : (raw ? '[príloha] ' + raw.slice(0, 80) : '[príloha]');
          }
          var sender = null;
          var cp = n.querySelector('[data-pre-plain-text]');
          if (cp){
            var m = (cp.getAttribute('data-pre-plain-text') || '').match(/\]\s*(.*?):\s*$/);
            if (m){ sender = m[1]; if (!out) names[m[1]] = 1; }
          }
          var imgs = [];
          try {
            Array.prototype.slice.call(n.querySelectorAll('img[src^="blob:"]')).slice(0, 2).forEach(function(im){
              if (!im.complete || !im.naturalWidth || im.naturalWidth < 80) return;
              var k = Math.min(1, 900 / Math.max(im.naturalWidth, im.naturalHeight));
              var cv = document.createElement('canvas');
              cv.width = Math.round(im.naturalWidth * k); cv.height = Math.round(im.naturalHeight * k);
              cv.getContext('2d').drawImage(im, 0, 0, cv.width, cv.height);
              imgs.push(cv.toDataURL('image/jpeg', 0.8));
            });
          } catch(e){}
          if (imgs.length && /^\[?príloha|^📷|^📄|^👤/.test(t) && !parts.length) t = t.indexOf('📷') === 0 ? '' : t;
          lines.push({out:out, text:t, sender:sender, images:imgs});
        });
        return JSON.stringify({ok:true, lines:lines, group:Object.keys(names).length > 1});
      };
      window.hubInsert = function(text){
        var box = document.querySelector('footer [contenteditable="true"]') || document.querySelector('#main [contenteditable="true"]');
        if (!box) return 'nobox';
        window.__hubInsertInto(box, text);
        return 'ok';
      };
      window.hubClickSend = function(){
        var ic = document.querySelector('footer span[data-icon="send"], footer [data-icon="wds-ic-send-filled"], footer [aria-label="Send"], footer [aria-label="Odoslať"]');
        if (!ic) return false;
        window.__hubClick(ic.closest('button') || ic);
        return true;
      };
    })();
    """#

    // MARK: Facebook Messages (nástupca messenger.com)
    static let messenger = #"""
    (function(){
      if (window.__hubFB) return; window.__hubFB = true;
      var txt = window.__hubTxt;
      function rows(){
        var seen = {}, out = [];
        Array.prototype.slice.call(document.querySelectorAll('a[href*="/t/"]')).forEach(function(a){
          var h = a.getAttribute('href');
          if (!/\/t\/[^\/]+/.test(h) || seen[h]) return;
          if (a.closest('div[role="main"]')) return;
          seen[h] = 1; out.push(a);
        });
        return out;
      }
      function leaves(row){
        return Array.prototype.slice.call(row.querySelectorAll('span')).filter(function(s){
          return s.children.length === 0 && txt(s) && txt(s) !== '·';
        });
      }
      var meRe = /^(You|Ty|Vy|Ja|Du|Tu)\s*:/i;
      var recentRe = /^(\d+\s?(s|m|min|h|hr|hod|min\.)\b|now|teraz|práve|just now)/i;
      function scan(){
        var out = [];
        rows().forEach(function(row){
          var ls = leaves(row);
          if (ls.length < 1) return;
          var name = txt(ls[0]);
          var rest = ls.slice(1);
          var preview = '', previewEl = null, time = '';
          rest.forEach(function(el){
            var t = txt(el);
            if (/^\d+\s?\S{0,4}$/.test(t) && t.length < 8) { if (!time) time = t; return; }
            if (t.length > preview.length){ preview = t; previewEl = el; }
          });
          var bold = false;
          if (previewEl){ var fw = parseInt(window.getComputedStyle(previewEl).fontWeight, 10); bold = fw >= 600; }
          var flagged = !!row.querySelector('[aria-label*="nread" i], [aria-label*="neprečít" i]');
          var fromMe = meRe.test(preview);
          out.push({name:name, preview:preview, unread:(bold || flagged) && !fromMe ? 1 : 0, fromMe:fromMe,
                    recent:recentRe.test(time), group: window.__hubGroupish(preview)});
        });
        return out.slice(0, 40);
      }
      function post(){ window.__hubPost({type:'state', title:document.title, chats:scan()}); }
      setInterval(post, 4000);
      setTimeout(post, 2500);

      window.hubOpenChat = function(name){
        var rs = rows();
        for (var i = 0; i < rs.length; i++){
          var ls = leaves(rs[i]);
          if (ls.length && txt(ls[0]) === name){ rs[i].click(); return true; }
        }
        return false;
      };
      window.hubReadThread = function(){
        var main = document.querySelector('div[role="main"]');
        if (!main) return JSON.stringify({ok:false});
        var box = main.getBoundingClientRect();
        var els = Array.prototype.slice.call(main.querySelectorAll('div[role="row"] div[dir="auto"]'));
        var lines = [];
        els.forEach(function(el){
          if (el.querySelector('div[dir="auto"]')) return;
          var t = txt(el);
          if (!t) return;
          if (t.length < 14 && /^(\d{1,2}[:.]\d{2}|today|yesterday|dnes|včera)/i.test(t)) return;
          var r = el.getBoundingClientRect();
          if (r.width === 0) return;
          var out = (box.right - r.right) < (r.left - box.left);
          lines.push({out:out, text:t, sender:null});
        });
        return JSON.stringify({ok:true, lines:lines.slice(-16), group:false});
      };
      window.hubInsert = function(text){
        var box = document.querySelector('div[role="main"] div[role="textbox"][contenteditable="true"]') ||
                  document.querySelector('div[role="textbox"][contenteditable="true"]');
        if (!box) return 'nobox';
        window.__hubInsertInto(box, text);
        return 'ok';
      };
      window.hubClickSend = function(){
        var b = document.querySelector('[aria-label="Press enter to send"], [aria-label="Press Enter to send"], [aria-label="Send"], [aria-label="Odoslať"], [aria-label="Stlačením klávesu Enter odošlete správu"]');
        if (!b) return false;
        window.__hubClick(b);
        return true;
      };
    })();
    """#

    // MARK: Telegram Web (K)
    static let telegram = #"""
    (function(){
      if (window.__hubTG) return; window.__hubTG = true;
      var txt = window.__hubTxt;
      function rows(){
        var r = document.querySelectorAll('a.chatlist-chat');
        if (!r.length) r = document.querySelectorAll('.chatlist-chat');
        return Array.prototype.slice.call(r);
      }
      function nameOf(row){
        var el = row.querySelector('.user-title .peer-title') || row.querySelector('.dialog-title .peer-title') || row.querySelector('.peer-title');
        return el ? txt(el) : '';
      }
      var meRe = /^(You|Ty|Vy|Ja)\s*:/i;
      function scan(){
        var out = [];
        rows().forEach(function(row){
          var name = nameOf(row);
          if (!name) return;
          var sub = row.querySelector('.dialog-subtitle .user-last-message') || row.querySelector('.dialog-subtitle');
          var preview = sub ? txt(sub) : '';
          var b = row.querySelector('.dialog-subtitle-badge');
          var bt = b ? txt(b) : '';
          var unread = /\d/.test(bt) ? parseInt(bt.replace(/\D/g,''), 10) : 0;
          var time = txt(row.querySelector('.message-time') || row.querySelector('.dialog-title-details'));
          var fromMe = meRe.test(preview) || !!row.querySelector('.dialog-subtitle .sent-status, .dialog-subtitle .tgico-checks, .dialog-subtitle .tgico-check');
          var recent = /\d{1,2}[:.]\d{2}/.test(time);
          out.push({name:name, preview:preview, unread:unread, fromMe:fromMe, recent:recent, group: window.__hubGroupish(preview)});
        });
        return out.slice(0, 40);
      }
      function post(){ window.__hubPost({type:'state', title:document.title, chats:scan()}); }
      setInterval(post, 4000);
      setTimeout(post, 2500);

      window.hubOpenChat = function(name){
        var rs = rows();
        for (var i = 0; i < rs.length; i++){
          if (nameOf(rs[i]) === name){ window.__hubClick(rs[i]); return true; }
        }
        return false;
      };
      window.hubReadThread = function(){
        var bubbles = Array.prototype.slice.call(document.querySelectorAll('.bubbles-inner .bubble:not(.service)')).slice(-16);
        if (!bubbles.length) return JSON.stringify({ok:false});
        var lines = [], names = {};
        bubbles.forEach(function(bb){
          var out = bb.classList.contains('is-out');
          var m = bb.querySelector('.message');
          var t = '';
          if (m){
            var c = m.cloneNode(true);
            Array.prototype.slice.call(c.querySelectorAll('.time, .reactions, .name, .peer-title')).forEach(function(x){ x.remove(); });
            t = (c.innerText || c.textContent || '').trim();
          }
          var sender = null;
          var pt = bb.querySelector('.name .peer-title') || bb.querySelector('.peer-title');
          if (pt){ sender = txt(pt); if (!out) names[sender] = 1; }
          lines.push({out:out, text:t || '[príloha]', sender:sender});
        });
        return JSON.stringify({ok:true, lines:lines, group:Object.keys(names).length > 1});
      };
      window.hubInsert = function(text){
        var box = document.querySelector('.input-message-input[contenteditable="true"]');
        if (!box) return 'nobox';
        window.__hubInsertInto(box, text);
        return 'ok';
      };
      window.hubClickSend = function(){
        var b = document.querySelector('.btn-send');
        if (!b) return false;
        window.__hubClick(b);
        return true;
      };
    })();
    """#
}
