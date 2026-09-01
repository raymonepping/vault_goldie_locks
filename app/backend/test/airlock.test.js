import test from "node:test";
import assert from "node:assert/strict";
import { canonicalJson, validateAirlockPath } from "../src/airlock.js";

test("canonicalJson produces stable object ordering", () => {
  assert.equal(canonicalJson({ z: 1, a: { d: 4, b: 2 } }), '{"a":{"b":2,"d":4},"z":1}');
});

test("AirLock accepts only the static KV subtree", () => {
  assert.equal(validateAirlockPath("changing-locks/static/customer-api"), "changing-locks/static/customer-api");
  assert.throws(() => validateAirlockPath("changing-locks/config"), /below/);
  assert.throws(() => validateAirlockPath("changing-locks/static/../migration"), /unsupported/);
});
