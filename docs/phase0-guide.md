# Phase 0 のコード解説

Phase 0(プロジェクトのセットアップ)で作ったものを、Supabase と Vercel が初めての人向けに解説します。Next.js の基本(ページ、コンポーネント、`app/` ディレクトリ)は知っている前提です。

この時点では、画面は「Supabase に接続できました。」と出るだけです。Phase 0 で作ったのは**アプリを作るための土台**(接続、型、テスト、CI)で、機能は Phase 1 から作ります。

---

## 1. 全体の登場人物

### 本番(Phase 9 以降)

```mermaid
flowchart LR
  B[ブラウザ / スマホ] -->|画面の表示・操作| V[Vercel<br/>Next.js が動く]
  V -->|データの読み書き<br/>ログイン| S[Supabase<br/>Postgres + 認証 + API]
  B -.->|一部はブラウザから直接| S
```

| 名前 | 何をするか | 例えるなら |
|---|---|---|
| **Next.js** | 画面を作り、サーバー側の処理(Server Components、Server Actions)を動かす | アプリ本体 |
| **Vercel** | Next.js を動かすホスティングサービス。GitHub に push すると自動でビルドして公開してくれる | アプリを置くレンタルサーバー(Next.js 専用で、設定がほぼいらない) |
| **Supabase** | Postgres(データベース)に、ログインの仕組みと API を付けて貸してくれるサービス | データベース + ログイン機能のセット |

**Vercel は Phase 0 では使っていません。** 使うのは Phase 9(デプロイ)からです。ローカルでは `npm run dev` が Vercel の代わりになります。

### ローカル(今)

```mermaid
flowchart LR
  B[ブラウザ<br/>127.0.0.1:3000] --> N[npm run dev<br/>Next.js]
  N --> K[Supabase の入口<br/>127.0.0.1:54321]
  subgraph Docker["Docker の中(npm run db:start で起動)"]
    K --> A[認証<br/>GoTrue]
    K --> R[REST API<br/>PostgREST]
    R --> P[(Postgres<br/>:54322)]
    A --> P
    A --> M[Mailpit<br/>:54324]
    ST[Studio<br/>:54323] --> P
  end
```

`npm run db:start`(中身は `supabase start`)を実行すると、**本物の Supabase と同じ部品が Docker のコンテナとして手元で動きます**。インターネット上の Supabase にアカウントを作らなくても開発できます。

| 部品 | ポート | 役割 |
|---|---|---|
| API の入口(Kong) | 54321 | アプリはここにだけつなぐ。中で認証や REST API に振り分けられる |
| Postgres | 54322 | データベース本体。マイグレーション(`supabase/migrations/`)が当たっている |
| Studio | 54323 | ブラウザで開ける管理画面。テーブルの中身を見たり、SQL を実行したりできる |
| Mailpit | 54324 | **ローカル専用の偽のメールボックス**。ログインのメールは本物のアドレスには届かず、全部ここに溜まる |
| 認証(GoTrue) | — | ログイン、ログインコードのメール送信、セッションの発行 |
| REST API(PostgREST) | — | テーブルや RPC(DB の関数)を、HTTP で呼べるようにする |

ブラウザで http://127.0.0.1:54323 を開くと Studio、http://127.0.0.1:54324 を開くと Mailpit が見られます。

---

## 2. Supabase の考え方(ここが一番大事)

### 2.1 ブラウザから DB を直接さわれる。だから RLS で守る

普通の Web アプリ(Rails など)では、DB にさわれるのはサーバーだけです。ブラウザはサーバーに頼み、サーバーが権限を確かめてから DB を読み書きします。

Supabase は、**ブラウザからも DB の API を直接呼べます**。そのために使うのが **publishable key**(公開してよい鍵)です。この鍵はブラウザに配られるので、誰でも見られます。

それでも安全なのは、**DB の中に「誰がどの行を読み書きできるか」のルールを書いている**からです。これを **RLS(Row Level Security、行単位のセキュリティ)** と呼びます。

```
例: families テーブルのルール
「ログインしている人が、その家族のメンバーである行だけ読める」
```

- ログインした人の ID は、DB の中で `auth.uid()` という関数で取り出せます。
- このアプリのマイグレーション(`supabase/migrations/20261128000000_init.sql`)には、すべてのテーブルに RLS が書いてあります。
- RLS を付け忘れたテーブルは誰でも読み書きできてしまいます。そのため、付け忘れを見つけるテストも用意しました(後で説明)。

Rails で言えば、「モデルの権限チェックを、アプリではなく DB に書いている」イメージです。アプリのコードにバグがあっても、DB が最後の砦になります。

### 2.2 2種類の鍵

| 鍵 | どこで使う | 権限 |
|---|---|---|
| **publishable key**(`sb_publishable_...`) | ブラウザ・サーバーの両方 | RLS に従う。公開してよい |
| **secret key**(`sb_secret_...`、旧 service_role key) | サーバーの裏方だけ(Phase 8 のメール送信など) | **RLS を無視して何でもできる**。絶対にブラウザに出さない |

Phase 0 で使っているのは publishable key だけです。ローカルの鍵は Supabase CLI が全員に同じ値を配っているもので、秘密ではありません(本番の鍵は別物です)。

### 2.3 ログインの状態は Cookie で持つ

Supabase でログインすると、**JWT**(ログインした人の情報を入れて署名した文字列)が発行されます。このアプリでは、それを **Cookie** に入れて持ちます。

- Cookie に入れておくと、ブラウザがページを開くたびに Next.js のサーバーへ自動で送られます。
- サーバー側(Server Components)でも「誰がログインしているか」が分かり、その人の権限で DB を読めます。
- JWT には期限があります(1時間ほど)。期限が来る前に、新しいものに取り替える必要があります。これを**セッションの更新**と呼び、後で説明する `src/proxy.ts` が担当します。

---

## 3. フォルダの地図

```
oyamori/
├── src/
│   ├── app/                    … Next.js のページ(App Router)
│   │   ├── layout.tsx          … 全ページ共通の外枠
│   │   ├── page.tsx            … トップページ(今は接続確認だけ)
│   │   └── globals.css         … Tailwind とデザインの色・フォント
│   ├── components/ui/          … shadcn/ui の部品(ボタン、入力欄など)
│   ├── lib/
│   │   ├── supabase/           … Supabase につなぐためのファイル ★
│   │   └── utils.ts            … クラス名を組み合わせる cn()
│   ├── types/database.ts       … DB から自動生成した型 ★
│   └── proxy.ts                … 全リクエストの前に動く処理(セッションの更新) ★
├── supabase/
│   ├── config.jsonc            … ローカル Supabase の設定
│   ├── migrations/             … DB の設計図(SQL)
│   └── tests/database/         … DB のテスト(pgTAP) ★
├── e2e/                        … ブラウザを動かすテスト(Playwright)
├── .github/workflows/ci.yml    … GitHub に push したときの自動チェック ★
├── docs/                       … 仕様書・計画書・このドキュメント
├── .env.local.example          … 環境変数の見本
├── CLAUDE.md / AGENTS.md       … AI(Claude など)向けの開発ルール
└── package.json                … 使うライブラリと npm のコマンド
```

★ を付けたところを、順に説明します。

---

## 4. Supabase につなぐファイル(`src/lib/supabase/`)

Supabase のクライアント(DB やログインの機能を呼ぶためのオブジェクト)を作るファイルです。**どこで動くかによって作り方が違う**ので、3つに分けています。

| ファイル | どこで使う | Cookie の扱い |
|---|---|---|
| `client.ts` | Client Component(`"use client"` のファイル)。ブラウザで動く | ブラウザが自動で読み書きする |
| `server.ts` | Server Component、Server Action、Route Handler | Next.js の `cookies()` で読み書きする |
| `proxy.ts` | `src/proxy.ts`(全リクエストの前) | リクエストとレスポンスの Cookie を直接さわる |

使う側は、どれも `createClient()` を呼ぶだけです。

```ts
// Server Component の例(Phase 1 以降でこう使う)
import { createClient } from "@/lib/supabase/server";

export default async function Page() {
  const supabase = await createClient();
  const { data } = await supabase.from("families").select("id, name");
  // RLS により、ログインしている人が所属する家族だけが返る
}
```

### `env.ts` — 接続先を読む

```ts
const url = process.env.NEXT_PUBLIC_SUPABASE_URL;
const publishableKey = process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY;
```

- 値は `.env.local` に書きます(`.env.local.example` が見本)。`.env.local` は git に入りません。
- `NEXT_PUBLIC_` で始まる環境変数は、**ブラウザ用のコードにも埋め込まれます**。だから公開してよい値(URL と publishable key)だけに付けます。secret key には絶対に付けません。
- 値がないときは「`.env.local` に設定してください」というエラーを出します。設定忘れにすぐ気づけるようにするためです。

### `client.ts` — ブラウザ用

```ts
export function createClient() {
  const { url, publishableKey } = supabaseEnv();
  return createBrowserClient<Database>(url, publishableKey);
}
```

`<Database>` は、後で説明する自動生成の型です。これを渡すと、`supabase.from("families")` の結果に型が付きます。

### `server.ts` — サーバー用

```ts
import "server-only"; // ← ブラウザ用のコードから import するとビルドエラーにする

export async function createClient() {
  const cookieStore = await cookies();
  return createServerClient<Database>(url, publishableKey, {
    cookies: {
      getAll() { return cookieStore.getAll(); },
      setAll(cookiesToSet) {
        try { /* Cookie を書く */ } catch { /* Server Component からは書けないので無視 */ }
      },
    },
  });
}
```

- Supabase のライブラリに、「Cookie はこうやって読み書きしてね」という方法(`getAll` / `setAll`)を渡しています。
- **リクエストごとに新しく作ります。** Cookie は人によって違うので、グローバル変数に入れて使い回すと、他人のログイン状態が混ざる危険があるためです。
- Server Component からは Cookie を書けない(Next.js の決まり)ので、書こうとしたときのエラーは無視します。Cookie の書き換えは `proxy.ts` が担当するので、問題ありません。

### `proxy.ts` と `src/proxy.ts` — セッションの更新

`src/proxy.ts` は、**ページを開くたびに、ページの処理より先に動く**ファイルです。Next.js 15 までは `middleware.ts` という名前でしたが、Next.js 16 で `proxy.ts` に変わりました(中身の役割は同じです)。

```ts
// src/proxy.ts
export async function proxy(request: NextRequest) {
  return await updateSession(request);
}
export const config = {
  matcher: ["/((?!_next/static|_next/image|favicon.ico|.*\\.(?:svg|png|jpg|jpeg|gif|webp)$).*)"],
};
```

`matcher` は「どのパスで動かすか」の指定です。画像や JavaScript などの静的なファイルでは動かしません(無駄なので)。

実際の処理は `src/lib/supabase/proxy.ts` の `updateSession` です。

```mermaid
sequenceDiagram
  participant B as ブラウザ
  participant P as proxy.ts
  participant S as Supabase(認証)
  participant Pg as ページ(Server Component)
  B->>P: ページを開く(Cookie に JWT)
  P->>P: getClaims() で JWT の署名を確かめる
  alt JWT の期限が近い
    P->>S: 新しい JWT をください
    S-->>P: 新しい JWT
    P->>P: Cookie を新しい JWT に書き換える
  end
  P->>Pg: ページの処理へ(新しい Cookie で)
  Pg-->>B: 画面 + 新しい Cookie
```

コードの中の注意書きには、それぞれ理由があります。

- **`getClaims()` を使い、`getSession()` は使わない。** `getClaims()` は JWT の署名を確かめます。`getSession()` は Cookie の中身をそのまま信じるので、偽の Cookie を作られると騙されます。
- **`createServerClient` と `getClaims()` の間に処理を挟まない。** 挟むと、セッションの更新がうまくいかず、突然ログアウトする原因になります(Supabase 公式の注意)。
- **最後に `response` をそのまま返す。** 書き換えた Cookie はこの `response` に載っています。別のレスポンスを作って返すと、新しい Cookie がブラウザに届きません。
- **`headers` を `response` に付ける。** Cookie を書いたレスポンスを CDN(Vercel などのキャッシュ)が保存すると、他の人に同じ Cookie が配られてしまいます。それを防ぐ「キャッシュしないで」というヘッダーです。

Phase 0 では、ログインしていない人をログイン画面に飛ばす処理はまだ入れていません。Phase 1 で足します。

---

## 5. DB の型(`src/types/database.ts`)

Supabase CLI が、**ローカルの DB を見て TypeScript の型を自動で作ります**。

```sh
npm run db:types
# 中身: supabase gen types typescript --schema public > src/types/database.ts
#       (そのあと Prettier で整形)
```

作られる型の一部:

```ts
export type Database = {
  public: {
    Tables: {
      families: {
        Row:    { id: string; name: string; created_at: string; ... } // 読んだときの形
        Insert: { id?: string; name: string; ... }                     // 追加するときの形
        Update: { id?: string; name?: string; ... }                    // 更新するときの形
      };
      ...
    };
    Functions: {
      create_expense: { Args: { p_family_id: string; p_amount: number; ... }; Returns: string };
      ...
    };
    Enums: {
      expense_funding: "parent_account" | "advance" | "split";
      ...
    };
  };
};
```

- テーブルの列、RPC の引数、enum の値が、すべて型になります。列名を打ち間違えると、エディタが赤線を出します。
- **このファイルは手で編集しません。** マイグレーションを変えたら `npm run db:types` で作り直します。
- CI では、作り直した型がコミットされたものと同じかを確かめます。更新を忘れると CI が落ちます。

Rails の `schema.rb` に近いですが、こちらは「アプリが DB を正しく使っているか」をコンパイルの時点で確かめるのに使います。

---

## 6. 画面(`src/app/`)

### `layout.tsx`

- `<html lang="ja">` にしています(読み上げソフトや翻訳機能が、日本語として扱うため)。
- `viewport` で、スマホの画面幅に合わせて表示します。
- `<Toaster />` は、画面の下に出る短いお知らせ(「保存しました」など)の置き場です。shadcn/ui の Sonner を使っています。

### `globals.css`

- Tailwind CSS の読み込みと、shadcn/ui の色の設定です。
- フォントは、**Web フォントを読み込まず、端末にある日本語フォント**(iPhone ならヒラギノ、Android なら Noto Sans JP)を使います。日本語の Web フォントはファイルが大きく、スマホで表示が遅くなるためです。

### `page.tsx` — Suspense で囲んでいる理由

```tsx
export default function Home() {
  return (
    <main>
      <Card>
        ...
        <Suspense fallback={<p>接続を確認しています…</p>}>
          <ConnectionStatus />   {/* ← ここだけ Cookie を読み、Supabase に問い合わせる */}
        </Suspense>
      </Card>
    </main>
  );
}
```

Next.js 16 で新しく作ったプロジェクトは、**Cache Components** という仕組みが最初からオンになっています(`next.config.ts` の `cacheComponents: true`)。

- ページのうち、**誰が見ても同じ部分**(枠やタイトル)は、ビルドのときに HTML を作っておきます。すぐに表示できます。
- **人によって変わる部分**(Cookie を読む部分)は、リクエストのたびに作り、できたら後から流し込みます。
- その境目を `<Suspense>` で示します。囲み忘れると `npm run build` がエラーになります(実際にこのエラーが出たので直しました)。

Next.js 14 の頃の「ページ全体が静的か動的か」より、細かく分けられるようになったと考えてください。このアプリのほとんどの画面はログインした人ごとに中身が変わるので、Phase 1 以降も「データを読む部分を Suspense で囲む」が基本の形になります。

### `components/ui/`

[shadcn/ui](https://ui.shadcn.com/) の部品です。ライブラリとしてインストールするのではなく、**部品のソースコードをプロジェクトにコピーして使う**方式です。見た目を変えたいときは、このファイルを直接直します。Button、Input、Card、Dialog(モーダル)、Sheet(下から出るパネル)、Select、Sonner(お知らせ)を入れました。

---

## 7. ローカル Supabase の設定(`supabase/`)

### `config.jsonc`

`supabase init` が作った設定ファイルです(Supabase CLI v3 から、名前が `config.toml` から `config.jsonc` に変わりました)。ポート、Postgres のバージョン(17)、ログインメールの設定などが書いてあります。

- **ローカル用の設定**です。本番の Supabase の設定は、Supabase のダッシュボードで別に行います。
- Phase 0 では、作られたまま変えていません。Phase 1 で、ログインのメールを「リンク」から「6桁のコード」に変えるときに編集します。

### `migrations/`

DB の設計図です。`npm run db:start` や `npm run db:reset` で、ファイル名の順に当たります。

- `db:reset` は、**DB を空にしてマイグレーションを当て直します**。ローカルのデータは消えるので注意してください。
- 本番に当てる(Phase 9 の `supabase db push`)までは、初期マイグレーションを直接直してかまいません。本番に当てた後は、変更のたびに新しいファイルを足します。

---

## 8. テスト

このプロジェクトには、目的の違う3種類のテストがあります。

| 種類 | 道具 | 何を確かめるか | コマンド | 置き場所 |
|---|---|---|---|---|
| 単体テスト | Vitest | 計算などのロジック(Phase 5 の負担額の計算など) | `npm test` | `src/**/*.test.ts` |
| DB のテスト | pgTAP | RLS と RPC。「他人の家族は見えない」「払いすぎの送金は記録できない」など | `npm run db:test` | `supabase/tests/` |
| E2E テスト | Playwright | 本物のブラウザ(スマホの画面幅)で画面を操作する | `npm run test:e2e` | `e2e/` |

### 8.1 DB のテスト(pgTAP)が一番大事

このアプリの権限チェックとお金の計算は、ほとんどが DB の中(RLS と RPC)にあります。そのため、**DB のテストが安全の要**です。

pgTAP は、SQL でテストを書くための道具です。

```sql
begin;                                     -- テストを1つのトランザクションにする
select no_plan();

-- 「姉」としてログインしている状態にする
set local role authenticated;
set local request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000000';

-- エラーになるはずの操作
select throws_ok(
  $$select public.create_family('山田家')$$,
  'onboarding required',
  'オンボーディング前は家族を作れない');

-- 値を確かめる
select is((select count(*) from families)::int, 0, '部外者には家族が見えない');

select * from finish();
rollback;                                  -- 最後に全部取り消す(DB は汚れない)
```

- **`set local role authenticated`** は、「ログインした利用者」の権限に切り替える命令です。これで RLS が効く状態になります(切り替えないと、管理者の権限なので RLS が効きません)。
- **`request.jwt.claim.sub`** に入れた ID が、`auth.uid()`(ログインしている人の ID)として扱われます。これを書き換えて、姉・私・兄・部外者を行き来します。
- **最後に `rollback`** するので、テストを何回動かしても DB にゴミが残りません。
- トランザクションの中では `now()`(今の時刻)が変わりません。そのため「参加した順番」が要るテストでは、時刻を直接入れています。

`scenario.test.sql` には、仕様書で決めたことを確かめる 117 件のチェックが、家族を作るところから順に書いてあります。`rls_enabled.test.sql` は、**RLS を付け忘れたテーブルがないか**を確かめます。

### 8.2 E2E テストと Mailpit

`e2e/smoke.spec.ts` は、今は2つだけです。

1. トップページを開き、「Supabase に接続できました。」が出ること
2. ログインのメールを送ると、Mailpit に届くこと

`e2e/helpers/mailpit.ts` は、**Mailpit の API から、届いたメールを取り出す**道具です。Phase 1 からは、メールの中の6桁のコードを取り出し、ログインまで自動でテストします(人の手でメールを見なくて済みます)。

Playwright の設定(`playwright.config.ts`)では、テストの前に `npm run dev` を自動で起動します。画面はスマホ(Pixel 7)の幅で確かめます。

---

## 9. コードの品質を保つ道具

| 道具 | 役割 | コマンド |
|---|---|---|
| ESLint | バグになりやすい書き方を見つける | `npm run lint` |
| Prettier | 書式(インデント、改行、Tailwind のクラスの並び順)をそろえる | `npm run format`(直す)/ `npm run format:check`(確かめるだけ) |
| TypeScript | 型のチェック | `npm run typecheck` |

- Prettier の対象から、`docs/`(手で書いたドキュメント)、`supabase/config.jsonc`(CLI が作るファイル)、SQL を外しています。
- ESLint と Prettier がぶつからないように、`eslint-config-prettier` で ESLint の書式のルールを切っています。

---

## 10. CI(`.github/workflows/ci.yml`)

GitHub に push したり、Pull Request を作ったりすると、**GitHub のサーバーで自動的にチェックが走ります**。これを CI(継続的インテグレーション)と呼び、GitHub Actions という仕組みで動かします。

2つのジョブが並んで動きます。

| ジョブ | やること |
|---|---|
| `app` | 書式 → lint → 型 → 単体テスト → 本番ビルド |
| `db` | GitHub のサーバーでローカル Supabase を起動 → pgTAP のテスト → 型の生成漏れのチェック |

- `db` のジョブでは、テストに要らない部品(Studio など)は起動しないようにして、速くしています。
- どれか1つでも失敗すると、GitHub の画面に ✕ が付きます。Pull Request で「壊れたコードを main に入れない」ための見張り役です。
- Phase 0 の完了条件の「CI が通る」は、最初に push したときに確かめます。

---

## 11. 毎日の開発の流れ

```sh
# 1. Docker Desktop を起動しておく

# 2. ローカルの Supabase を起動(止めていた場合)
npm run db:start

# 3. 開発サーバーを起動
npm run dev            # → http://127.0.0.1:3000

# --- DB を変えたとき ---
npm run db:reset       # マイグレーションを当て直す(ローカルのデータは消える)
npm run db:types       # 型を作り直す
npm run db:test        # DB のテスト

# --- コミットの前 ---
npm run format && npm run lint && npm run typecheck && npm test

# 4. 作業が終わったら(Docker の負荷を下げたいとき)
npm run db:stop
```

困ったときの見る場所:

| 知りたいこと | 見る場所 |
|---|---|
| テーブルの中身 | Studio(http://127.0.0.1:54323)の Table Editor |
| 送られたメール | Mailpit(http://127.0.0.1:54324) |
| URL と鍵 | `npx supabase status` |
| Supabase のログ | Studio の Logs |

`127.0.0.1` と `localhost` はどちらも自分の PC を指しますが、**`127.0.0.1` に統一してください**。Cookie はアドレスごとに別に保存されるので、混ぜるとログインが外れたように見えます。Supabase の設定(`site_url`)も `127.0.0.1` になっています。

---

## 12. Vercel について(Phase 9 の予習)

Phase 0 では使いませんが、仕組みだけ知っておくと後が楽です。

1. Vercel のアカウントを作り、GitHub のリポジトリ(kenyu0622/oyamori)をつなぐ。
2. 環境変数(本番の Supabase の URL と publishable key)を Vercel の画面に登録する。
3. 以後は、**main に push するたびに、Vercel が自動でビルドして公開します**。
4. Pull Request を作ると、その変更だけを試せる**プレビュー用の URL**も自動で作られます。

ローカルの `npm run build` が通っていれば、Vercel でもほぼ同じようにビルドできます。CI で毎回 `npm run build` しているのはそのためです。

本番の Supabase は、Supabase のサイトでプロジェクトを作り(東京リージョン)、`supabase db push` でマイグレーションを当てます。ローカルと本番で同じマイグレーションを使うので、手元で動いた DB がそのまま本番になります。

---

## 13. 用語集

| 用語 | 意味 |
|---|---|
| RLS | Row Level Security。「誰がどの行を読み書きできるか」を DB に書くルール |
| RPC | DB の中に書いた関数を、アプリから呼ぶこと。このアプリでは、お金や家族の変更は必ず RPC を通す |
| `auth.uid()` | DB の中で、ログインしている人の ID を返す関数 |
| JWT | ログインした人の情報に署名を付けた文字列。Cookie に入れて持つ |
| publishable key | 公開してよい Supabase の鍵。RLS に従う |
| secret key | RLS を無視できる Supabase の鍵。サーバーの裏方だけで使う |
| マイグレーション | DB の設計図を、変更の順にファイルにしたもの |
| Mailpit | ローカル用の偽のメールボックス |
| Studio | Supabase の管理画面 |
| proxy.ts | Next.js 16 で、全リクエストの前に動く処理(旧 middleware.ts) |
| Cache Components | Next.js 16 の仕組み。ページの中の「誰でも同じ部分」と「人ごとに違う部分」を分け、Suspense で境目を示す |
| pgTAP | SQL でテストを書く道具 |
| CI | push のたびに自動でテストやビルドを走らせる仕組み(GitHub Actions) |
