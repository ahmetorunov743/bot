// Копия functions/github/write.ts — держать одинаковыми (чат только готовит действие, выполняет функция github).
// Этап 6.1: действия GitHub, которые меняют репозиторий. Выполняются ТОЛЬКО после «да» пользователя
// (запись в plugin_actions). Прямо в основную ветку — никогда: только новая ветка + pull request.
// deno-lint-ignore-file no-explicit-any
const REPO_RE = /^[A-Za-z0-9_.-]{1,100}\/[A-Za-z0-9_.-]{1,100}$/;
const BRANCH_RE = /^[A-Za-z0-9._\/-]{1,100}$/;
const PATH_RE = /^[\w\-./ @+()]{1,200}$/;
const PROTECTED = new Set(["main", "master", "develop", "production", "prod", "release", "gh-pages"]);
export const MAX_FILES = 100;
export const MAX_BYTES = 1_500_000;

const enc = new TextEncoder();
const dec = new TextDecoder();
const b64 = (s: string) => {
  const u = enc.encode(s);
  let out = "";
  for (let i = 0; i < u.length; i += 0x8000) out += String.fromCharCode(...u.subarray(i, i + 0x8000));
  return btoa(out);
};

async function gh(token: string, path: string, init: RequestInit = {}): Promise<any> {
  const r = await fetch(`https://api.github.com${path}`, {
    ...init,
    headers: {
      Accept: "application/vnd.github+json",
      Authorization: `Bearer ${token}`,
      "X-GitHub-Api-Version": "2022-11-28",
      "User-Agent": "kimaro-bot",
      ...(init.body ? { "Content-Type": "application/json" } : {}),
    },
    signal: AbortSignal.timeout(20_000),
  });
  const body = await r.json().catch(() => ({}));
  if (!r.ok) {
    const why = r.status === 404 ? "репозиторий не найден или нет доступа"
      : r.status === 403 ? "GitHub не дал прав на запись (проверь доступ приложения Kimaro к этому репозиторию)"
      : r.status === 422 ? `GitHub отклонил: ${String(body?.message ?? "").slice(0, 160)}`
      : `ошибка GitHub ${r.status}`;
    throw new Error(why);
  }
  return body;
}
const repoPath = (repo: string) => repo.split("/").map(encodeURIComponent).join("/");

// ---------- проверка и описание (что именно сделаем) ----------
export type Staged = { kind: string; summary: string; payload: Record<string, unknown> };

const str = (v: unknown, max: number) => (typeof v === "string" ? v.trim().slice(0, max) : "");

export function stage(kind: string, a: Record<string, any>): Staged {
  const repo = str(a.repo, 201);
  if (!REPO_RE.test(repo)) throw new Error("нужен repo в формате owner/name");
  switch (kind) {
    case "propose_changes": {
      const title = str(a.title, 200);
      if (!title) throw new Error("нужен title — название pull request");
      let branch = str(a.branch, 100) || `kimaro/${title.toLowerCase().replace(/[^a-z0-9]+/g, "-").replace(/^-|-$/g, "").slice(0, 40) || "changes"}`;
      if (!branch.startsWith("kimaro/")) branch = `kimaro/${branch}`;
      if (!BRANCH_RE.test(branch) || branch.includes("..")) throw new Error("плохое имя ветки");
      const base = str(a.base, 100) || null;
      if (base && !BRANCH_RE.test(base)) throw new Error("плохое имя базовой ветки");
      const files = (Array.isArray(a.files) ? a.files : []).map((f: any) => ({ path: str(f?.path, 200).replace(/^\/+/, ""), content: typeof f?.content === "string" ? f.content : null }));
      const del = (Array.isArray(a.delete) ? a.delete : []).map((p: unknown) => str(p, 200).replace(/^\/+/, ""));
      if (!files.length && !del.length) throw new Error("нет изменений");
      if (files.length + del.length > MAX_FILES) throw new Error(`за раз не больше ${MAX_FILES} файлов`);
      let bytes = 0;
      for (const f of files) {
        if (!PATH_RE.test(f.path) || f.path.split("/").includes("..") || f.content === null) throw new Error(`плохой файл: ${f.path}`);
        bytes += f.content.length;
      }
      for (const p of del) if (!PATH_RE.test(p) || p.split("/").includes("..")) throw new Error(`плохой путь: ${p}`);
      if (bytes > MAX_BYTES) throw new Error("изменения слишком большие");
      const list = [...files.map((f: any) => `  ✎ ${f.path}`), ...del.map((p: string) => `  🗑 ${p}`)];
      const summary = [
        `GitHub · ${repo}`,
        `Создать ветку ${branch}${base ? ` от ${base}` : " от основной ветки"} и закоммитить файлов: ${list.length}`,
        ...list.slice(0, 30),
        ...(list.length > 30 ? [`  …и ещё ${list.length - 30}`] : []),
        `Открыть pull request «${title}». В основную ветку ничего не попадёт, пока ты сам не нажмёшь Merge на GitHub.`,
      ].join("\n");
      return { kind, summary, payload: { repo, branch, base, title, body: str(a.body, 4000), files, delete: del } };
    }
    case "create_issue": {
      const title = str(a.title, 200);
      if (!title) throw new Error("нужен title");
      const body = str(a.body, 6000);
      return { kind, summary: `GitHub · ${repo}\nСоздать issue «${title}»${body ? `\n\n${body.slice(0, 600)}${body.length > 600 ? "…" : ""}` : ""}`, payload: { repo, title, body } };
    }
    case "comment_issue": {
      const n = Number(a.number);
      if (!Number.isInteger(n) || n < 1) throw new Error("нужен number");
      const body = str(a.body, 6000);
      if (!body) throw new Error("нужен body");
      return { kind, summary: `GitHub · ${repo}\nНаписать комментарий в #${n}:\n\n${body.slice(0, 800)}${body.length > 800 ? "…" : ""}`, payload: { repo, number: n, body } };
    }
  }
  throw new Error(`нет такого действия: ${kind}`);
}

// ---------- выполнение (после «да») ----------
export async function execute(token: string, kind: string, p: any): Promise<string> {
  const repo = repoPath(p.repo);
  switch (kind) {
    case "propose_changes": {
      const info = await gh(token, `/repos/${repo}`);
      const base = p.base || info.default_branch;
      if (p.branch === info.default_branch || PROTECTED.has(p.branch)) throw new Error("в основную ветку напрямую не пишем");
      const ref = await gh(token, `/repos/${repo}/git/ref/heads/${encodeURIComponent(base).replace(/%2F/g, "/")}`);
      const baseSha = ref.object.sha;
      const baseCommit = await gh(token, `/repos/${repo}/git/commits/${baseSha}`);
      const tree: any[] = [];
      for (const f of p.files ?? []) {
        const blob = await gh(token, `/repos/${repo}/git/blobs`, { method: "POST", body: JSON.stringify({ content: b64(f.content), encoding: "base64" }) });
        tree.push({ path: f.path, mode: "100644", type: "blob", sha: blob.sha });
      }
      for (const d of p.delete ?? []) tree.push({ path: d, mode: "100644", type: "blob", sha: null });
      const t = await gh(token, `/repos/${repo}/git/trees`, { method: "POST", body: JSON.stringify({ base_tree: baseCommit.tree.sha, tree }) });
      const c = await gh(token, `/repos/${repo}/git/commits`, {
        method: "POST",
        body: JSON.stringify({ message: p.title, tree: t.sha, parents: [baseSha] }),
      });
      // ветка: новая, а если уже есть наша kimaro/… — двигаем её на новый коммит
      try {
        await gh(token, `/repos/${repo}/git/refs`, { method: "POST", body: JSON.stringify({ ref: `refs/heads/${p.branch}`, sha: c.sha }) });
      } catch {
        await gh(token, `/repos/${repo}/git/refs/heads/${p.branch}`, { method: "PATCH", body: JSON.stringify({ sha: c.sha, force: true }) });
      }
      let url = "";
      try {
        const pr = await gh(token, `/repos/${repo}/pulls`, {
          method: "POST",
          body: JSON.stringify({ title: p.title, head: p.branch, base, body: (p.body ? p.body + "\n\n" : "") + "Создано в Kimaro по подтверждению пользователя." }),
        });
        url = pr.html_url;
      } catch (e) {
        // PR из этой ветки уже открыт — коммит в нём появится сам
        if (!String((e as Error).message).includes("already exists")) throw e;
        url = `https://github.com/${p.repo}/tree/${p.branch}`;
      }
      return `Готово: ветка ${p.branch}, pull request ${url}`;
    }
    case "create_issue": {
      const r = await gh(token, `/repos/${repo}/issues`, { method: "POST", body: JSON.stringify({ title: p.title, body: p.body || undefined }) });
      return `Готово: issue #${r.number} ${r.html_url}`;
    }
    case "comment_issue": {
      const r = await gh(token, `/repos/${repo}/issues/${p.number}/comments`, { method: "POST", body: JSON.stringify({ body: p.body }) });
      return `Готово: комментарий ${r.html_url}`;
    }
  }
  throw new Error("неизвестное действие");
}

// ---------- импорт репозитория в Kimaro Код ----------
const TEXT_EXT = /\.(dart|js|mjs|cjs|jsx|ts|tsx|py|html?|css|scss|json|ya?ml|md|txt|sh|java|kt|kts|swift|go|rs|c|h|cpp|cc|hpp|cs|php|rb|sql|gradle|xml|svg|toml|ini|env\.example|gitignore|properties|vue|svelte|lua|r|pl|ex|exs)$/i;
export async function importRepo(token: string, repoName: string, refIn?: string): Promise<{ files: Record<string, string>; skipped: number; ref: string }> {
  if (!REPO_RE.test(repoName)) throw new Error("repo");
  const repo = repoPath(repoName);
  const info = await gh(token, `/repos/${repo}`);
  const ref = refIn && BRANCH_RE.test(refIn) ? refIn : info.default_branch;
  const tree = await gh(token, `/repos/${repo}/git/trees/${encodeURIComponent(ref)}?recursive=1`);
  const files: Record<string, string> = {};
  let skipped = 0, total = 0, n = 0;
  for (const it of tree.tree ?? []) {
    if (it.type !== "blob") continue;
    const parts = String(it.path).split("/");
    if (parts.some((s: string) => s === "node_modules" || s === "build" || s === ".dart_tool" || (s.startsWith(".") && s !== ".gitignore"))) continue;
    const name = parts[parts.length - 1];
    if (!(TEXT_EXT.test(name) || ["Dockerfile", "Makefile", "LICENSE", ".gitignore"].includes(name)) || it.size > 300_000 || n >= 150 || total + it.size > 2_000_000) {
      skipped++;
      continue;
    }
    const blob = await gh(token, `/repos/${repo}/git/blobs/${it.sha}`);
    const bin = atob(String(blob.content ?? "").replace(/\n/g, ""));
    const bytes = Uint8Array.from(bin, (ch) => ch.charCodeAt(0));
    if (bytes.subarray(0, 4096).includes(0)) {
      skipped++;
      continue;
    }
    files[it.path] = dec.decode(bytes);
    total += it.size;
    n++;
  }
  return { files, skipped, ref };
}

export async function listRepos(token: string) {
  const list = await gh(token, "/user/repos?per_page=100&sort=updated");
  return (list as any[]).map((r) => ({ name: r.full_name, private: r.private, branch: r.default_branch, push: Boolean(r.permissions?.push) }));
}
