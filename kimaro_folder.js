// Kimaro Бизнес: папка компании на компьютере (Chrome/Edge, File System Access API).
// Файлы не уходят на сервер целиком: на вопрос бота отдаём только найденные строки.
(function () {
  const DB = 'kimaro-folder', STORE = 'h', KEY = 'dir';
  const TEXT = /\.(txt|md|csv|tsv|json|html?|xml|log|ini|yaml|yml)$/i;
  const MAX_FILES = 3000, MAX_BYTES = 2 * 1024 * 1024, MAX_OUT = 8000;
  let dir = null;

  function idb(mode, fn) {
    return new Promise((res, rej) => {
      const open = indexedDB.open(DB, 1);
      open.onupgradeneeded = () => open.result.createObjectStore(STORE);
      open.onerror = () => rej(open.error);
      open.onsuccess = () => {
        const tx = open.result.transaction(STORE, mode);
        const r = fn(tx.objectStore(STORE));
        tx.oncomplete = () => res(r && r.result);
        tx.onerror = () => rej(tx.error);
      };
    });
  }

  async function* walk(d, path) {
    for await (const [name, h] of d.entries()) {
      if (name.startsWith('.')) continue;
      if (h.kind === 'directory') yield* walk(h, path + name + '/');
      else if (TEXT.test(name)) yield [path + name, h];
    }
  }

  window.kimaroFolder = {
    supported: () => typeof window.showDirectoryPicker === 'function',
    async pick() {
      dir = await window.showDirectoryPicker({ id: 'kimaro-company', mode: 'read' });
      await idb('readwrite', (s) => s.put(dir, KEY));
      return dir.name;
    },
    // name — если папка выбрана; ready — есть ли сейчас разрешение на чтение
    async state() {
      try {
        if (!dir) dir = await idb('readonly', (s) => s.get(KEY));
      } catch (_) { dir = null; }
      if (!dir) return JSON.stringify({ name: null, ready: false });
      const p = await dir.queryPermission({ mode: 'read' });
      return JSON.stringify({ name: dir.name, ready: p === 'granted' });
    },
    async grant() {
      if (!dir) return false;
      return (await dir.requestPermission({ mode: 'read' })) === 'granted';
    },
    async forget() {
      dir = null;
      await idb('readwrite', (s) => s.delete(KEY));
    },
    async search(query) {
      if (!dir || (await dir.queryPermission({ mode: 'read' })) !== 'granted') return 'Нет доступа к папке: откройте Kimaro на компьютере и нажмите «Разрешить доступ».';
      const words = String(query).toLowerCase().split(/[^\p{L}\p{N}@.+-]+/u).filter((w) => w.length >= 2).slice(0, 8);
      if (!words.length) return 'пустой запрос';
      const hits = [];
      const names = [];
      let n = 0;
      for await (const [path, h] of walk(dir, '')) {
        if (++n > MAX_FILES) break;
        const low = path.toLowerCase();
        if (words.some((w) => low.includes(w))) names.push(path);
        const f = await h.getFile();
        if (f.size > MAX_BYTES) continue;
        const lines = (await f.text()).split(/\r?\n/);
        const head = lines[0] && /[,;\t]/.test(lines[0]) ? lines[0] : null; // заголовок таблицы
        lines.forEach((line, i) => {
          const l = line.toLowerCase();
          const score = words.reduce((a, w) => a + (l.includes(w) ? 1 : 0), 0);
          if (score) hits.push({ score, text: `${path}:${i + 1}: ${head && i ? head + ' → ' : ''}${line.slice(0, 400)}` });
        });
      }
      hits.sort((a, b) => b.score - a.score);
      let out = '';
      if (names.length) out += 'Файлы: ' + names.slice(0, 20).join(', ') + '\n';
      for (const h of hits.slice(0, 40)) {
        if (out.length + h.text.length > MAX_OUT) break;
        out += h.text + '\n';
      }
      return out || 'Ничего не нашлось.';
    },
  };
})();
