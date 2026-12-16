// 给 iPhone 小组件取额度数据的小接口。
// 电脑用写密钥 PUT，手机用读密钥 GET；两个密钥不通用，读密钥泄露也改不了数据。
// 只存一份最新数据：各家剩余百分比、重置时间、是否登录过期。没有账号和密码。
const KEY = "usage"
const MAX = 8192

async function same(a, b) {
  if (!a || !b) return false
  const h = s => crypto.subtle.digest("SHA-256", new TextEncoder().encode(s))
  const [x, y] = await Promise.all([h(a), h(b)])
  return crypto.subtle.timingSafeEqual(x, y)
}

export default {
  async fetch(req, env) {
    const deny = new Response("not found", { status: 404 })   // 密钥不对也回 404，不透露这里有东西
    if (new URL(req.url).pathname !== "/usage") return deny
    const token = (req.headers.get("Authorization") || "").replace(/^Bearer /, "")
    const headers = { "Content-Type": "application/json", "Cache-Control": "no-store" }

    if (req.method === "GET") {
      if (!(await same(token, env.READ_TOKEN))) return deny
      return new Response((await env.USAGE.get(KEY)) || "{}", { headers })
    }
    if (req.method === "PUT") {
      if (!(await same(token, env.WRITE_TOKEN))) return deny
      const body = await req.text()
      if (body.length > MAX) return new Response("too large", { status: 413 })
      try {
        const d = JSON.parse(body)
        if (!d || typeof d !== "object" || !d.synced) throw 0
      } catch { return new Response("bad json", { status: 400 }) }
      await env.USAGE.put(KEY, body)
      return new Response("{}", { headers })
    }
    return deny
  },
}
