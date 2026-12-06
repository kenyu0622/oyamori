import { Suspense } from "react";

import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import { createClient } from "@/lib/supabase/server";

// Phase 0 の仮のトップページ。ローカルの Supabase につながるかだけを確かめる
// (Phase 1 でログイン画面と振り分けに置き換える)
export default function Home() {
  return (
    <main className="mx-auto flex w-full max-w-md flex-1 flex-col justify-center p-4">
      <Card>
        <CardHeader>
          <CardTitle>おやもり</CardTitle>
        </CardHeader>
        <CardContent className="text-sm text-muted-foreground">
          {/* Cookie を読む部分はリクエストのたびに動くので、Suspense で囲む(Cache Components の決まり) */}
          <Suspense fallback={<p>接続を確認しています…</p>}>
            <ConnectionStatus />
          </Suspense>
        </CardContent>
      </Card>
    </main>
  );
}

async function ConnectionStatus() {
  const supabase = await createClient();
  // ログインしていなくても呼べる。RLS で 0 件になるが、エラーにならなければ接続できている
  const { error } = await supabase.from("families").select("id", { count: "exact", head: true });

  if (error) {
    return <p role="alert">Supabase に接続できません: {error.message}</p>;
  }
  return <p>Supabase に接続できました。</p>;
}
