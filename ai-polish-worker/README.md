# Hamster 九键 AI 润色 Worker（最小模板）

给仓输入法九键（液态玻璃风格）的 AI 键用的 Cloudflare Workers 最小后端。
App 端不内置任何地址；你部署完把 Worker 的 `https://...workers.dev` 地址填进
主 App「设置 › AI 润色」即可。

## 协议

- 请求：`POST` `Content-Type: application/json`
  ```json
  { "text": "要润色的文本" }
  ```
- 成功响应：`200`
  ```json
  { "result": "润色后的文本" }
  ```
- 失败响应：非 2xx，JSON `{ "error": "..." }`
- 可选鉴权：若用 `wrangler secret put AUTH_TOKEN` 设置了 secret，请求需带
  `X-Hamster-AI-Token: <AUTH_TOKEN>`。本版 App 设置页尚未开放 token 输入，
  协议已预留该请求头（`AIPolishConfig.tokenHeaderName`）。

默认模型：`@cf/qwen/qwen3.8-27b`（Workers AI 绑定，免费额度内可用）。
提示词在 `index.js` 的 `SYSTEM_PROMPT`：改写标准书面中文、删重复词/口语停顿词/语气词、
保持原意、只输出结果。

## 部署步骤

1. 安装并登录 Wrangler：
   ```bash
   npm install -g wrangler
   wrangler login
   ```
2. 在本目录部署：
   ```bash
   cd ai-polish-worker
   wrangler deploy
   ```
3. 记下输出里的 Worker 地址（形如 `https://hamster-ai-polish.<你的子域>.workers.dev`）。
4. 打开主 App「设置 › AI 润色」，粘贴该地址并点「保存地址」。
5. （可选）启用 token 鉴权：
   ```bash
   wrangler secret put AUTH_TOKEN
   ```
   本版 App 尚无 token 设置界面；如需使用，请等后续版本或自行写入
   App Group UserDefaults 键 `hamster.aiPolish.token`。
6. （可选）换模型：改 `wrangler.jsonc` 里的 `vars.MODEL` 后重新 `wrangler deploy`。

## 说明

- 模板不含任何真实地址或 token。
- 免费额度由 Cloudflare 账号决定；额度耗尽时 Worker 会返回错误，键盘端会显示
  「润色失败：服务返回 HTTP ...」的提示，不会静默。
- 客户端超时固定 10 秒。
