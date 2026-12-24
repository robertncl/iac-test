import { EXCESSES, PRODUCTS } from "./rating.js";

const ESCAPES = { "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" };
export const escapeHtml = (value) => String(value ?? "").replace(/[&<>"']/g, (c) => ESCAPES[c]);
const money = (cents) => (cents / 100).toLocaleString("en", { minimumFractionDigits: 2 });

function errorText(name, errors) {
  return errors[name] ? `<p class="error" id="${name}-error">Error: ${escapeHtml(errors[name])}</p>` : "";
}

function describedBy(name, errors, hint) {
  const ids = [hint && `${name}-hint`, errors[name] && `${name}-error`].filter(Boolean).join(" ");
  return `${ids ? ` aria-describedby="${ids}"` : ""}${errors[name] ? ' aria-invalid="true"' : ""}`;
}

function textField(name, label, hint, input, errors) {
  return `<div class="field">
    <label for="${name}">${label}</label>
    <p class="hint" id="${name}-hint">${hint}</p>
    ${errorText(name, errors)}
    <input id="${name}" name="${name}" type="text" inputmode="numeric" autocomplete="off" required
      value="${escapeHtml(input[name])}"${describedBy(name, errors, true)}>
  </div>`;
}

function radioGroup(name, legend, options, input, errors) {
  const radios = options.map(([value, label], i) => `<div class="choice">
      <input type="radio" id="${i === 0 ? name : `${name}-${value}`}" name="${name}" value="${value}" required${String(input[name]) === String(value) ? " checked" : ""}>
      <label for="${i === 0 ? name : `${name}-${value}`}">${label}</label>
    </div>`).join("\n");
  return `<fieldset${describedBy(name, errors, false)}>
    <legend>${legend}</legend>
    ${errorText(name, errors)}
    ${radios}
  </fieldset>`;
}

function errorSummary(errors) {
  const items = Object.entries(errors);
  if (!items.length) return "";
  return `<div class="summary" role="alert" tabindex="-1" autofocus>
    <h2>Check your answers</h2>
    <ul>${items.map(([name, text]) => `<li><a href="#${name}">${escapeHtml(text)}</a></li>`).join("")}</ul>
  </div>`;
}

function resultPanel(result, values) {
  if (!result) return "";
  return `<section class="result" aria-labelledby="result-heading">
    <h2 id="result-heading">Your ${PRODUCTS[values.product].label.toLowerCase()} quote</h2>
    <p class="price">${money(result.annual)} <span>a year</span></p>
    <p>or ${money(result.monthly)} a month, with an excess of ${values.excess}.</p>
  </section>`;
}

export function renderPage({ input = {}, errors = {}, result = null, values = {}, environment = "local" } = {}) {
  const failed = Object.keys(errors).length > 0;
  return `<!DOCTYPE html>
<html lang="en">
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1">
  <meta name="color-scheme" content="light dark">
  <title>${failed ? "Error: " : ""}Get a quote | Demo Insurance</title>
  <link rel="stylesheet" href="/style.css">
</head>
<body>
  <header><strong>Demo Insurance</strong> <span class="env">${escapeHtml(environment)}</span></header>
  <main>
    <h1>Get a quote</h1>
    <p>This is a demo. Prices are illustrative, and nothing you enter is stored.</p>
    ${errorSummary(errors)}
    ${resultPanel(result, values)}
    <form method="post" action="/quote" novalidate>
      ${radioGroup("product", "What do you want to insure?", Object.entries(PRODUCTS).map(([k, p]) => [k, p.label]), input, errors)}
      ${textField("sumInsured", "Value to insure", "The car's market value, or the cost to rebuild the home.", input, errors)}
      ${textField("age", "Your age", "In years, from 18 to 100.", input, errors)}
      ${textField("claims", "Claims in the last 5 years", "From 0 to 5. Enter 0 if you have made none.", input, errors)}
      ${radioGroup("excess", "Excess you would pay on a claim", Object.keys(EXCESSES).map((e) => [e, e]), input, errors)}
      <button type="submit">Get quote</button>
    </form>
  </main>
</body>
</html>`;
}
