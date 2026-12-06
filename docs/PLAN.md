# きょうだい介護分担アプリ 実装計画書

> Claude Code に「docs/PLAN.md を読んで Phase 0 から進めて」と指示して使う想定。
> アプリの仕様(何をするか)は `docs/requirements.md`(要件定義書)が正。この計画書は「どう作るか・どの順で作るか」を書く。
> 各 Phase は「完了条件」をすべて満たしてから次へ進む。
> 設計判断の経緯と理由は `docs/plan-review.md` にまとめてある(2026-11-28 のレビュー)。

---

## 1. プロダクト概要

**一言で**: 離れて暮らすきょうだいが、親の介護の「誰が何をしたか」「誰がいくら出したか」を共有し、不公平感なく分担するためのアプリ。

**解決する課題**
- 介護の負担(時間・お金・手配)が見えず、きょうだい間で不公平感やトラブルが生まれる
- 立て替えた費用の精算が曖昧になる
- ケアマネ・病院などの連絡先や親の状態の情報が、一人に集中している

**ターゲット**: 親の介護が始まった/始まりそうな 30〜60代のきょうだい(2〜4人)

**使い方の前提**: きょうだい全員がアプリを使う必要はない。1人がまとめて記録し、他のきょうだいは「アカウントなしのメンバー」として登録しておき、精算のときは証跡(印刷用ページ)を見せる、という使い方もできる。

**MVP で検証したいこと**: 自分の家族で毎週使い続けられるか。知人の家族にも使ってもらえるか。

---

## 2. 技術スタック

| 領域 | 採用 | 備考 |
|---|---|---|
| フレームワーク | Next.js(App Router)+ TypeScript | Server Components + Server Actions 中心 |
| UI | Tailwind CSS + shadcn/ui | モバイルファースト |
| DB / 認証 | Supabase(Postgres, Auth, RLS) | 認証はメール OTP(6桁コード)。マジックリンクは使わない(理由は Phase 1) |
| Supabase 連携 | `@supabase/ssr` + `@supabase/supabase-js` | Cookie ベースのセッション |
| 型 | `supabase gen types typescript` で DB 型を生成 | `src/types/database.ts` |
| バリデーション | Zod | Server Action の入力検証 |
| テスト | Vitest(ロジック)、Playwright(E2E)、pgTAP(`supabase test db` で RLS と RPC) | |
| ホスティング | Vercel | |
| メール通知 | Resend(API で送信)+ Supabase Edge Functions + pg_cron / pg_net | 送るメールは DB の `notification_outbox` に積み、Edge Function がまとめて送る(Phase 8)。ログインコードのメールも Resend の SMTP から送る |
| 将来 | Stripe(有料プラン) | 導入しない |

各ライブラリは導入時点の最新安定版を使う。注意点:
- Next.js のメジャーバージョンによって、セッション更新ファイルの名前(`middleware.ts` / `proxy.ts`)が変わる
- Supabase は新しい API キー(publishable key / secret key)へ移行中。環境変数の名前(`..._ANON_KEY` か `..._PUBLISHABLE_KEY` か)は導入時に公式ドキュメントで確認する
- 初期スキーマは PostgreSQL 15 以上が必要(`on delete set null (列)` を使っている)。テストは `supabase/config.toml` の `major_version` と同じバージョンで回す

---

## 3. ドメインと用語

| 用語 | テーブル | 説明 |
|---|---|---|
| ユーザー | `profiles` | ログインできる人。`onboarded_at` が null なら初回ログイン。`last_family_id` は前回開いていた家族(ログイン後の遷移先) |
| 家族グループ | `families` | 介護を分担する単位。1ユーザーが複数に所属可 |
| メンバー | `family_members` | 家族の中の人。「アカウントあり」と「アカウントなし」の2種類だけ。`role` は owner / member。`share_weight` は新しく登録する費用の既定の分担割合(0 は「既定では負担しない」)。`display_name` は家族の中での呼び名 |
| アカウントなしのメンバー | `family_members`(`user_id` が null) | ログインしない人。他のメンバーが代理で記録する。最初からアカウントなしで登録した人と、記録を残して退出・退会した人(名前はそのまま)の両方を含む。後から本人が紐づけ用の招待で参加できる |
| 招待 | `family_invites` | トークン付きリンク。1回使ったら無効。有効期限 7 日。`member_id` があればアカウントなしメンバーへの紐づけ専用 |
| 介護対象 | `care_recipients` | 親。1家族に複数人可。呼び名(「母」など)で登録 |
| 連絡先 | `care_contacts` | ケアマネ・主治医・事業所など |
| 活動ログ | `activities` | 帰省、通院付き添い、電話、手続きなどの記録。`member_id` はやった人。入力した人は `recorded_by`(アカウント)と `recorded_by_member_id`(メンバー)の2列で持つ |
| 費用 | `expenses` | `funding` は下の3区分。`paid_by_member_id` は払った人。削除は論理削除(`deleted_at`) |
| 費用の負担 | `expense_shares` | `split` の費用について、誰がいくら(円)負担するかを登録時に確定させたもの |
| 送金 | `settlements` | 精算のための送金1件ごとの記録。編集不可、取り消しは論理削除。受け取った側が確認する |
| やること | `tasks` | 担当者(メンバー)・期限つき ToDo |
| 操作履歴 | `family_audit_logs` | 重要な操作の記録。改ざん不可。メンバー全員が見られる |
| オーナーの引き継ぎ申請 | `ownership_claims` | オーナーが操作できなくなったときの引き継ぎ手段 |
| 通知の設定 | `notification_preferences` | ユーザーごと・通知の種類ごとの受け取る / 受け取らない。行がなければ受け取る。引き継ぎの申請と、家族から外された通知はオフにできない |
| 送るメールの待ち行列 | `notification_outbox` | RPC が「送るメール」を積む。利用者からは読み書きできず、送信処理(service_role)だけが扱う。送り終えたら 30 日で消す |

**費用区分(`expense_funding`)**
- `parent_account`: 親の口座・財布から支出した(記録のみ。精算は不要)
- `advance`: きょうだいが立て替えた → 親のお金から返してもらう。「返金済み」を立て替えた本人かオーナーが記録する
- `split`: きょうだいで分担する → 登録時に `expense_shares` で負担額を確定させ、送金(`settlements`)で精算する

**精算額**: メンバーごとに `払った split の額 − 負担額 + 払った送金 − 受け取った送金`。正なら受け取る側、負なら払う側。今のメンバー構成には依存しないので、後から参加した人は参加前の費用を負担しない。記録を残して退出した人も、アカウントなしのメンバーとして精算の相手に残る。

### ER 図

`supabase/migrations/20261128000000_init.sql` の内容を図にしたもの。スキーマを変えたら、この図も更新する。

```mermaid
erDiagram
    profiles |o--o{ family_members : "user_id(アカウントなしは null)"
    profiles }o--o| families : "last_family_id(前回の家族)"
    families ||--o{ family_members : ""
    families ||--o{ family_invites : ""
    families ||--o{ care_recipients : ""
    families ||--o{ ownership_claims : ""
    families ||--o{ family_audit_logs : ""
    families |o--o{ notification_outbox : ""
    profiles ||--o{ notification_preferences : ""
    profiles |o--o{ notification_outbox : "recipient_user_id(招待は null)"
    family_members |o--o{ family_invites : "member_id(紐づけ先)"
    family_members ||--o{ activities : "member_id(やった人)"
    family_members ||--o{ expenses : "paid_by_member_id(払った人)"
    family_members ||--o{ expense_shares : "member_id(負担する人)"
    family_members ||--o{ settlements : "from_member_id(払う人)"
    family_members ||--o{ settlements : "to_member_id(受け取る人)"
    family_members |o--o{ tasks : "assignee_member_id(担当)"
    family_members ||--o{ ownership_claims : "claimant / owner"
    family_members |o--o{ family_audit_logs : "actor / target"
    expenses ||--|{ expense_shares : "split のときだけ"
    care_recipients |o--o{ care_contacts : ""
    care_recipients |o--o{ activities : ""
    care_recipients |o--o{ expenses : ""

    profiles {
        uuid id PK "auth.users と同じ"
        text display_name
        timestamptz onboarded_at "null なら初回ログイン"
        uuid last_family_id FK
    }
    families {
        uuid id PK
        text name
        uuid created_by FK "profiles"
    }
    family_members {
        uuid id PK
        uuid family_id FK
        uuid user_id FK "null ならアカウントなし"
        text display_name "家族の中での呼び名"
        member_role role "owner / member"
        numeric share_weight "0 以上。既定 1"
        timestamptz joined_at
    }
    family_invites {
        uuid token PK
        uuid family_id FK
        uuid member_id FK "紐づけ用なら入る"
        timestamptz expires_at "7 日"
        timestamptz used_at "1 回で無効"
        uuid used_by FK "profiles"
        text email "メール招待の宛先。参加したら消す"
    }
    care_recipients {
        uuid id PK
        uuid family_id FK
        text name "母・父など"
        text care_level "任意"
        text notes
    }
    care_contacts {
        uuid id PK
        uuid family_id FK
        uuid care_recipient_id FK
        text role "ケアマネ・主治医など"
        text name
        text phone
        text notes
    }
    activities {
        uuid id PK
        uuid family_id FK
        uuid member_id FK "やった人"
        uuid recorded_by FK "入力した人(profiles。権限用)"
        uuid recorded_by_member_id FK "入力した人(メンバー。表示用)"
        uuid care_recipient_id FK
        activity_kind kind
        int duration_minutes
        timestamptz occurred_at
        text note
    }
    expenses {
        uuid id PK
        uuid family_id FK
        uuid paid_by_member_id FK "払った人"
        uuid recorded_by FK "入力した人(profiles。権限用)"
        uuid recorded_by_member_id FK "入力した人(メンバー。表示用)"
        uuid care_recipient_id FK
        int amount "円"
        expense_funding funding "parent_account / advance / split"
        text category
        date spent_on "日本時間"
        timestamptz refunded_at "advance のみ"
        timestamptz deleted_at "論理削除"
    }
    expense_shares {
        uuid expense_id PK, FK
        uuid member_id PK, FK
        uuid family_id FK
        int amount "円。合計 = 費用の金額"
    }
    settlements {
        uuid id PK
        uuid family_id FK
        uuid from_member_id FK
        uuid to_member_id FK
        int amount "円。上限あり"
        date paid_on
        uuid recorded_by FK "入力した人(profiles。権限用)"
        uuid recorded_by_member_id FK "入力した人(メンバー。表示用)"
        timestamptz confirmed_at "受け取り確認"
        timestamptz cancelled_at "論理削除"
    }
    tasks {
        uuid id PK
        uuid family_id FK
        text title
        uuid assignee_member_id FK
        date due_on
        timestamptz done_at
        uuid created_by FK "profiles"
    }
    notification_preferences {
        uuid user_id PK, FK
        notification_kind kind PK
        boolean enabled "必須の通知は false にできない"
    }
    notification_outbox {
        bigint id PK
        uuid family_id FK
        notification_kind kind
        uuid recipient_user_id FK "アカウント宛て"
        text recipient_email "招待のときだけ"
        jsonb payload "本文の値。健康情報は入れない"
        timestamptz send_after "取り出したら先にずらす"
        int attempts "5 回まで"
        timestamptz sent_at
        text last_error
    }
    family_audit_logs {
        bigint id PK
        uuid family_id FK
        uuid actor_member_id FK
        text actor_name "当時の名前"
        text action
        uuid target_member_id FK
        text target_name "当時の名前"
        jsonb details
    }
    ownership_claims {
        uuid id PK
        uuid family_id FK
        uuid claimant_member_id FK "申請した人"
        uuid owner_member_id FK "申請時のオーナー"
        timestamptz rejected_at
        timestamptz withdrawn_at
        timestamptz completed_at "14 日後から"
    }
```

図を読むときの補足:
- 図が込み入るので、`families` から各テーブルへの線は一部だけ描いている。実際には、`profiles` 以外のすべてのテーブルが `family_id` を持つ
- メンバー・親への外部キーは `(member_id, family_id)` のような複合キーで、同じ家族の中だけを指す
- `recorded_by`・`created_by`・`used_by`・`confirmed_by` などの「操作した人」は `profiles` を指す。図では線を省いた
- `activities`・`expenses`・`settlements` の `recorded_by_member_id` は `family_members` を指す(メンバーを消すと null)。これも図では線を省いた
- `created_at` などの時刻の列は省いた
- 消したときの動き:
  - 家族を消すと、その家族のデータはすべて消える
  - メンバーを消す(「記録を消す」で外す)と、そのメンバーの活動・払った費用・負担・送金が消える。やることは担当者なしになり、操作履歴の名前は残る
  - アカウントを消すと、`user_id` と「操作した人」の列が null になり、記録は残る

---

## 4. 既存の成果物

- `supabase/migrations/20261128000000_init.sql`: 初期スキーマ一式(2026-11-28 のレビューを受けて、適用前に全面的に書き直した)
  - 全テーブル、enum、インデックス、RLS(全テーブル有効。家族メンバーのデータだけ読める)
  - 家族・メンバー・招待の RPC: `create_family`、`rename_family`、`delete_family`、`create_invite`、`revoke_invite`、`get_invite_preview`(ログイン前でも呼べる)、`accept_invite`、`add_placeholder_member`、`rename_member`、`change_share_weight`、`transfer_ownership`、`remove_member`
  - オーナーの引き継ぎ申請: `request_ownership_claim`、`reject_ownership_claim`、`withdraw_ownership_claim`、`complete_ownership_claim`(14 日後。戻り値は `completed` / `owner_changed`)
  - 費用の RPC: `create_expense`、`update_expense`、`delete_expense`、`set_advance_refunded`
  - 精算の RPC: `family_settlement`(メンバーごとの精算額)、`record_settlement`(上限チェック付き)、`confirm_settlement`、`cancel_settlement`
  - 集計: `family_monthly_summary`(今月のようす。日本時間の月で集計)
  - メール通知: 各 RPC の中で `private.notify_members` が `notification_outbox` に積む。`create_invite` は `p_email` を受け取り、招待メールを積む(24 時間で 20 通まで)。`get_invite_preview` は宛先の伏せ字(`email_hint`)を返し、`accept_invite` は宛先のメールアドレスでログインしているかを確かめる
  - 送信処理用(service_role のみ): `lease_notifications`(送るメールと宛先を取り出す)、`finish_notification`(送信済み / 失敗を記録)。定期実行用: `private.enqueue_weekly_digests`(週のまとめを積む)、`private.purge_notifications`(30 日たった記録を消す)
  - トリガー: サインアップ時に `profiles` を自動作成 / `profiles` 削除時に、残っている所属を「記録を残す」扱いでアカウントなしのメンバーにし、オーナーなら自動で引き継ぐ(保険)
  - 検証済み(Postgres 17 + Supabase の auth を模した環境、2026-11-28): オンボーディング前は家族を作れない / 招待の確認画面(ログイン前)/ 使用済み招待の再利用不可 / 部外者には 0 件 / 直接の書き込み不可 / 負担額の合計チェック / 払った人の制限 / 精算額の合計が 0 / 送金の上限・確認・取り消し権限 / アカウントなしメンバーへの紐づけ / 記録を残す退出(名前はそのままアカウントなしになる)と紐づけ招待での復帰 / 分担割合 0 / 記録ごと消す除外と負担の配り直し / オーナーの退出制限と引き継ぎ / 引き継ぎ申請の 14 日 / アカウント削除が FK でブロックされない / 家族の削除 / メール招待(宛先以外は使えない・参加したらアドレスを消す・失効したら送らない・送信数の上限)/ 通知の宛先(負担者だけ・本人とアカウントなしを除く・オフにした種類を除く・必須の通知はオフにできない)/ 送信待ちのメールは利用者から読めない / 送信処理の取り出しと再送

**設計上のルール(変更しないこと)**
- 記録(活動・費用・負担・送金・やること・操作履歴)は `profiles` ではなく `family_members` を指す。`(member_id, family_id)` の複合外部キーで同じ家族のメンバーであることを保証する
- 「誰がやった/払ったか」(メンバー)と「誰が入力したか」は別の列で持つ
- 入力した人は2列で持つ。`recorded_by`(`profiles`)は権限のチェックに、`recorded_by_member_id`(`family_members`)は名前の表示に使う。`profiles` は本人しか読めず、退出するとアカウントとメンバーの紐づけが外れるため、名前は必ず `recorded_by_member_id` からたどる。値は RPC と活動ログのトリガーが決め、クライアントからは指定できない
- 次のテーブルには select ポリシーしかない。変更は必ず RPC を経由する: `families`、`family_members`、`family_invites`、`expenses`、`expense_shares`、`settlements`、`family_audit_logs`、`ownership_claims`
- 直接書き込めるのは `profiles`(表示名、`onboarded_at`、`last_family_id` だけ)、`care_recipients`、`care_contacts`、`activities`、`tasks`。変更できる列は列単位の権限で絞っている
- 活動の「やった人」と費用の「払った人」は、自分自身かアカウントなしのメンバーに限る(アカウントのある他人の分は、その人が自分で記録する)
- 子テーブルの `care_recipient_id` は `(care_recipient_id, family_id)` の複合外部キーで、同じ家族の親であることを保証する
- 内部用の関数は `private` スキーマに置き、API には公開しない。`security definer` の関数は `set search_path = ''` を付け、テーブルはスキーマ修飾する
- 重要な操作は RPC の中で操作履歴(`family_audit_logs`)に書く。表示名はスナップショットで持つ
- メール通知は、RPC の中で `private.notify_members` を呼んで `notification_outbox` に積む。アプリ(Server Action)から直接メールを送らない(操作とメールの片方だけが成功する、を防ぐ)
- `service_role` キーはサーバーの特権処理(アカウント削除の `auth.admin.deleteUser`、メールの送信処理)以外で使わない。通常の読み書きはユーザーのセッションで行い、RLS に任せる
- 日付は日本時間で扱う。DB の既定値も `Asia/Tokyo` の日付にしてある

---

## 5. ディレクトリ構成(目安)

```
.
├── CLAUDE.md                     # Claude Code 向けの規約(9章を参照)
├── docs/
│   ├── requirements.md           # 要件定義書(仕様の正)
│   ├── PLAN.md                   # 実装計画書(この文書)
│   ├── plan-review.md            # 設計レビューと決定事項
│   └── feedback.md               # 運用中の気づき(Phase 9)
├── supabase/
│   ├── config.toml
│   ├── migrations/
│   │   └── 20261128000000_init.sql
│   ├── templates/                # OTP 用のメールテンプレート
│   ├── functions/
│   │   └── send-notifications/   # 通知メールの送信処理(Edge Function。本文のテンプレートもここ)
│   ├── seed.sql                  # ローカル開発用ダミーデータ
│   └── tests/                    # pgTAP の RLS / RPC テスト
├── src/
│   ├── app/
│   │   ├── (public)/             # LP, login, 利用規約, プライバシーポリシー
│   │   ├── invite/[token]/page.tsx
│   │   ├── onboarding/page.tsx
│   │   ├── account/              # 表示名、通知の設定、アカウント削除
│   │   └── f/[familyId]/         # 家族ごとの画面
│   │       ├── page.tsx          # ダッシュボード
│   │       ├── activities/
│   │       ├── expenses/
│   │       ├── settlement/       # 精算(送金の指示・記録・確認)
│   │       ├── tasks/
│   │       ├── parents/
│   │       ├── report/           # 証跡の印刷用ページ
│   │       └── settings/         # メンバー、招待、操作履歴
│   ├── components/
│   ├── lib/
│   │   ├── supabase/{server,client,middleware}.ts
│   │   ├── allocation.ts         # 負担額の計算(最大剰余法)
│   │   ├── settlement.ts         # 精算額 → 送金の指示(貪欲法)
│   │   ├── date.ts               # 日本時間の日付・月の扱い
│   │   └── validators/           # Zod スキーマ
│   └── types/database.ts         # 生成された型
├── tests/e2e/                    # Playwright
└── .env.local.example
```

---

## 6. 画面とルーティング

| パス | 画面 | 主な処理 |
|---|---|---|
| `/` | LP(未ログイン)/ ログイン後は振り分け | `onboarded_at` が null なら `/onboarding`。`last_family_id` の家族にまだ所属していればその家族へ。そうでなければ所属0件なら `/onboarding`、1件ならその家族、複数なら選択画面 |
| `/login` | メールアドレス入力 → 6桁コード入力 → `next` へ | `signInWithOtp` → `verifyOtp({ type: 'email' })`。`next` パラメータを引き継ぐ |
| `/onboarding` | 表示名の設定 → 家族の作成 → 親の登録 | `profiles` の update(`onboarded_at`)、`rpc('create_family')`。招待から来た人は表示名の設定だけして `/invite/[token]` に戻る |
| `/invite/[token]` | 招待の確認 → 参加 | ログイン前でも `rpc('get_invite_preview')` で確認画面を出す。参加ボタンで、未ログインなら `/login?next=/invite/[token]`。`rpc('accept_invite')` |
| `/f/[familyId]` | ダッシュボード | 今月のようす、直近の活動、自分の担当の未完了タスク、精算サマリー、最近の変更(参加・費用の変更など) |
| `/f/[familyId]/activities` | 活動ログの一覧と追加 | 種類ボタンでワンタップ記録。やった人は自分かアカウントなしのメンバー |
| `/f/[familyId]/expenses` | 費用の一覧と追加・編集 | `rpc('create_expense')` / `update_expense` / `delete_expense` / `set_advance_refunded` |
| `/f/[familyId]/settlement` | 精算 | `rpc('family_settlement')` → 送金の指示に変換。`record_settlement` / `confirm_settlement` / `cancel_settlement` |
| `/f/[familyId]/tasks` | やることリスト | 担当者の割り当て、完了チェック |
| `/f/[familyId]/parents` | 親の基本情報と連絡先 | 電話番号は `tel:` リンク |
| `/f/[familyId]/report` | 証跡の印刷用ページ | 期間を指定して、活動・費用・負担額・送金・精算額を一覧にする。ブラウザの印刷で PDF 保存 |
| `/f/[familyId]/settings` | メンバー、招待、分担割合、家族名、操作履歴 | メールでの招待とリンクのコピー、アカウントなしメンバーの管理、オーナーの引き継ぎ、退出・除外 |
| `/account` | アカウントの設定 | 表示名、通知の設定(`notification_preferences`)、アカウント削除。家族をまたぐ設定なので `/f/[familyId]` の外に置く |

`/f/[familyId]` 配下の layout で所属をチェックする。RLS により非メンバーには家族が見えないので、`families` を取得して 0 件なら `notFound()` とする。

日付・時刻の表示は `Intl.DateTimeFormat('ja-JP', { timeZone: 'Asia/Tokyo' })` を使う(Vercel のサーバーは UTC で動く)。

---

## 7. 実装フェーズ

### Phase 0: プロジェクトセットアップ
- [x] `create-next-app`(TypeScript, Tailwind, App Router, `src/`)。Next.js 16.4(Cache Components が既定でオン)、Node.js 24
- [x] shadcn/ui の初期化(Button, Input, Card, Dialog, Sheet, Select, Sonner)。スタイルは base-nova(Base UI)
- [x] Supabase CLI(npm の devDependency、v3)で `supabase init` → 既存マイグレーションを配置 → `supabase start`
  - CLI v3 では設定ファイルが `supabase/config.jsonc`。`major_version` は 17
- [x] `supabase gen types typescript --schema public > src/types/database.ts` を npm script 化(`db:types`。Prettier で整形する)
- [x] `src/lib/supabase/` に server / client / セッション更新用(`proxy.ts`)のヘルパーを作る(`@supabase/ssr` の公式パターン。Next.js 16 では `src/proxy.ts`)
- [x] `.env.local.example`(`NEXT_PUBLIC_SUPABASE_URL` と `NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY`)
- [x] ESLint, Prettier, Vitest, Playwright の設定
- [x] テストの土台を決める
  - pgTAP は1つのトランザクションの中で `set local role authenticated` と `set local request.jwt.claim.sub` で `auth.uid()` を切り替える(ヘルパーのライブラリは使わない)。トランザクションの中では `now()` が変わらないので、時刻の順番が要るテストは値を直接入れる
  - Playwright でローカルの Mailpit の API からメールとログインコードを取り出すヘルパー(`e2e/helpers/mailpit.ts`)。コードを取り出すのは、メールを OTP 用にする Phase 1 から
- [x] 初期スキーマの検証内容(4章)を pgTAP のテストとして `supabase/tests/` に移す(`scenario.test.sql` 117 件、`rls_enabled.test.sql`)
- [ ] GitHub Actions: format, lint, typecheck, test(Vitest)、build、`supabase test db`(pgTAP)、型の生成漏れのチェック。設定ファイルは作成済み(`.github/workflows/ci.yml`)。GitHub に push して通ることを確かめたらチェックする
- [x] CLAUDE.md を作る(9章)

**完了条件**: `npm run dev` で起動でき、ローカル Supabase に接続できる。pgTAP のテストが通る。CI が通る。

### Phase 1: 認証とプロフィール(メール OTP)

**マジックリンクを使わない理由**: スマホでは、メールのリンクがユーザーの使っているブラウザとは別のブラウザで開くことがある。iOS のホーム画面に追加した PWA は Safari とセッションを共有しない。LINE で招待リンクを開くと LINE 内ブラウザになる。いずれも「リンクを押したのにログインできていない」状態になるため、今いる画面でコードを入力する方式にする。

- [ ] Supabase Auth の設定
  - `config.toml` の `[auth.email]` で `otp_length = 6`、`otp_expiry`(有効期限)、`max_frequency`(再送の間隔。画面の 60 秒クールダウンと揃える)を設定する
  - メールテンプレート(Magic Link / Confirm signup)を、`{{ .Token }}` で 6 桁コードを表示する内容に変更する。ローカルは `[auth.email.template.*]` で `supabase/templates/` の HTML を指定する。本番はダッシュボードの Email Templates に同じ内容を設定する
  - 文面例: 「ログインコード: 123456(有効期限◯分)。このコードをアプリの画面に入力してください」
- [ ] `/login` ステップ1: メールアドレスの入力 → Server Action で `signInWithOtp({ email, options: { shouldCreateUser: true } })`
  - `emailRedirectTo` は指定しない(リンクでのログインは使わない)
- [ ] `/login` ステップ2: 6 桁コードの入力 → Server Action で `verifyOtp({ email, token, type: 'email' })` → セッション Cookie を設定 → `next` へリダイレクト
  - 入力欄は `inputMode="numeric"`、`autoComplete="one-time-code"`、`maxLength={6}`。6 桁そろったら自動送信する
  - 「コードを再送する」ボタン(60 秒のクールダウン付き)、「メールアドレスを変更する」リンク
  - エラー表示: コードの誤り / 期限切れ / 送信回数の制限
  - ステップ間でメールアドレスを保持する(URL のクエリに載せない。hidden field か短命の Cookie を使う)
- [ ] `next` は同一オリジンの相対パスのみ許可する(オープンリダイレクト対策)。招待経由なら `/invite/[token]` に戻す
- [ ] セッション更新の middleware(proxy)と、未ログイン時のガード(`/f/*`, `/onboarding`)
- [ ] ログイン後の振り分け: `onboarded_at` が null なら `/onboarding`(所属家族による振り分けは Phase 2)
- [ ] `/onboarding` の表示名の設定(`profiles` の `display_name` と `onboarded_at` を update)
- [ ] ログアウト

**完了条件**: ローカルの Mailpit に届いたコードでログインできる。誤ったコード、期限切れのコード、再送がそれぞれ正しく動く。未ログインで `/onboarding` にアクセスすると `/login?next=/onboarding` に飛び、ログイン後に元のページへ戻る。初回ログインでは表示名の設定を求められる。iOS Safari とホーム画面に追加した PWA の両方でログインできる(Phase 7 以降に実機で確認)。

### Phase 2: 家族グループ、メンバー、招待
- [ ] `/onboarding`: 家族名の入力 → `create_family` → `/f/[id]` へ
- [ ] ログイン後の振り分け: `profiles.last_family_id` の家族にまだ所属していればその家族へ。そうでなければ所属0件なら `/onboarding`、1件ならその家族、複数なら選択画面
- [ ] `last_family_id` の更新: 家族を切り替えたとき(ヘッダーの切り替え・選択画面・`create_family` 後・`accept_invite` 後)だけ `profiles` を update する。画面の移動ごとには書き込まない
- [ ] ヘッダーに家族の切り替え
- [ ] `/f/[familyId]/settings` のメンバー管理
  - メンバー一覧(アカウントの有無、オーナー、分担割合)
  - アカウントなしのメンバーの追加・名前の変更(オーナーのみ)。本人は自分の名前を変えられる
  - 分担割合の変更(オーナーのみ。新しく登録する費用から適用されることを画面で説明する)。0 にすると、新しい費用の既定の負担者に入らない(もう分担しない人向け)
  - オーナーの引き継ぎ
- [ ] 招待
  - メールで招待(基本): メールアドレスを入力して `create_invite(family, member, email)`。DB が招待メールを積み、Phase 8 の送信処理が送る(Phase 8 までは、ローカルで `notification_outbox` に積まれることだけ確認する)
  - リンクをコピー: メールアドレスを知らない相手向けに `create_invite(family, member)` → Clipboard API でコピー
  - 失効(`revoke_invite`)。まだ送っていない招待メールは送られなくなる
  - エラーの案内: メールアドレスの形式の誤り、送信数の上限(24 時間で 20 通)
  - 1回使ったら無効になることを画面で説明する(複数人なら人数分発行する)
  - アカウントなしのメンバーへの紐づけ用招待(オーナーのみ)
- [ ] `/invite/[token]`
  - ログイン前でも `get_invite_preview` で「〇〇家に招待されています(招待した人: △△)」を表示する
  - 紐づけ用の招待なら「『兄』として参加します。これまでの兄の記録があなたのものになります」と表示する
  - 状態(期限切れ・使用済み・無効)ごとに案内を出し分ける
  - メール招待なら「t***@example.com でログインしてください」と `email_hint` を表示する。別のアドレスでログインして参加しようとしたら(`this invite is for a different email address`)、ログアウトしてそのアドレスでログインし直すよう案内する
  - タイトルと OGP は家族名を含まない一般的な文言にする(LINE のリンクプレビュー対策)
  - 参加 → `accept_invite` → 家族の画面へ
- [ ] 退出・除外(`remove_member`)
  - 本人の退出と、オーナーによる除外
  - 「記録を残す(既定)」/「記録を消す」を選ぶ。残す場合は、名前はそのままでアカウントなしのメンバーになる(今後も分担しないなら、割合を 0 にするよう案内する)。消す場合は、変化後の精算額を確認ダイアログで見せる
  - アカウントなしのメンバーを家族から外すのは「記録を消す」だけ(オーナーのみ)
  - オーナーは先に引き継ぎが必要。アカウントを持つのがオーナーだけなら、家族の削除(`delete_family`)を案内する
- [ ] オーナーの引き継ぎ申請: 申請・却下・取り下げ・14 日後の完了。申請中は全メンバーに表示する
  - `complete_ownership_claim` の戻り値が `owner_changed` なら、「オーナーが替わったため、この申請は終わりました」と表示する(`completed` なら引き継ぎ完了)
  - オーナーが替わると、申請中の申請は DB が自動で取り下げにする(`transfer_ownership`、アカウント削除による自動の引き継ぎ)

**完了条件**: 2つのブラウザ(別ユーザー)で、招待から参加まで E2E で通る。アカウントなしのメンバーを作り、紐づけ用の招待で別ユーザーが参加できる。pgTAP で「非メンバーは families / family_members を読めない」「直接の insert / update で家族やメンバーを作れない・書き換えられない」「使用済みの招待は使えない」「オーナーは引き継ぐまで抜けられない」をテストする。

### Phase 3: 親の基本情報と連絡先
- [ ] `care_recipients` の CRUD(呼び名、介護度(任意)、メモ)
- [ ] `care_contacts` の CRUD(役割、名前、電話、メモ)
- [ ] オンボーディングの最後に「親を登録」ステップを追加する

**完了条件**: 登録・編集・削除ができ、別の家族からは見えない(pgTAP)。

### Phase 4: 活動ログ
- [ ] 種類ボタン(帰省 / 通院 / 電話 / ケアマネ / 手続き / その他)→ 任意でメモ・所要時間・日時・対象の親 → 保存
- [ ] 「やった人」は既定で自分。アカウントなしのメンバーを選んで代理で記録できる
- [ ] タイムライン表示(新しい順、ページング)。代理の記録には「〇〇さんが代理で記録」と表示する
- [ ] 編集・削除できるのは、入力した人と、やった人本人(RLS と UI の両方)
- [ ] 編集で「やった人」を付け替えられるのは、自分かアカウントなしのメンバーにだけ(トリガー `check_activity_member_change`)。付け替えないなら、やった人が後からアカウントを持っても、入力した人はメモや日時を直せる

**完了条件**: スマホ幅でワンタップ + 保存の2操作で記録できる。アカウントのある他のメンバーの分は記録できず、付け替えもできない。代理で入力した人は、やった人が参加した後も編集できる(pgTAP)。

### Phase 5: 費用と精算
- [ ] 負担額の計算を `src/lib/allocation.ts` に純粋関数で書く
  - 最大剰余法: 各人の負担額を切り捨てで出し、足りない分を端数の大きい人から1円ずつ足す
  - 端数が同じなら支払った人に先に寄せる。それでも決まらなければ参加した順
- [ ] 費用の追加フォーム: 金額、区分(3種。区分ごとに説明文を表示)、払った人(既定は自分。アカウントなしのメンバーも選べる)、カテゴリ、日付、メモ、対象の親
  - `split` のときは、割合が 0 でないメンバー全員 × 現在の割合で負担額を自動計算して表示し、負担者を外したり加えたり、金額を調整したりできる(全員の割合が 0 なら、負担者を手動で選んでもらう)
  - 負担額を手で直している間は、金額との差を「残り ¥X」/「¥X 多い」と表示し、差が 0 円になるまで保存ボタンを無効にする。金額そのものを変えたら、負担額を既定値で計算し直すか確認する
  - 保存は `create_expense`(負担額の合計が金額と一致しないと DB がエラーにする)
- [ ] 費用の編集・削除: 登録した人、払った人本人、オーナーだけ。`update_expense` / `delete_expense`(論理削除)
  - 過去の費用を編集して、後から参加した人を負担者に加えられる
  - 負担額の入力欄に「選んだ負担者で計算し直す」ボタンを置く(登録と編集の両方)。選んでいる負担者だけで、分担割合と最大剰余法で出し直す。負担者を加えたり外したりしただけでは自動で計算し直さない(加えた人は ¥0 で入り、「残り ¥X」が出る)
  - 返金済みの `advance` は、返金済みを取り消してからでないと編集・削除できない
- [ ] 一覧: 月ごとの合計(日本時間の月)、区分で絞り込み
- [ ] 精算画面
  - `family_settlement` の結果を「◯◯さん → △△さんへ ¥X」の送金の指示に変換して表示する(貪欲法で件数を少なくする。ロジックは `src/lib/settlement.ts` に純粋関数で書き、Vitest でテスト)
- [ ] 送金の記録(`record_settlement`)
  - 払った人・受け取った人・オーナーが記録できる。一部だけの支払いも記録できる
  - 上限は min(払う人がまだ払うべき額, 受け取る人がまだ受け取るべき額)。超える金額は DB がエラーにする
  - 受け取った本人が記録した場合は、その場で確認済みになる
- [ ] 受け取りの確認(`confirm_settlement`)と取り消し(`cancel_settlement`)
  - 未確認の送金は「未確認」と表示する。受け取る側がアカウントなしなら「確認なし(アカウントなし)」
  - 取り消し: 未確認なら記録した人・受け取った人(「受け取っていない」)・オーナー、確認済みならオーナーのみ
  - 送金の記録は編集できない。入力ミスは取り消して記録し直す
- [ ] `advance` の「返金済みにする」/ 取り消し(`set_advance_refunded`): 立て替えた本人とオーナー
- [ ] 金額は integer の円。表示は `Intl.NumberFormat('ja-JP')`

**完了条件**: 次のケースで精算額が正しいことを Vitest と pgTAP で確認する。
- 3人・割合 2:1:1
- 割り切れない金額(10,000円 ÷ 3人、10,001円を 2:1:1)で、負担額の合計が金額と一致する
- 後から参加した人は、参加前の費用を負担しない
- 「選んだ負担者で計算し直す」: 3人の費用 12,000円に4人目を加えて計算し直すと 3,000円ずつ。10,000円を4人(割合 1:1:1:1)にすると 2,500円ずつ。割合が 0 の人を選んだときは、その人は 0 円になる。選んだ全員の割合が 0 なら均等に分ける(ゼロ除算にしない)
- 記録を残して退出した人は、アカウントなしのメンバーとして精算額が残る
- 送金を記録すると精算額が減り、上限を超える送金は記録できない。すべて送金し終えると精算額が 0 になる
- 費用を編集して払いすぎになったら、逆向きの精算として表示される

### Phase 6: やること
- [ ] 追加(タイトル、担当者(メンバー。アカウントなしも可)、期限)、完了チェック、未完了/完了のタブ
- [ ] 期限切れの強調表示(日本時間の日付で判定)

**完了条件**: 担当者の変更と完了が別ユーザーの画面に反映される(リロードで可。Realtime は後回し)。

### Phase 7: ダッシュボード、証跡、仕上げ
- [ ] ダッシュボード
  - 今月のようす(`family_monthly_summary`): メンバーごとの記録の件数・時間・立て替えた額の表。グラフ・順位付け・色分けはしない
  - 直近の活動5件、自分の担当の未完了タスク、精算サマリー
  - 最近の変更: メンバーの参加、費用の編集・削除(「〇〇さんが3月の費用を ¥6,000 → ¥5,000 に変更しました」)、オーナーの引き継ぎ申請
- [ ] 操作履歴の画面(`/f/[familyId]/settings`。`family_audit_logs` を新しい順に表示)
- [ ] 証跡の印刷用ページ(`/f/[familyId]/report`)
  - 期間を指定して、活動ログ・費用・負担額・送金の記録・精算額を一覧にする
  - 代理で入力された記録には入力した人の名前を出す
  - 印刷用の CSS を用意し、ブラウザの印刷で PDF として保存できるようにする
  - CSV 出力は余力があれば
- [ ] 空状態の文言とクイックアクション(「最初の記録をつける」など)
- [ ] ボトムナビ(ホーム / 記録 / お金 / やること / 設定)
- [ ] エラー・ローディング表示(`error.tsx`, `loading.tsx`)
- [ ] PWA 対応(manifest、ホーム画面に追加)
- [ ] アカウント削除の導線
  - 所属している家族ごとに「記録を残す / 消す」を選び、`remove_member` を実行する
  - オーナーになっている家族は、先に引き継ぐか、アカウントを持つのが自分だけなら家族ごと削除する(「家族と全ての記録が削除されます」と警告し、証跡の出力を案内する)
  - 最後にサーバー側で `auth.admin.deleteUser`(service_role)を実行する
  - 説明文の例: 「あなたの記録(帰省・費用など)は、ご家族の精算や振り返りに使われています。残す(おすすめ): 記録はお名前とともに家族に残ります。消す: 記録をすべて削除します。ご家族の精算額が変わることがあります」
- [ ] 家族の削除の導線(オーナーのみ。証跡の出力を案内する)
- [ ] 利用規約・プライバシーポリシーのページ(下の 8 章)

**完了条件**: スマホで一通り操作できる。証跡の印刷用ページを PDF に保存できる。Lighthouse のアクセシビリティ 90 以上。

### Phase 8: メール通知
要件は `docs/requirements.md` の 4.13(NOTI)。DB 側(`notification_outbox` に積むところまで)は `init.sql` でできている。この Phase では、送る処理・本文・設定画面・定期実行を作る。

- [ ] 送信処理: Edge Function `supabase/functions/send-notifications`
  - service_role で `lease_notifications(50)` を呼び、1通ずつ送って `finish_notification(id, error)` で結果を記録する
  - 送信は、本番は Resend の API、ローカルは Mailpit(SMTP)。環境変数で切り替える
  - Resend の API には `Idempotency-Key: outbox-<id>` ヘッダーを付ける。送れた直後、`finish_notification` を呼ぶ前に Edge Function が落ちると、10 分後に同じ行がもう一度取り出される。キーが同じなら Resend が二重に送らない(キーが効くのは 24 時間ほど。それより後の送り直しはないので足りる)。キーの名前と期限は、作るときに Resend のドキュメントで確かめる
  - 本文は種類(`kind`)ごとのテンプレートで、`payload` の値を差し込む。件名の例: 「【〇〇家】兄さんが費用 ¥3,000 を登録しました」「【〇〇家】オーナーの引き継ぎが申請されました」
  - 招待メールは家族名を書かない(「△△さんから、家族の介護を分担するアプリへの招待が届いています」)
  - 本文の最後に、アプリへのリンクと通知の設定(`/account`)へのリンクを入れる。健康に関わる情報は書かない
- [ ] 定期実行(新しいマイグレーションで pg_cron に登録する。呼び出しには pg_net を使い、関数の URL と鍵は Vault に置く)
  - 毎分: `send-notifications` を呼ぶ(送り直しもこれで拾う)
  - 毎週月曜 9:00(日本時間): `private.enqueue_weekly_digests()`
  - 毎日: `private.purge_notifications()`
- [ ] 通知の設定画面(`/account`): 種類ごとのオン・オフ。必須の2つ(引き継ぎの申請、家族から外された)はスイッチを出さず「この通知は止められません」と書く
- [ ] 招待の画面で、送信済み / 送信待ちの状態を表示する(余力があれば)

**完了条件**: ローカルで、招待・費用の登録・送金の記録・引き継ぎの申請のメールが Mailpit に届く。通知をオフにした種類は届かない。送信に失敗したメールが、時間を空けて送り直される。週のまとめを手で実行すると、全員に届く。

### Phase 9: デプロイと自分たちでの運用

ドメインは `tomoshibiapps.com` を使う(2026-11-29 に Cloudflare Registrar で購入済み)。ほかのアプリでも使うので、アプリごとにサブドメインを分ける。

| 用途 | 名前 |
|---|---|
| アプリの URL(Vercel) | `oyamori.tomoshibiapps.com` |
| メールを送るドメイン(Resend) | `oyamori.tomoshibiapps.com`(アプリごとに分け、メールの評判がほかのアプリに影響しないようにする) |
| メールの送り主 | `おやもり <noreply@oyamori.tomoshibiapps.com>` |

DNS は Cloudflare で管理する(Cloudflare で買ったドメインは DNS を移せない)。家族に使ってもらう日の数日前までに、DNS の設定を済ませる(反映に最大1日ほどかかるため)。

- [ ] Supabase 本番プロジェクトの作成(リージョンは東京)→ `supabase db push`
- [ ] Vercel にドメイン `oyamori.tomoshibiapps.com` を追加する。Vercel の画面に出る DNS のレコード(CNAME)を Cloudflare に登録する。プロキシは「DNS のみ」(灰色の雲)にする(オレンジの雲のままだと、Vercel の SSL 証明書の発行とぶつかることがあるため)
- [ ] Supabase Auth の Site URL を `https://oyamori.tomoshibiapps.com` に、Redirect URLs にも同じ URL を設定する。本番のメールテンプレートを OTP 用に変更する。OTP の長さ・有効期限・再送間隔もローカルと揃える
- [ ] Resend にドメイン `oyamori.tomoshibiapps.com` を追加する。画面に出る SPF(MX・TXT)と DKIM(TXT)のレコードを Cloudflare に登録する。DMARC(`_dmarc.tomoshibiapps.com` の TXT。最初は `v=DMARC1; p=none;`)も足しておく。迷惑メールに振り分けられないようにするため
- [ ] Supabase Auth の SMTP に Resend を設定する(ログインコードのメール)。ホストは `smtp.resend.com`、ユーザー名は `resend`、パスワードは Resend の API キー、送り主は上の表の送り主にする
- [ ] Edge Function をデプロイし、Resend の API キー・送り主・アプリの URL(メール本文のリンク用)を Supabase の Secrets に設定する。pg_cron の登録を本番で確認する
- [ ] Vercel に環境変数を設定してデプロイ
- [ ] 自分と家族のアドレスに、ログインコードと通知のメールが届き、迷惑メールに入らないことを確かめる(Gmail ではメールの「メッセージのソースを表示」で SPF・DKIM・DMARC が PASS になっているか見る)
- [ ] 自分の家族で 2〜4 週間使う → 気づいたことを `docs/feedback.md` に記録
- [ ] 知人の家族 1〜3 組に使ってもらう

**完了条件**: 自分の家族が週1回以上記録している状態が続く。

---

## 8. セキュリティ・プライバシー

- 親の介護度・服薬などは病歴に関わる情報(個人情報保護法の要配慮個人情報にあたり得る)。情報の本人は親であって、利用者(きょうだい)ではない点に注意する。同意の取り方がプライバシーポリシーだけで足りるかを確認し、他の家族に招待を送る前に、利用目的と同意を明記したプライバシーポリシーを用意する。介護度は任意入力にとどめる
- プライバシーポリシーに書くこと
  - データは家族グループの中だけで共有する。運営者が閲覧するのは障害対応時に限る
  - 退会・除外のとき、記録を残すか消すかを選べる。残した場合、家族の中での呼び名と記録は家族に残る(アカウントとの紐づけだけが外れる)
  - 退会・除外後も、家族内の操作履歴には表示名が残る
  - アカウントなしのメンバーの情報は、他のメンバーが代理で入力したもの
  - メールで招待するとき、相手のメールアドレスを預かる(参加したら消す。参加するまでは家族のメンバーから見える)
  - 通知メールの送信に外部サービス(Resend)を使う。送り終えたメールの記録は 30 日で消す
- RLS と RPC のテスト(pgTAP)を CI で必ず回す。新しいテーブルを作るときは RLS の有効化とポリシーを同じマイグレーションに入れる
- 権限チェックや操作履歴が必要な変更は RPC に限る(4章の設計上のルール)
- `security definer` の関数は `set search_path = ''` を付け、テーブルはスキーマ修飾する。`anon` が実行できるのは `get_invite_preview` だけ
- `next` リダイレクトはオープンリダイレクトを防ぐ(相対パスのみ)
- OTP の総当たり対策として、Supabase Auth のレート制限(Rate Limits)を確認し、必要なら厳しくする
- 招待トークンは推測困難な UUID で、1回使ったら無効、期限 7 日。設定画面から失効できる。確認画面とリンクプレビューには、メンバー一覧や記録を出さない
- アカウント削除は Phase 7 の導線で行う。`profiles` を指す列はすべて `on delete set null` なので、削除が FK でブロックされることはない。導線を通らずに削除された場合も、トリガーが「記録を残す」扱いでアカウントなしのメンバーにし、オーナーなら自動で引き継ぐ
- 閲覧専用の共有リンクは、健康に関わる情報を含むため MVP では作らない
- メール通知: 送信待ちのメール(`notification_outbox`)は利用者から読めない。送信処理の関数(`lease_notifications`、`finish_notification`)は service_role だけが呼べる。メール招待は宛先のアドレスでログインした人しか使えず、送信数に上限がある。本文に健康に関わる情報を書かない

---

## 9. CLAUDE.md に書いておくこと(Phase 0 で作成)

```markdown
# 開発規約
- 仕様の正は docs/requirements.md。実装は docs/PLAN.md の Phase の順に進め、完了条件を満たしたらチェックを入れる
- 設計判断の理由は docs/plan-review.md にある。仕様を変えるときは requirements.md と PLAN.md の両方を更新し、理由を plan-review.md に残す
- DB 変更は必ず新しいマイグレーションファイルで行う(既存ファイルは編集しない)
- マイグレーションを追加したら `npm run db:types` で型を更新する
- 新しいテーブルには RLS と pgTAP テストを同じ PR で追加する
- 記録は profiles ではなく family_members を指す。「やった人・払った人」と「入力した人(recorded_by / recorded_by_member_id)」を混同しない。入力した人の名前は recorded_by_member_id から出す
- families / family_members / family_invites / expenses / expense_shares / settlements / family_audit_logs / ownership_claims は RPC 経由でのみ変更する。重要な操作は RPC の中で操作履歴に書く
- 内部用の関数は private スキーマに置く。security definer の関数には set search_path = '' を付ける
- データの取得は Server Components、変更は Server Actions。入力は Zod で検証する
- 金額は integer の円。日付は日本時間(Asia/Tokyo)で扱う
- service_role キーはクライアントに出さない。通常はユーザーのセッションで RLS に任せる
- UI はモバイルファースト。文言は日本語、です・ます調でやさしく
- コミット前に lint / typecheck / test を通す
```

---

## 10. 無料枠での運用メモ

- Vercel の Hobby プランは非商用利用が前提。有料化するときは Pro へ移行する
- Supabase の無料プランは、約 7 日間アクセスがないとプロジェクトが一時停止される。「週1回使う」運用だとぎりぎりなので、止まった場合の再開手順を把握しておく。利用者が増えたら有料プランを検討する
- Supabase の無料プランには自動バックアップがないため、本番運用を始めたら定期的に `pg_dump` を取るか、有料プランにする
- ログインコードのメールは、Supabase 標準の送信だとレート制限が厳しい。本運用前に SMTP(Resend など)を設定する
- Resend の無料プランは 1 日 100 通・月 3,000 通(導入時に最新の条件を確認する)。ログインコードと通知を合わせて、数家族なら足りる。超えそうなら週のまとめを止めるか、有料プランにする
- Vercel の Hobby プランの Cron は1日1回までなので、定期実行は Supabase の pg_cron で行う
- 週のまとめの定期実行が DB にアクセスするので、Supabase の一時停止を防げる可能性がある。一時停止の判定基準は導入時に確認する

---

## 11. MVP の後(有料プランの候補)

- 負担の見える化グラフ(月別の時間・金額をメンバーごとに。MVP の「今月のようす」の表を発展させる)
- 家族会議用の PDF レポート出力(MVP の証跡の印刷用ページを発展させる)
- 通知の追加: LINE での通知、やることの通知(担当になった・期限が近い・過ぎた)、精算が残っているときの月1回の案内、招待した人が参加したときの通知
- 写真・領収書の添付(Supabase Storage)
- Realtime での即時反映
- 招待の参加をオーナーが承認する方式
- 有料化: Stripe Checkout + Customer Portal。家族単位の月額プランにする(無料プランは記録の閲覧期間などで制限する)
