import "server-only";

import { createServerClient } from "@supabase/ssr";
import { cookies } from "next/headers";

import type { Database } from "@/types/database";

import { supabaseEnv } from "./env";

// Server Component・Server Action・Route Handler から使う Supabase クライアント
// リクエストごとに Cookie が違うので、グローバル変数に入れて使い回さず、毎回作る
export async function createClient() {
  const cookieStore = await cookies();
  const { url, publishableKey } = supabaseEnv();

  return createServerClient<Database>(url, publishableKey, {
    cookies: {
      getAll() {
        return cookieStore.getAll();
      },
      setAll(cookiesToSet) {
        try {
          cookiesToSet.forEach(({ name, value, options }) => cookieStore.set(name, value, options));
        } catch {
          // Server Component からは Cookie を書けない。
          // セッションの更新は proxy.ts がするので、ここでは無視してよい
        }
      },
    },
  });
}
