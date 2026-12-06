@AGENTS.md

# おやもり

きょうだいで親の介護(活動・費用・精算)を分担するアプリ。Next.js(App Router)+ Supabase。

## コマンド

| やること                                   | コマンド                                                             |
| ------------------------------------------ | -------------------------------------------------------------------- |
| ローカルの Supabase を起動 / 停止          | `npm run db:start` / `npm run db:stop`                               |
| DB を作り直す(マイグレーションを当て直す)  | `npm run db:reset`                                                   |
| DB のテスト(pgTAP、`supabase/tests/`)      | `npm run db:test`                                                    |
| DB の型を作り直す(`src/types/database.ts`) | `npm run db:types`                                                   |
| 開発サーバー                               | `npm run dev`(http://127.0.0.1:3000)                                 |
| lint / 型 / 単体テスト / 書式              | `npm run lint` / `npm run typecheck` / `npm test` / `npm run format` |
| E2E(Supabase と Next.js を使う)            | `npm run test:e2e`                                                   |

- ローカルのメールは Mailpit(http://127.0.0.1:54324)に届く
- `.env.local` は `.env.local.example` を見て作る。値は `npx supabase status` で分かる
- `supabase/config.jsonc` を変えるときは、先に利用者に確認する

# 開発規約

- 仕様の正は docs/requirements.md。実装は docs/PLAN.md の Phase の順に進め、完了条件を満たしたらチェックを入れる
- 設計判断の理由は docs/plan-review.md にある。仕様を変えるときは requirements.md と PLAN.md の両方を更新し、理由を plan-review.md に残す
- DB 変更は必ず新しいマイグレーションファイルで行う(既存ファイルは編集しない)。ただし本番に適用する前(Phase 9 の `supabase db push` まで)は、初期マイグレーション `20261128000000_init.sql` を直接直してよい
- マイグレーションを追加したら `npm run db:types` で型を更新する
- 新しいテーブルには RLS と pgTAP テストを同じ PR で追加する
- 記録は profiles ではなく family_members を指す。「やった人・払った人」と「入力した人(recorded_by / recorded_by_member_id)」を混同しない。入力した人の名前は recorded_by_member_id から出す
- families / family_members / family_invites / expenses / expense_shares / settlements / family_audit_logs / ownership_claims は RPC 経由でのみ変更する。重要な操作は RPC の中で操作履歴に書く
- 内部用の関数は private スキーマに置く。security definer の関数には set search_path = '' を付ける
- メール通知は RPC の中で `private.notify_members` を呼んで積む。Server Action から直接メールを送らない
- データの取得は Server Components、変更は Server Actions。入力は Zod で検証する
- Supabase のクライアントは `src/lib/supabase/` のものを使う。サーバーで認可に使うのは `getClaims()`(`getSession()` は検証しないので使わない)
- 金額は integer の円。日付は日本時間(Asia/Tokyo)で扱う
- service_role キーはクライアントに出さない。通常はユーザーのセッションで RLS に任せる
- UI はモバイルファースト。文言は日本語、です・ます調でやさしく
- コミット前に lint / typecheck / test を通す
