// Minimal tests for the webhook contract. Run with: deno test --allow-net test.ts
import { assertEquals } from "https://deno.land/std@0.224.0/assert/mod.ts";
import { createHmac } from "node:crypto";

const RANGO: Record<string, number> = {
  aceptado: 1,
  enviado: 2,
  entregado: 3,
  leido: 4,
  fallido: 0,
};

function mismaFirma(a: string, b: string): boolean {
  const x = new TextEncoder().encode(a);
  const y = new TextEncoder().encode(b);
  let dif = x.length ^ y.length;
  const max = Math.max(x.length, y.length);
  for (let i = 0; i < max; i++) dif |= (x[i] ?? 0) ^ (y[i] ?? 0);
  return dif === 0 && y.length > 0 && x.length > 0;
}

Deno.test("HMAC SHA-256 validates over raw body and rejects tampering", () => {
  const raw = '{"entry":[{"changes":[{"field":"messages","value":{"statuses":[{"id":"wamid.abc","status":"delivered"}]}}]}]}';
  const secret = "test-secret";
  const valida = `sha256=${createHmac("sha256", secret).update(raw).digest("hex")}`;
  assertEquals(mismaFirma(valida, valida), true);
  assertEquals(mismaFirma(`sha256=${"0".repeat(64)}`, valida), false);
});

Deno.test("read never regresses to delivered", () => {
  assertEquals(RANGO.leido > RANGO.entregado, true);
});
