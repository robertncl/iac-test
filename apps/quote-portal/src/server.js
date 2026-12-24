import { readFileSync } from "node:fs";
import { createServer } from "node:http";
import { pathToFileURL } from "node:url";
import { renderPage } from "./page.js";
import { quote, validate } from "./rating.js";

const css = readFileSync(new URL("./style.css", import.meta.url));
const MAX_BODY = 10_000;
const environment = process.env.ENVIRONMENT ?? "local";

async function readBody(req) {
  const chunks = [];
  let size = 0;
  for await (const chunk of req) {
    size += chunk.length;
    if (size > MAX_BODY) throw Object.assign(new Error("Request too large"), { status: 413 });
    chunks.push(chunk);
  }
  return Buffer.concat(chunks).toString("utf8");
}

function send(res, status, type, body, headers = {}) {
  res.writeHead(status, {
    "Content-Type": type,
    "Content-Security-Policy": "default-src 'none'; style-src 'self'; form-action 'self'; frame-ancestors 'none'; base-uri 'none'",
    "X-Content-Type-Options": "nosniff",
    "Referrer-Policy": "no-referrer",
    "Cache-Control": "no-store",
    ...headers,
  });
  res.end(body);
}

const html = (res, status, model) => send(res, status, "text/html; charset=utf-8", renderPage({ environment, ...model }));
const json = (res, status, body) => send(res, status, "application/json", JSON.stringify(body));

async function handle(req, res) {
  const path = req.url.split("?")[0];
  const route = `${req.method === "HEAD" ? "GET" : req.method} ${path}`;

  switch (route) {
    case "GET /":
      return html(res, 200, {});
    case "GET /healthz":
      return json(res, 200, { status: "ok" });
    case "GET /style.css":
      return send(res, 200, "text/css; charset=utf-8", css, { "Cache-Control": "public, max-age=3600" });
    case "POST /quote": {
      const input = Object.fromEntries(new URLSearchParams(await readBody(req)));
      const { values, errors } = validate(input);
      if (Object.keys(errors).length) return html(res, 422, { input, errors });
      return html(res, 200, { input, values, result: quote(values) });
    }
    case "GET /quote":
      return send(res, 303, "text/plain", "", { Location: "/" });
    default:
      return json(res, 404, { error: "Not found" });
  }
}

export function createApp() {
  return createServer((req, res) => {
    handle(req, res).catch((err) => {
      if (!err.status) console.error(err);
      if (res.headersSent) return res.destroy();
      json(res, err.status ?? 500, { error: err.status ? err.message : "Internal error" });
    });
  });
}

if (import.meta.url === pathToFileURL(process.argv[1] ?? "").href) {
  const port = Number(process.env.PORT ?? 8080);
  const server = createApp().listen(port, () => console.log(`quote-portal listening on ${port}`));
  for (const signal of ["SIGTERM", "SIGINT"]) process.on(signal, () => server.close(() => process.exit(0)));
}
