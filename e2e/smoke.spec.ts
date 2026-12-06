import { createClient } from "@supabase/supabase-js";
import { expect, test } from "@playwright/test";

import { latestMailText } from "./helpers/mailpit";

test("トップページが表示され、Supabase に接続できる", async ({ page }) => {
  await page.goto("/");
  await expect(page.getByText("Supabase に接続できました。")).toBeVisible();
});

// Phase 0 では、ログインのメールが Mailpit に届くことだけを確かめる
// (今のメールは Supabase 標準のリンク形式。6 桁のコードにするのは Phase 1 で、
//  そのときに latestOtpCode でコードを取り出してログインするテストに置き換える)
test("ログインのメールが Mailpit に届く", async () => {
  const supabase = createClient(
    process.env.NEXT_PUBLIC_SUPABASE_URL!,
    process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY!,
  );
  const email = `smoke-${Date.now()}@example.com`;
  const since = new Date();
  const { error } = await supabase.auth.signInWithOtp({ email });
  expect(error).toBeNull();

  const text = await latestMailText(email, { since });
  expect(text.length).toBeGreaterThan(0);
});
