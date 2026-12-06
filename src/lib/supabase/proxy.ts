import { createServerClient } from "@supabase/ssr";
import { NextResponse, type NextRequest } from "next/server";

import type { Database } from "@/types/database";

import { supabaseEnv } from "./env";

// リクエストのたびにセッションを確かめ、期限が近ければ更新して Cookie を書き直す
// (Phase 0 ではリダイレクトはしない。ログインしていない人の振り分けは Phase 1 で足す)
export async function updateSession(request: NextRequest) {
  let response = NextResponse.next({ request });
  const { url, publishableKey } = supabaseEnv();

  const supabase = createServerClient<Database>(url, publishableKey, {
    cookies: {
      getAll() {
        return request.cookies.getAll();
      },
      setAll(cookiesToSet, headers) {
        cookiesToSet.forEach(({ name, value }) => request.cookies.set(name, value));
        response = NextResponse.next({ request });
        cookiesToSet.forEach(({ name, value, options }) =>
          response.cookies.set(name, value, options),
        );
        // Cookie を書いたレスポンスを CDN にキャッシュさせない(他人にセッションが渡るのを防ぐ)
        Object.entries(headers ?? {}).forEach(([key, value]) => response.headers.set(key, value));
      },
    },
  });

  // createServerClient と getClaims の間に処理を挟まない(突然ログアウトする原因になる)
  // getClaims は JWT の署名を検証する。getSession は検証しないので、サーバーでは使わない
  await supabase.auth.getClaims();

  // 別のレスポンスを返すときも、この response の Cookie とヘッダーを引き継ぐこと
  return response;
}
