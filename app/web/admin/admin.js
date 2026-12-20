// Админка Кореша. Все данные пользователей выводятся только через textContent — никакого innerHTML (защита от XSS).
// Права проверяет сервер (функция admin) по таблице admins; эта страница ничего не решает сама.
(function () {
  'use strict';
  const URL_ = 'https://sxgicmerscqclddkvtpd.supabase.co';
  const ANON = 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6InN4Z2ljbWVyc2NxY2xkZGt2dHBkIiwicm9sZSI6ImFub24iLCJpYXQiOjE3OTA4NzQ3MDksImV4cCI6MjEwNjQ1MDcwOX0.hbW0mA-pbSHd9aRDuNxOLxDwn1aybjlyLc3m0mUnn18';
  const sb = window.supabase.createClient(URL_, ANON, { auth: { storageKey: 'koresh-admin', persistSession: true } });
  const CAT = {
    rude: 'Грубит / оскорбляет', wrong: 'Ошибается / врёт', dangerous: 'Опасный совет', misunderstood: 'Не понял меня',
    voice: 'Голос / звонок', bug: 'Баг в приложении', payment: 'Оплата / подписка', idea: 'Идея', support: 'Техподдержка', other: 'Другое',
  };
  const $ = (id) => document.getElementById(id);
  const el = (tag, props, ...kids) => {
    const e = document.createElement(tag);
    if (props) for (const [k, v] of Object.entries(props)) { if (k === 'class') e.className = v; else if (k === 'text') e.textContent = v; else if (k.startsWith('on')) e.addEventListener(k.slice(2), v); else e.setAttribute(k, v); }
    for (const k of kids) if (k != null) e.append(k);
    return e;
  };
  const err = (m) => { $('err').textContent = m || ''; };

  for (const [k, v] of Object.entries(CAT)) $('fCat').append(el('option', { value: k, text: v }));

  async function call(body) {
    const { data, error } = await sb.functions.invoke('admin', { body });
    if (error) {
      let code = '';
      try { code = (await error.context.json()).error; } catch (_) {}
      if (code === 'forbidden') throw new Error('Этот аккаунт не админ.');
      throw new Error('Ошибка сервера: ' + (code || error.message));
    }
    return data;
  }

  async function boot() {
    err('');
    const { data } = await sb.auth.getSession();
    if (!data.session) { $('login').hidden = false; $('app').hidden = true; return; }
    try { await call({ action: 'me' }); } catch (e) { err(e.message); $('login').hidden = false; $('app').hidden = true; await sb.auth.signOut(); return; }
    $('login').hidden = true; $('app').hidden = false;
    $('who').textContent = 'Вошёл как ' + (data.session.user.email || '');
    await Promise.all([loadStats(), loadReports()]);
  }

  async function loadStats() {
    const s = await call({ action: 'stats' });
    const box = $('stats'); box.replaceChildren();
    const items = [['Пользователей', s.users], ['Новых за 7 дней', s.users_7d], ['Plus', s.plus], ['Pro', s.pro], ['Новых жалоб', s.reports_new], ['Сообщений сегодня', s.messages_today], ['Поисков сегодня', s.searches_today ?? 0], ['Картинок сегодня', s.images_today ?? 0], ['Забанено', s.banned]];
    for (const [k, v] of items) box.append(el('div', { class: 'card stat' }, el('b', { text: String(v) }), el('span', { text: k })));
    const SV = { claude: 'Claude', groq: 'Groq', gemini: 'Gemini (звонок, картинки)', elevenlabs: 'ElevenLabs (голос)', tavily: 'Tavily (поиск)', google_play: 'Google Play (оплата в приложении)', stripe: 'Stripe (Бизнес на сайте)', stripe_webhook: 'Stripe — события оплаты' };
    const sv = el('div', { class: 'card', style: 'grid-column:1/-1' }, el('b', { text: 'Ключи на сервере' }));
    for (const [k, on] of Object.entries(s.services || {})) sv.append(el('div', { text: (on ? '✅ ' : '⚪ ') + (SV[k] || k) }));
    box.append(sv);
    // Реальные расходы за месяц (видишь только ты)
    const costs = s.costs_month || [];
    const total = costs.reduce((n, c) => n + Number(c.cost_usd || 0), 0);
    const cc = el('div', { class: 'card', style: 'grid-column:1/-1' }, el('b', { text: 'Расходы за месяц: $' + total.toFixed(2) }));
    if (!costs.length) cc.append(el('div', { class: 'muted', text: 'Пока пусто' }));
    for (const c of costs) cc.append(el('div', { text: c.plan + ' · ' + c.kind + ' — ' + c.requests + ' запр. · $' + Number(c.cost_usd).toFixed(3) }));
    box.append(cc);
    // Режим запуска: всё бесплатно (у всех Plus), оплата спрятана
    const on = s.launch_mode === true;
    box.append(el('div', { class: 'card', style: 'grid-column:1/-1' },
      el('b', { text: 'Режим запуска: ' + (on ? '🟢 включён — у всех Plus, оплата скрыта' : '⚪ выключен — платные тарифы работают') }),
      el('div', { class: 'row', style: 'margin-top:8px' }, el('button', { text: on ? 'Выключить (включить оплату)' : 'Включить (всё бесплатно)', onclick: async () => {
        if (!confirm(on ? 'Выключить режим запуска? У бесплатных пропадёт Plus, включатся платные тарифы.' : 'Включить режим запуска? Все получат Plus бесплатно, оплата спрячется.')) return;
        try { await call({ action: 'set_launch', on: !on }); await loadStats(); } catch (e) { err(e.message); }
      } }))));
    const cats = $('cats'); cats.replaceChildren();
    const entries = Object.entries(s.reports_30d_by_category || {}).sort((a, b) => b[1] - a[1]);
    if (!entries.length) cats.append(el('span', { class: 'muted', text: 'Жалоб пока нет 👌' }));
    const max = entries.length ? entries[0][1] : 1;
    for (const [k, v] of entries) {
      cats.append(el('div', { style: 'margin:6px 0' }, el('div', { class: 'row' }, el('span', { text: (CAT[k] || k) + ' — ' + v })),
        el('div', { class: 'bar', style: 'width:' + Math.max(4, Math.round(v / max * 100)) + '%' })));
    }
  }

  async function loadReports() {
    const box = $('reports'); box.replaceChildren(el('p', { class: 'muted', text: 'Загружаю…' }));
    const body = { action: 'reports', status: $('fStatus').value };
    if ($('fCat').value) body.category = $('fCat').value;
    const { reports } = await call(body);
    box.replaceChildren();
    if (!reports.length) box.append(el('p', { class: 'muted', text: 'Пусто.' }));
    for (const r of reports) {
      const note = el('textarea', { placeholder: 'Заметка (видна только админам)' }); note.value = r.admin_note || '';
      const setStatus = (st) => async () => { try { await call({ action: 'report_status', id: r.id, status: st, note: note.value }); await Promise.all([loadReports(), loadStats()]); } catch (e) { err(e.message); } };
      box.append(el('div', { class: 'card' },
        el('div', { class: 'row' }, el('span', { class: 'tag', text: CAT[r.category] || r.category || r.reason || 'жалоба' }),
          el('span', { class: 'muted', text: new Date(r.created_at).toLocaleString('ru-RU') + ' · ' + (r.email || r.user_id) })),
        r.comment ? el('div', { class: 'msg', text: '💬 ' + r.comment }) : null,
        r.user_message ? el('div', { class: 'msg', text: '👤 ' + r.user_message }) : null,
        r.bot_message ? el('div', { class: 'msg bot', text: '🤙 ' + r.bot_message }) : null,
        note,
        el('div', { class: 'row' },
          el('button', { class: 'ghost', text: 'Просмотрено', onclick: setStatus('seen') }),
          el('button', { text: 'Решено', onclick: setStatus('resolved') }),
          el('button', { class: 'ghost', text: 'Открыть юзера', onclick: () => { $('q').value = r.user_id; findUser(); } })),
      ));
    }
  }

  async function findUser() {
    const box = $('user'); box.replaceChildren(); err('');
    let u;
    try { ({ user: u } = await call({ action: 'find_user', query: $('q').value.trim() })); } catch (e) { box.append(el('p', { class: 'muted', text: 'Не найден.' })); return; }
    const plan = el('select', {}, ...['free', 'plus', 'pro', 'business_director', 'business_member'].map((p) => el('option', { value: p, text: p })));
    plan.value = u.plan;
    const days = el('input', { type: 'number', min: '1', max: '400', value: '30', style: 'width:90px' });
    const pct = u.month_budget_usd ? Math.min(100, Math.round(u.month_used_usd / u.month_budget_usd * 100)) : 0;
    box.append(
      el('p', { text: (u.email || '') + ' · ' + (u.name || 'без имени') }),
      el('p', { class: 'muted', text: 'id ' + u.id + ' · с ' + new Date(u.created_at).toLocaleDateString('ru-RU') + ' · жалоб: ' + u.reports }),
      el('p', { text: 'Тариф: ' + u.effective_plan + (u.plan_until ? ' до ' + new Date(u.plan_until).toLocaleDateString('ru-RU') : '') + (u.banned ? ' · ЗАБАНЕН' : '') }),
      el('p', { class: 'muted', text: 'Себестоимость за месяц: $' + Number(u.month_used_usd || 0).toFixed(3) + ' из $' + u.month_budget_usd + ' (' + pct + '%) · картинок: ' + (u.images_month || 0) }),
      el('div', { class: 'row' }, plan, days, el('span', { class: 'muted', text: 'дней' }),
        el('button', { text: 'Выдать тариф', onclick: async () => { try { await call({ action: 'set_plan', user_id: u.id, plan: plan.value, days: Number(days.value) }); findUser(); } catch (e) { err(e.message); } } }),
        el('button', { class: u.banned ? 'ghost' : 'red', text: u.banned ? 'Разбанить' : 'Забанить', onclick: async () => {
          if (!u.banned && !confirm('Точно забанить этого пользователя?')) return;
          try { await call({ action: 'ban', user_id: u.id, banned: !u.banned }); findUser(); } catch (e) { err(e.message); } } })),
    );
  }

  $('go').addEventListener('click', async () => {
    err('');
    const { error } = await sb.auth.signInWithPassword({ email: $('email').value.trim(), password: $('pass').value });
    $('pass').value = '';
    if (error) return err('Не вышло войти: ' + error.message);
    boot();
  });
  $('logout').addEventListener('click', async () => { await sb.auth.signOut(); boot(); });
  $('refresh').addEventListener('click', () => Promise.all([loadStats(), loadReports()]).catch((e) => err(e.message)));
  $('fStatus').addEventListener('change', () => loadReports().catch((e) => err(e.message)));
  $('fCat').addEventListener('change', () => loadReports().catch((e) => err(e.message)));
  $('find').addEventListener('click', findUser);
  boot().catch((e) => err(e.message));
})();
