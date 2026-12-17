// AI 检测 APP 的后台函数（Supabase Edge Function）
//
//   POST /detector/ai-text            {text}  → {ai: 0~1}          同步：AI 文字检测
//   POST /detector/plagiarism         {text}  → {id}               异步：提交查重
//   GET  /detector/plagiarism/<id>            → {status, score, matches...}
//   POST /detector/webhook/<STATUS>/<id>?t=   ← Copyleaks 查重完成后回调
//
// Copyleaks 的账号只放在服务器上，APP 里不再需要。
import { createClient } from "npm:@supabase/supabase-js@2";

const CL_EMAIL = Deno.env.get("COPYLEAKS_EMAIL") ?? "";
const CL_KEY = Deno.env.get("COPYLEAKS_KEY") ?? "";
const APP_TOKEN = Deno.env.get("APP_TOKEN") ?? "";
const WEBHOOK_TOKEN = Deno.env.get("WEBHOOK_TOKEN") ?? "";
const SUPABASE_URL = Deno.env.get("SUPABASE_URL") ?? "";

const db = createClient(SUPABASE_URL, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "");

const MIN_AI_CHARS = 255;
const MIN_PLAG_CHARS = 100;

const json = (body: unknown, status = 200) =>
  new Response(JSON.stringify(body), {
    status,
    headers: { "Content-Type": "application/json; charset=utf-8" },
  });

// ── Copyleaks 登录（token 有效 48 小时，在函数实例里缓存） ──
let cached: { token: string; expires: number } | null = null;

async function copyleaksToken(): Promise<string> {
  if (cached && cached.expires > Date.now() + 10 * 60_000) return cached.token;
  const r = await fetch("https://id.copyleaks.com/v3/account/login/api", {
    method: "POST",
    headers: { "Content-Type": "application/json", Accept: "application/json" },
    body: JSON.stringify({ email: CL_EMAIL, key: CL_KEY }),
  });
  if (!r.ok) throw new Error(`Copyleaks 登录失败（${r.status}）`);
  const b = await r.json();
  cached = {
    token: b.access_token,
    expires: Date.parse(b[".expires"]) || Date.now() + 47 * 3600_000,
  };
  return cached.token;
}

const newId = () => "app" + crypto.randomUUID().replaceAll("-", "").slice(0, 28);

const toBase64 = (text: string) => {
  const bytes = new TextEncoder().encode(text);
  let bin = "";
  for (const b of bytes) bin += String.fromCharCode(b);
  return btoa(bin);
};

async function readText(req: Request, min: number): Promise<string> {
  const { text } = await req.json().catch(() => ({}));
  if (typeof text !== "string" || text.trim().length < min) {
    throw new HttpError(400, `文字太短，至少 ${min} 字。`);
  }
  return text.trim();
}

class HttpError extends Error {
  constructor(public status: number, message: string) {
    super(message);
  }
}

// ── 路由 ──
Deno.serve(async (req) => {
  const url = new URL(req.url);
  const parts = url.pathname.split("/").filter(Boolean);
  const i = parts.indexOf("detector");
  const route = i >= 0 ? parts.slice(i + 1) : parts;

  try {
    // Copyleaks 回调：用 URL 里的 t 参数校验
    if (route[0] === "webhook" && req.method === "POST") {
      if (url.searchParams.get("t") !== WEBHOOK_TOKEN) return json({ error: "forbidden" }, 403);
      return await handleWebhook(route[1] ?? "", route[2] ?? "", req);
    }

    // 其余接口：只给自己的 APP 用
    if (req.headers.get("x-app-token") !== APP_TOKEN || !APP_TOKEN) {
      return json({ error: "forbidden" }, 403);
    }

    if (route[0] === "ai-text" && req.method === "POST") {
      const text = await readText(req, MIN_AI_CHARS);
      const r = await fetch(`https://api.copyleaks.com/v2/writer-detector/${newId()}/check`, {
        method: "POST",
        headers: {
          Authorization: `Bearer ${await copyleaksToken()}`,
          "Content-Type": "application/json",
        },
        body: JSON.stringify({ text }),
      });
      if (r.status === 401) cached = null;
      if (!r.ok) throw new HttpError(502, `AI 检测失败（Copyleaks ${r.status}）`);
      const b = await r.json();
      return json({ ai: b?.summary?.ai ?? 0 });
    }

    if (route[0] === "plagiarism" && req.method === "POST" && !route[1]) {
      const text = await readText(req, MIN_PLAG_CHARS);
      const id = newId();
      const { error } = await db.from("plagiarism_scans").insert({ id });
      if (error) throw new Error(`数据库写入失败：${error.message}`);

      const webhook =
        `${SUPABASE_URL}/functions/v1/detector/webhook/{STATUS}/${id}?t=${WEBHOOK_TOKEN}`;
      const r = await fetch(`https://api.copyleaks.com/v3/scans/submit/file/${id}`, {
        method: "PUT",
        headers: {
          Authorization: `Bearer ${await copyleaksToken()}`,
          "Content-Type": "application/json",
        },
        body: JSON.stringify({
          base64: toBase64(text),
          filename: "text.txt",
          properties: { webhooks: { status: webhook } },
        }),
      });
      if (r.status === 401) cached = null;
      if (!r.ok) {
        const msg = `提交查重失败（Copyleaks ${r.status}）`;
        await db.from("plagiarism_scans").update({ status: "error", error: msg }).eq("id", id);
        throw new HttpError(502, msg);
      }
      return json({ id });
    }

    if (route[0] === "plagiarism" && req.method === "GET" && route[1]) {
      const { data, error } = await db
        .from("plagiarism_scans")
        .select("id,status,score,total_words,matches,error")
        .eq("id", route[1])
        .maybeSingle();
      if (error) throw new Error(error.message);
      if (!data) return json({ error: "not found" }, 404);
      return json(data);
    }

    return json({ error: "not found" }, 404);
  } catch (e) {
    const status = e instanceof HttpError ? e.status : 500;
    return json({ error: e instanceof Error ? e.message : String(e) }, status);
  }
});

async function handleWebhook(status: string, id: string, req: Request) {
  const body = await req.json().catch(() => ({}));
  const s = status.toLowerCase();

  if (s === "completed") {
    const internet: any[] = body?.results?.internet ?? [];
    const matches = internet
      .sort((a, b) => (b.matchedWords ?? 0) - (a.matchedWords ?? 0))
      .slice(0, 10)
      .map((m) => ({ title: m.title ?? "", url: m.url ?? "", matchedWords: m.matchedWords ?? 0 }));
    await db.from("plagiarism_scans").update({
      status: "done",
      score: body?.results?.score?.aggregatedScore ?? 0,
      total_words: body?.scannedDocument?.totalWords ?? null,
      matches,
      updated_at: new Date().toISOString(),
    }).eq("id", id);
  } else if (s === "error") {
    await db.from("plagiarism_scans").update({
      status: "error",
      error: body?.error?.message ?? "Copyleaks 查重出错",
      updated_at: new Date().toISOString(),
    }).eq("id", id);
  }
  // 其他状态（creditsChecked / indexed）忽略
  return json({ ok: true });
}
