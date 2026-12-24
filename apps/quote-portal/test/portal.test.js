import assert from "node:assert/strict";
import { after, before, test } from "node:test";
import { quote, validate } from "../src/rating.js";
import { createApp } from "../src/server.js";

const good = { product: "motor", age: "40", sumInsured: "20,000", claims: "0", excess: "500" };
let server, base;

before(async () => {
  server = createApp().listen(0);
  await new Promise((resolve) => server.once("listening", resolve));
  base = `http://127.0.0.1:${server.address().port}`;
});
after(() => server.close());

const post = (fields) => fetch(`${base}/quote`, { method: "POST", body: new URLSearchParams(fields) });

test("rates a standard motor risk", () => {
  // 20,000 x 38/1000 = 760.00, less 15% for no claims = 646.00
  assert.deepEqual(quote(validate(good).values), { annual: 64600, monthly: 5384 });
});

test("young drivers and higher claims cost more, higher excess costs less", () => {
  const { values } = validate(good);
  const { annual } = quote(values);
  assert.ok(quote({ ...values, age: 20 }).annual > annual);
  assert.ok(quote({ ...values, claims: 2 }).annual > annual);
  assert.ok(quote({ ...values, excess: 1000 }).annual < annual);
});

test("applies the minimum premium", () => {
  assert.equal(quote({ product: "home", age: 40, sumInsured: 50000, claims: 0, excess: 500 }).annual, 18000);
});

test("rejects out-of-range, missing and prototype-key input", () => {
  const { errors } = validate({ product: "constructor", age: "17", sumInsured: "-5", claims: "9", excess: "1" });
  assert.deepEqual(Object.keys(errors).sort(), ["age", "claims", "excess", "product", "sumInsured"]);
  assert.equal(Object.keys(validate({}).errors).length, 5);
});

test("serves the form with security headers", async () => {
  const res = await fetch(base);
  assert.equal(res.status, 200);
  assert.match(res.headers.get("content-security-policy"), /default-src 'none'/);
  assert.match(await res.text(), /Get a quote/);
});

test("returns a quote", async () => {
  const res = await post(good);
  assert.equal(res.status, 200);
  assert.match(await res.text(), /646\.00/);
});

test("reports errors and escapes the submitted value", async () => {
  const res = await post({ ...good, age: '"><script>x</script>' });
  const body = await res.text();
  assert.equal(res.status, 422);
  assert.match(body, /href="#age"/);
  assert.doesNotMatch(body, /<script>/);
});

test("rejects oversized bodies and unknown paths", async () => {
  assert.equal((await post({ age: "1".repeat(20_000) })).status, 413);
  assert.equal((await fetch(`${base}/nope`)).status, 404);
});
