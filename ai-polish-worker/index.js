// Hamster 九键 AI 润色 —— Cloudflare Workers 最小模板（3.2.43）
// 协议：POST JSON {"text": "..."} → {"result": "..."}
// 可选鉴权：若设置了 secret AUTH_TOKEN，则要求请求头 X-Hamster-AI-Token 与之相同。
// 本模板不含任何真实地址或 token。

const DEFAULT_MODEL = "@cf/qwen/qwen3.8-27b";

const SYSTEM_PROMPT = [
  "你是中文文本润色助手。",
  "请把用户提供的文本改写为标准的书面中文：",
  "删除重复词、口语停顿词和语气词（如「嗯」「啊」「那个」「就是说」等），修正语病与标点，保持原意不变，不添加原文没有的信息。",
  "只输出润色后的文本，不要解释、不要加引号、不要加任何前缀或后缀。",
].join("");

export default {
  async fetch(request, env) {
    if (request.method === "OPTIONS") {
      return new Response(null, { status: 204 });
    }
    if (request.method !== "POST") {
      return json({ error: "method_not_allowed" }, 405);
    }

    // 可选鉴权（本版 App 设置页未开放 token，协议预留了该请求头位置）。
    if (env.AUTH_TOKEN) {
      const token = request.headers.get("X-Hamster-AI-Token") || "";
      if (token !== env.AUTH_TOKEN) {
        return json({ error: "auth_failed" }, 401);
      }
    }

    let payload;
    try {
      payload = await request.json();
    } catch {
      return json({ error: "invalid_json" }, 400);
    }
    const text = typeof payload?.text === "string" ? payload.text : "";
    if (!text.trim()) {
      return json({ error: "empty_text" }, 400);
    }

    try {
      const response = await env.AI.run(env.MODEL || DEFAULT_MODEL, {
        messages: [
          { role: "system", content: SYSTEM_PROMPT },
          { role: "user", content: text },
        ],
        temperature: 0.3,
        max_tokens: 1024,
      });
      const result = String(response?.response ?? "").trim();
      if (!result) {
        return json({ error: "empty_result" }, 502);
      }
      return json({ result });
    } catch (error) {
      return json({ error: "model_error", detail: String(error?.message ?? error) }, 502);
    }
  },
};

function json(body, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json; charset=utf-8" },
  });
}
