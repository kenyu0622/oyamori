-- =========================================================
-- きょうだい介護分担アプリ 初期スキーマ
-- 配置先: supabase/migrations/20261128000000_init.sql
--
-- 方針
-- - 全テーブルを family_id で区切り、RLS で「自分の家族のデータだけ」に制限する
-- - 記録(活動・費用・負担・送金・やること)は、ログインユーザー(profiles)ではなく
--   「家族の中のメンバー」(family_members)を指す。メンバーは「アカウントあり」と「アカウントなし」の2種類だけ
--   記録を残して退出・退会した人は、名前はそのままでアカウントなしのメンバーになる
-- - 権限チェックや操作履歴が必要な変更は、security definer の RPC 経由でのみ行う
--   (families / family_members / family_invites / expenses / expense_shares / settlements /
--    family_audit_logs / ownership_claims には select ポリシーしか作らない)
-- - 単純な読み書き(親の情報、連絡先、活動ログ、やること)は RLS 付きの直接の書き込みで行う
-- - 内部用の関数は private スキーマに置き、API(PostgREST)には公開しない
-- - メール通知は、RPC の中で notification_outbox に「送るメール」を書き、別の送信処理がまとめて送る
--   (RPC が成功したのにメールだけ送れない / その逆、が起きないようにする)
-- - 記録からメンバーへの FK は on delete cascade。メンバーの行を消せるのは remove_member と
--   家族の削除だけで、remove_member は負担分の配り直しなどを済ませてから消す
--
-- 設計の経緯は docs/plan-review.md を参照
-- =========================================================

create schema if not exists private;
revoke all on schema private from public;

-- ---------- Enums ----------
create type public.member_role as enum ('owner', 'member');

create type public.activity_kind as enum (
  'visit',        -- 帰省・訪問
  'hospital',     -- 通院付き添い
  'call',         -- 電話・見守り
  'care_manager', -- ケアマネ・事業者とのやりとり
  'paperwork',    -- 役所・保険などの手続き
  'other'
);

create type public.expense_funding as enum (
  'parent_account', -- 親の口座・財布から支出(記録のみ、精算不要)
  'advance',        -- きょうだいが立替 → 親のお金から返してもらう
  'split'           -- きょうだいで分担する(expense_shares で負担額を確定させる)
);

create type public.notification_kind as enum (
  'invite',                    -- 招待(入力されたメールアドレス宛て)
  'ownership_claim_requested', -- 引き継ぎの申請 → オーナー(必須)
  'ownership_claim_result',    -- 引き継ぎの却下・完了・オーナー交代での終了 → 申請した人 / 元のオーナー
  'expense_created',           -- split の費用の登録 → 負担者
  'expense_changed',           -- 費用の編集・削除 → 負担者(変更の前後どちらか)
  'settlement_recorded',       -- 送金の記録 → 払った人・受け取った人
  'settlement_confirmed',      -- 送金の確認 → 払った人
  'settlement_cancelled',      -- 送金の取り消し → 払った人・受け取った人
  'member_removed',            -- 家族から外された → 外された本人(必須)
  'records_deleted',           -- 「記録を消す」でメンバーが外された → 残った全員
  'weekly_digest'              -- 週1回のまとめ
);

-- =========================================================
-- Profiles(ログインできるユーザー)
-- =========================================================
create table public.profiles (
  id uuid primary key references auth.users (id) on delete cascade,
  display_name text not null check (char_length(display_name) between 1 and 50),
  -- /onboarding で表示名を設定した日時。null なら初回ログイン
  onboarded_at timestamptz,
  created_at timestamptz not null default now()
);

-- サインアップ時に profile を自動作成する
-- 表示名は仮の値。家族の中では family_members.display_name を使い、
-- 家族の作成・参加は onboarded_at が入ってからでないとできない(RPC でチェック)
create function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.profiles (id, display_name)
  values (
    new.id,
    left(coalesce(
      nullif(new.raw_user_meta_data ->> 'display_name', ''),
      nullif(split_part(new.email, '@', 1), ''),
      'ユーザー'
    ), 50)
  );
  return new;
end;
$$;

create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- =========================================================
-- Families / Members / Invites
-- =========================================================
create table public.families (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(name) between 1 and 50),
  created_by uuid references public.profiles (id) on delete set null,
  created_at timestamptz not null default now()
);

-- 前回開いていた家族(ログイン後の遷移先)。家族を切り替えたときだけ更新する
-- 所属していない家族を指していても害はない(アプリが遷移前に所属を確認し、データは RLS で守られる)
alter table public.profiles
  add column last_family_id uuid references public.families (id) on delete set null;

-- 家族の中のメンバー
-- user_id が null: アカウントなしのメンバー(最初から登録したか、記録を残して退出・退会した人)
create table public.family_members (
  id uuid primary key default gen_random_uuid(),
  family_id uuid not null references public.families (id) on delete cascade,
  user_id uuid references public.profiles (id) on delete set null,
  display_name text not null check (char_length(display_name) between 1 and 50), -- 家族の中での呼び名
  role public.member_role not null default 'member',
  -- 新しく登録する費用の既定の分担割合。0 は「既定では負担しない」(費用ごとに手動で加えることはできる)
  share_weight numeric(5, 2) not null default 1 check (share_weight >= 0),
  joined_at timestamptz not null default now(),
  unique (id, family_id), -- 子テーブルから「同じ家族のメンバー」であることを複合 FK で保証するため
  -- オーナーになれるのは、アカウントを持つメンバーだけ
  constraint owner_has_account check (role = 'member' or user_id is not null)
);
create index on public.family_members (family_id);
-- 1人のユーザーは、1つの家族にメンバーとして1回だけ入れる
create unique index family_members_one_user_per_family
  on public.family_members (family_id, user_id) where user_id is not null;
-- オーナーは1家族に1人
create unique index family_members_one_owner_per_family
  on public.family_members (family_id) where role = 'owner';

-- 招待リンク。1回使ったら無効。member_id があれば、そのアカウントなしメンバーへの紐づけ専用
create table public.family_invites (
  token uuid primary key default gen_random_uuid(),
  family_id uuid not null references public.families (id) on delete cascade,
  member_id uuid,
  created_by uuid references public.profiles (id) on delete set null,
  expires_at timestamptz not null default now() + interval '7 days',
  used_at timestamptz,
  used_by uuid references public.profiles (id) on delete set null,
  -- メールで招待したときの宛先(小文字)。このメールアドレスでログインした人しか参加できない
  -- 参加したら消す(使い終わった個人情報は持たない)。null ならリンクをコピーして渡す招待
  email text check (email = lower(email)),
  created_at timestamptz not null default now(),
  foreign key (member_id, family_id)
    references public.family_members (id, family_id) on delete cascade
);
create index on public.family_invites (family_id);

-- =========================================================
-- 介護対象(親)と連絡先
-- =========================================================
create table public.care_recipients (
  id uuid primary key default gen_random_uuid(),
  family_id uuid not null references public.families (id) on delete cascade,
  name text not null check (char_length(name) between 1 and 50), -- 「母」「父」などの呼び名でOK
  care_level text,             -- 要支援1〜要介護5 など(任意・自由入力)
  notes text,                  -- 注意点などのメモ
  created_at timestamptz not null default now(),
  unique (id, family_id)       -- 子テーブルから「同じ家族の親」であることを複合 FK で保証するため
);
create index on public.care_recipients (family_id);

create table public.care_contacts (
  id uuid primary key default gen_random_uuid(),
  family_id uuid not null references public.families (id) on delete cascade,
  care_recipient_id uuid,
  role text not null,          -- ケアマネ / 主治医 / デイサービス など
  name text not null,
  phone text,
  notes text,
  created_at timestamptz not null default now(),
  foreign key (care_recipient_id, family_id)
    references public.care_recipients (id, family_id) on delete cascade
);
create index on public.care_contacts (family_id);

-- =========================================================
-- 活動ログ
-- =========================================================
create table public.activities (
  id uuid primary key default gen_random_uuid(),
  family_id uuid not null references public.families (id) on delete cascade,
  care_recipient_id uuid,
  member_id uuid not null,                                            -- やった人
  recorded_by uuid references public.profiles (id) on delete set null, -- 入力した人(アカウント。権限チェック用)
  recorded_by_member_id uuid,                                          -- 入力した人(メンバー。名前の表示用)
  kind public.activity_kind not null,
  note text,
  duration_minutes integer check (duration_minutes >= 0),
  occurred_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  foreign key (member_id, family_id)
    references public.family_members (id, family_id) on delete cascade,
  foreign key (recorded_by_member_id, family_id)
    references public.family_members (id, family_id) on delete set null (recorded_by_member_id),
  foreign key (care_recipient_id, family_id)
    references public.care_recipients (id, family_id) on delete set null (care_recipient_id)
);
create index on public.activities (family_id, occurred_at desc);
create index on public.activities (member_id);

-- =========================================================
-- 費用と負担
-- =========================================================
create table public.expenses (
  id uuid primary key default gen_random_uuid(),
  family_id uuid not null references public.families (id) on delete cascade,
  care_recipient_id uuid,
  paid_by_member_id uuid not null,                                    -- 払った人
  recorded_by uuid references public.profiles (id) on delete set null, -- 入力した人(アカウント。権限チェック用)
  recorded_by_member_id uuid,                                          -- 入力した人(メンバー。名前の表示用)
  amount integer not null check (amount > 0),   -- 円
  funding public.expense_funding not null,
  category text,                                -- 交通費 / 介護用品 / 施設費 など
  note text,
  spent_on date not null default ((now() at time zone 'Asia/Tokyo')::date), -- 日本時間の日付
  refunded_at timestamptz,                      -- advance: 親のお金から返金済みになった日時
  refunded_by uuid references public.profiles (id) on delete set null,
  deleted_at timestamptz,                       -- 論理削除
  deleted_by uuid references public.profiles (id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (id, family_id),
  check (refunded_at is null or funding = 'advance'),
  foreign key (paid_by_member_id, family_id)
    references public.family_members (id, family_id) on delete cascade,
  foreign key (recorded_by_member_id, family_id)
    references public.family_members (id, family_id) on delete set null (recorded_by_member_id),
  foreign key (care_recipient_id, family_id)
    references public.care_recipients (id, family_id) on delete set null (care_recipient_id)
);
create index on public.expenses (family_id, spent_on desc);
create index on public.expenses (paid_by_member_id);

-- split の費用について、誰がいくら負担するかを登録時に円で確定させる
-- 合計は必ず expenses.amount と一致する(create_expense / update_expense でチェック)
create table public.expense_shares (
  expense_id uuid not null,
  family_id uuid not null,
  member_id uuid not null,
  amount integer not null check (amount >= 0),
  primary key (expense_id, member_id),
  foreign key (expense_id, family_id)
    references public.expenses (id, family_id) on delete cascade,
  foreign key (member_id, family_id)
    references public.family_members (id, family_id) on delete cascade
);
create index on public.expense_shares (member_id);

-- =========================================================
-- 送金の記録(精算)
-- 編集はできない。入力ミスは取り消して記録し直す
-- =========================================================
create table public.settlements (
  id uuid primary key default gen_random_uuid(),
  family_id uuid not null references public.families (id) on delete cascade,
  from_member_id uuid not null, -- 払った人
  to_member_id uuid not null,   -- 受け取った人
  amount integer not null check (amount > 0),
  paid_on date not null default ((now() at time zone 'Asia/Tokyo')::date),
  note text,
  recorded_by uuid references public.profiles (id) on delete set null, -- 入力した人(アカウント。権限チェック用)
  recorded_by_member_id uuid,                                          -- 入力した人(メンバー。名前の表示用)
  confirmed_at timestamptz,     -- 受け取った側が確認した日時
  confirmed_by uuid references public.profiles (id) on delete set null,
  cancelled_at timestamptz,     -- 取り消し(論理削除)
  cancelled_by uuid references public.profiles (id) on delete set null,
  created_at timestamptz not null default now(),
  check (from_member_id <> to_member_id),
  foreign key (from_member_id, family_id)
    references public.family_members (id, family_id) on delete cascade,
  foreign key (to_member_id, family_id)
    references public.family_members (id, family_id) on delete cascade,
  foreign key (recorded_by_member_id, family_id)
    references public.family_members (id, family_id) on delete set null (recorded_by_member_id)
);
create index on public.settlements (family_id);
create index on public.settlements (from_member_id);
create index on public.settlements (to_member_id);

-- =========================================================
-- やること
-- =========================================================
create table public.tasks (
  id uuid primary key default gen_random_uuid(),
  family_id uuid not null references public.families (id) on delete cascade,
  title text not null check (char_length(title) between 1 and 100),
  assignee_member_id uuid,
  due_on date,
  done_at timestamptz,
  created_by uuid references public.profiles (id) on delete set null,
  created_at timestamptz not null default now(),
  foreign key (assignee_member_id, family_id)
    references public.family_members (id, family_id) on delete set null (assignee_member_id)
);
create index on public.tasks (family_id, done_at, due_on);
create index on public.tasks (assignee_member_id);

-- =========================================================
-- 操作履歴(改ざん不可。書き込みは RPC / トリガーの中からだけ)
-- 表示名はスナップショットで持ち、匿名化しても置き換えない
-- =========================================================
create table public.family_audit_logs (
  id bigint generated always as identity primary key,
  family_id uuid not null references public.families (id) on delete cascade,
  actor_member_id uuid,
  actor_name text not null,
  action text not null,
  target_member_id uuid,
  target_name text,
  details jsonb not null default '{}',
  created_at timestamptz not null default now(),
  foreign key (actor_member_id, family_id)
    references public.family_members (id, family_id) on delete set null (actor_member_id),
  foreign key (target_member_id, family_id)
    references public.family_members (id, family_id) on delete set null (target_member_id)
);
create index on public.family_audit_logs (family_id, created_at desc);

-- =========================================================
-- オーナーの引き継ぎ申請
-- オーナーが 14 日以内に却下しなければ、申請した人が complete_ownership_claim で引き継げる
-- =========================================================
create table public.ownership_claims (
  id uuid primary key default gen_random_uuid(),
  family_id uuid not null references public.families (id) on delete cascade,
  claimant_member_id uuid not null,
  owner_member_id uuid not null, -- 申請した時点のオーナー
  created_at timestamptz not null default now(),
  rejected_at timestamptz,
  rejected_by uuid references public.profiles (id) on delete set null,
  withdrawn_at timestamptz,
  completed_at timestamptz,
  foreign key (claimant_member_id, family_id)
    references public.family_members (id, family_id) on delete cascade,
  foreign key (owner_member_id, family_id)
    references public.family_members (id, family_id) on delete cascade
);
-- 未解決の申請は1家族に1件
create unique index ownership_claims_one_open_per_family
  on public.ownership_claims (family_id)
  where rejected_at is null and withdrawn_at is null and completed_at is null;

-- =========================================================
-- メール通知
-- =========================================================
-- 通知の設定(ユーザーごと・種類ごと)。行がなければ「受け取る」
-- 引き継ぎの申請と、家族から外された通知は、オーナーと本人を守るためオフにできない
create table public.notification_preferences (
  user_id uuid not null references public.profiles (id) on delete cascade,
  kind public.notification_kind not null,
  enabled boolean not null,
  updated_at timestamptz not null default now(),
  primary key (user_id, kind),
  check (kind <> 'invite'),
  check (enabled or kind not in ('ownership_claim_requested', 'member_removed'))
);

-- 送るメールの待ち行列。書き込むのは RPC / トリガー、読んで送るのは送信処理(service_role)だけ
-- 利用者からは読み書きできない(ポリシーを作らない)
create table public.notification_outbox (
  id bigint generated always as identity primary key,
  family_id uuid references public.families (id) on delete cascade,
  kind public.notification_kind not null,
  recipient_user_id uuid references public.profiles (id) on delete cascade, -- アカウント宛て
  recipient_email text,                                                    -- 招待のときだけ(アカウントがまだない)
  payload jsonb not null default '{}', -- 本文に使う値。健康に関わる情報(介護度・メモ)は入れない
  created_at timestamptz not null default now(),
  send_after timestamptz not null default now(), -- 送信処理が取り出したら少し先にずらす(二重送信の防止)
  attempts integer not null default 0,
  sent_at timestamptz,
  last_error text,
  check ((recipient_user_id is null) <> (recipient_email is null))
);
create index on public.notification_outbox (send_after) where sent_at is null;

-- =========================================================
-- RLS ヘルパー(ポリシーから呼ぶので public に置く)
-- family_members のポリシー内で family_members を参照すると再帰するため、definer 関数で判定する
-- =========================================================
create function public.is_family_member(p_family_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.family_members
    where family_id = p_family_id and user_id = (select auth.uid())
  );
$$;

create function public.is_family_owner(p_family_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.family_members
    where family_id = p_family_id and user_id = (select auth.uid()) and role = 'owner'
  );
$$;

-- 自分が「この人の分」として記録してよいか:
-- 自分自身か、アカウントなしのメンバー(自分がその家族のメンバーであること)
create function public.can_record_for(p_member_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.family_members m
    where m.id = p_member_id
      and (m.user_id = (select auth.uid()) or m.user_id is null)
      and public.is_family_member(m.family_id)
  );
$$;

-- そのメンバーが自分自身か
create function public.is_my_member(p_member_id uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.family_members
    where id = p_member_id and user_id = (select auth.uid())
  );
$$;

-- =========================================================
-- 内部ヘルパー(private。API には公開しない)
-- =========================================================

-- 自分のメンバー行
create function private.my_member(p_family_id uuid)
returns public.family_members
language sql
stable
set search_path = ''
as $$
  select * from public.family_members
  where family_id = p_family_id and user_id = auth.uid();
$$;

create function private.require_onboarded()
returns public.profiles
language plpgsql
stable
set search_path = ''
as $$
declare
  v_profile public.profiles;
begin
  if auth.uid() is null then
    raise exception 'not authenticated' using errcode = '28000';
  end if;
  select * into v_profile from public.profiles where id = auth.uid();
  if v_profile.onboarded_at is null then
    raise exception 'onboarding required' using errcode = 'P0001';
  end if;
  return v_profile;
end;
$$;

-- 家族単位のロック(送金の上限チェックなど、同時実行で整合性が崩れる処理の前に取る)
create function private.lock_family(p_family_id uuid)
returns void
language sql
set search_path = ''
as $$
  select pg_advisory_xact_lock(hashtextextended(p_family_id::text, 0));
$$;

-- 操作履歴を書く。操作した人は auth.uid() から決める(いなければ「システム」)
create function private.log_audit(
  p_family_id uuid,
  p_action text,
  p_target_member_id uuid default null,
  p_details jsonb default '{}'
)
returns void
language plpgsql
set search_path = ''
as $$
declare
  v_actor public.family_members;
  v_target_name text;
begin
  select * into v_actor from public.family_members
  where family_id = p_family_id and user_id = auth.uid();

  if p_target_member_id is not null then
    select display_name into v_target_name from public.family_members where id = p_target_member_id;
  end if;

  insert into public.family_audit_logs
    (family_id, actor_member_id, actor_name, action, target_member_id, target_name, details)
  values
    (p_family_id, v_actor.id, coalesce(v_actor.display_name, 'システム'), p_action,
     p_target_member_id, v_target_name, coalesce(p_details, '{}'));
end;
$$;

-- メンバーごとの精算額
-- balance = 払った額 − 負担額 + 払った送金 − 受け取った送金
--   balance > 0: 受け取る側 / balance < 0: 払う側
-- 通知: 指定したメンバーのうち、アカウントがあり、操作した本人ではなく、
-- その種類の通知をオフにしていない人に送る。家族名と操作した人の名前を payload に足す
create function private.notify_members(
  p_family_id uuid,
  p_kind public.notification_kind,
  p_member_ids uuid[],
  p_payload jsonb default '{}'
)
returns void
language plpgsql
set search_path = ''
as $$
declare
  v_payload jsonb;
begin
  v_payload := coalesce(p_payload, '{}') || jsonb_build_object(
    'family_name', (select f.name from public.families f where f.id = p_family_id),
    'actor_name', coalesce((private.my_member(p_family_id)).display_name, 'システム')
  );
  insert into public.notification_outbox (family_id, kind, recipient_user_id, payload)
  select distinct p_family_id, p_kind, m.user_id, v_payload
  from public.family_members m
  where m.family_id = p_family_id
    and m.id = any(p_member_ids)
    and m.user_id is not null
    and m.user_id is distinct from auth.uid()
    and not exists (
      select 1 from public.notification_preferences np
      where np.user_id = m.user_id and np.kind = p_kind and not np.enabled
    );
end;
$$;

-- 通知の本文に使う、費用と送金の要約
create function private.expense_notice(p_expense_id uuid)
returns jsonb
language sql
stable
set search_path = ''
as $$
  select jsonb_build_object(
    'expense_id', e.id,
    'amount', e.amount,
    'payer_name', m.display_name,
    'spent_on', e.spent_on,
    'category', e.category
  )
  from public.expenses e
  join public.family_members m on m.id = e.paid_by_member_id
  where e.id = p_expense_id;
$$;

create function private.settlement_notice(p_settlement_id uuid)
returns jsonb
language sql
stable
set search_path = ''
as $$
  select jsonb_build_object(
    'settlement_id', st.id,
    'amount', st.amount,
    'from_name', mf.display_name,
    'to_name', mt.display_name,
    'paid_on', st.paid_on,
    'confirmed', st.confirmed_at is not null
  )
  from public.settlements st
  join public.family_members mf on mf.id = st.from_member_id
  join public.family_members mt on mt.id = st.to_member_id
  where st.id = p_settlement_id;
$$;

create function private.member_balances(p_family_id uuid)
returns table (member_id uuid, paid bigint, share bigint, sent bigint, received bigint, balance bigint)
language sql
stable
set search_path = ''
as $$
  with paid as (
    select e.paid_by_member_id as mid, sum(e.amount)::bigint as s
    from public.expenses e
    where e.family_id = p_family_id and e.funding = 'split' and e.deleted_at is null
    group by 1
  ),
  shr as (
    select s.member_id as mid, sum(s.amount)::bigint as s
    from public.expense_shares s
    join public.expenses e on e.id = s.expense_id
    where e.family_id = p_family_id and e.funding = 'split' and e.deleted_at is null
    group by 1
  ),
  sent as (
    select st.from_member_id as mid, sum(st.amount)::bigint as s
    from public.settlements st
    where st.family_id = p_family_id and st.cancelled_at is null
    group by 1
  ),
  recv as (
    select st.to_member_id as mid, sum(st.amount)::bigint as s
    from public.settlements st
    where st.family_id = p_family_id and st.cancelled_at is null
    group by 1
  )
  select
    m.id,
    coalesce(paid.s, 0),
    coalesce(shr.s, 0),
    coalesce(sent.s, 0),
    coalesce(recv.s, 0),
    coalesce(paid.s, 0) - coalesce(shr.s, 0) + coalesce(sent.s, 0) - coalesce(recv.s, 0)
  from public.family_members m
  left join paid on paid.mid = m.id
  left join shr on shr.mid = m.id
  left join sent on sent.mid = m.id
  left join recv on recv.mid = m.id
  where m.family_id = p_family_id;
$$;

-- 費用の内容(操作履歴の変更前・変更後に使う)
create function private.expense_snapshot(p_expense_id uuid)
returns jsonb
language sql
stable
set search_path = ''
as $$
  select jsonb_build_object(
    'amount', e.amount,
    'funding', e.funding,
    'paid_by_member_id', e.paid_by_member_id,
    'spent_on', e.spent_on,
    'category', e.category,
    'shares', coalesce((
      select jsonb_agg(jsonb_build_object('member_id', s.member_id, 'amount', s.amount) order by s.member_id)
      from public.expense_shares s where s.expense_id = e.id
    ), '[]'::jsonb)
  )
  from public.expenses e where e.id = p_expense_id;
$$;

-- 負担者の一覧(jsonb: [{"member_id": "...", "amount": 1000}, ...])を検証して保存する
create function private.save_expense_shares(
  p_expense public.expenses,
  p_shares jsonb
)
returns void
language plpgsql
set search_path = ''
as $$
declare
  v_count int;
  v_distinct int;
  v_sum bigint;
  v_bad int;
begin
  delete from public.expense_shares where expense_id = p_expense.id;

  if p_expense.funding <> 'split' then
    if p_shares is not null and jsonb_array_length(p_shares) > 0 then
      raise exception 'shares are only allowed for split expenses';
    end if;
    return;
  end if;

  if p_shares is null or jsonb_typeof(p_shares) <> 'array' or jsonb_array_length(p_shares) = 0 then
    raise exception 'split expense requires at least one share';
  end if;

  select count(*), count(distinct (x ->> 'member_id')), sum((x ->> 'amount')::int)
  into v_count, v_distinct, v_sum
  from jsonb_array_elements(p_shares) x;

  if v_count <> v_distinct then
    raise exception 'duplicate member in shares';
  end if;
  if v_sum is distinct from p_expense.amount::bigint then
    raise exception 'sum of shares (%) must equal amount (%)', v_sum, p_expense.amount;
  end if;

  -- 負担者は、この家族のメンバー
  select count(*) into v_bad
  from jsonb_array_elements(p_shares) x
  where (x ->> 'amount')::int < 0
     or not exists (
       select 1 from public.family_members m
       where m.id = (x ->> 'member_id')::uuid
         and m.family_id = p_expense.family_id
     );
  if v_bad > 0 then
    raise exception 'invalid share member or amount';
  end if;

  insert into public.expense_shares (expense_id, family_id, member_id, amount)
  select p_expense.id, p_expense.family_id, (x ->> 'member_id')::uuid, (x ->> 'amount')::int
  from jsonb_array_elements(p_shares) x;
end;
$$;

-- ある人の負担分を、残りの負担者に配り直す(メンバーを「記録ごと消す」ときに使う)
-- 残りの負担者の負担額に比例して最大剰余法で配る。端数が同じなら支払った人、次に参加した順
-- 残りの負担者がいなければ、支払った人の負担にする
create function private.redistribute_share(p_expense_id uuid, p_member_id uuid)
returns void
language plpgsql
set search_path = ''
as $$
declare
  v_amt bigint;
  v_expense public.expenses;
  v_total bigint;
  v_n int;
begin
  delete from public.expense_shares
  where expense_id = p_expense_id and member_id = p_member_id
  returning amount into v_amt;

  if v_amt is null or v_amt = 0 then
    return;
  end if;

  select * into v_expense from public.expenses where id = p_expense_id;
  select coalesce(sum(amount), 0), count(*) into v_total, v_n
  from public.expense_shares where expense_id = p_expense_id;

  if v_n = 0 then
    insert into public.expense_shares (expense_id, family_id, member_id, amount)
    values (p_expense_id, v_expense.family_id, v_expense.paid_by_member_id, v_amt);
    return;
  end if;

  with base as (
    select
      s.member_id,
      -- 残りの負担額がすべて 0 なら均等に配る
      case when v_total = 0 then 1::bigint else s.amount::bigint end as w,
      (s.member_id = v_expense.paid_by_member_id) as is_payer,
      m.joined_at
    from public.expense_shares s
    join public.family_members m on m.id = s.member_id
    where s.expense_id = p_expense_id
  ),
  tw as (select sum(w) as total_w from base),
  alloc as (
    select b.member_id,
           (v_amt * b.w) / tw.total_w as floor_amt,
           (v_amt * b.w) % tw.total_w as rem,
           b.is_payer, b.joined_at
    from base b cross join tw
  ),
  ranked as (
    select a.*,
           row_number() over (order by a.rem desc, a.is_payer desc, a.joined_at, a.member_id) as rn,
           v_amt - sum(a.floor_amt) over () as leftover
    from alloc a
  )
  update public.expense_shares s
  set amount = s.amount + r.floor_amt + case when r.rn <= r.leftover then 1 else 0 end
  from ranked r
  where s.expense_id = p_expense_id and s.member_id = r.member_id;
end;
$$;

-- =========================================================
-- RPC: 家族
-- =========================================================
create function public.create_family(p_name text)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_profile public.profiles := private.require_onboarded();
  v_family_id uuid;
begin
  insert into public.families (name, created_by)
  values (p_name, v_profile.id)
  returning id into v_family_id;

  insert into public.family_members (family_id, user_id, display_name, role)
  values (v_family_id, v_profile.id, v_profile.display_name, 'owner');

  perform private.log_audit(v_family_id, 'family_created', null, jsonb_build_object('name', p_name));
  return v_family_id;
end;
$$;

create function public.rename_family(p_family_id uuid, p_name text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_old text;
begin
  if not public.is_family_owner(p_family_id) then
    raise exception 'only the owner can rename the family';
  end if;
  select name into v_old from public.families where id = p_family_id;
  update public.families set name = p_name where id = p_family_id;
  perform private.log_audit(p_family_id, 'family_renamed', null,
    jsonb_build_object('before', v_old, 'after', p_name));
end;
$$;

-- 家族と全ての記録を削除する(オーナーのみ)
create function public.delete_family(p_family_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not public.is_family_owner(p_family_id) then
    raise exception 'only the owner can delete the family';
  end if;
  delete from public.families where id = p_family_id;
end;
$$;

-- =========================================================
-- RPC: 招待
-- =========================================================
-- p_member_id を指定すると、そのアカウントなしメンバーへの紐づけ専用の招待になる(オーナーのみ)
-- p_email を指定すると、そのメールアドレスに招待メールを送り、そのアドレスでログインした人だけが参加できる
-- 指定しなければ、リンクをコピーして渡す招待になる
create function public.create_invite(
  p_family_id uuid,
  p_member_id uuid default null,
  p_email text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_token uuid;
  v_email text := nullif(lower(trim(p_email)), '');
begin
  if not public.is_family_member(p_family_id) then
    raise exception 'not a member of this family';
  end if;

  if p_member_id is not null then
    if not public.is_family_owner(p_family_id) then
      raise exception 'only the owner can invite for an existing member';
    end if;
    if not exists (
      select 1 from public.family_members
      where id = p_member_id and family_id = p_family_id and user_id is null
    ) then
      raise exception 'member is not an account-less member of this family';
    end if;
  end if;

  if v_email is not null then
    if v_email !~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$' then
      raise exception 'invalid email address';
    end if;
    -- 知らない人へのメールの大量送信を防ぐ(1人あたり 24 時間で 20 通まで)
    if (
      select count(*) from public.notification_outbox o
      where o.kind = 'invite'
        and o.payload ->> 'inviter_user_id' = auth.uid()::text
        and o.created_at > now() - interval '24 hours'
    ) >= 20 then
      raise exception 'too many invite emails; try again later';
    end if;
  end if;

  insert into public.family_invites (family_id, member_id, created_by, email)
  values (p_family_id, p_member_id, auth.uid(), v_email)
  returning token into v_token;

  if v_email is not null then
    -- 宛先を打ち間違えたときに家族名が他人に届かないよう、家族名は入れない
    insert into public.notification_outbox (family_id, kind, recipient_email, payload)
    select p_family_id, 'invite', v_email, jsonb_build_object(
      'token', i.token,
      'inviter_user_id', auth.uid(),
      'inviter_name', (private.my_member(p_family_id)).display_name,
      'member_name', (select m.display_name from public.family_members m where m.id = p_member_id),
      'expires_at', i.expires_at
    )
    from public.family_invites i where i.token = v_token;
  end if;

  perform private.log_audit(p_family_id, 'invite_created', p_member_id,
    jsonb_build_object('by_email', v_email is not null));
  return v_token;
end;
$$;

create function public.revoke_invite(p_token uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_invite public.family_invites;
begin
  select * into v_invite from public.family_invites where token = p_token;
  if v_invite is null or not public.is_family_member(v_invite.family_id) then
    raise exception 'invite not found';
  end if;
  delete from public.family_invites where token = p_token;
  -- まだ送っていない招待メールは送らない
  delete from public.notification_outbox
  where kind = 'invite' and sent_at is null and payload ->> 'token' = p_token::text;
  perform private.log_audit(v_invite.family_id, 'invite_revoked', v_invite.member_id, '{}');
end;
$$;

-- 招待の確認画面用(ログイン前でも呼べる)
-- 有効な招待のときだけ家族名などを返す。メンバー一覧や記録は返さない
create function public.get_invite_preview(p_token uuid)
returns table (status text, family_name text, inviter_name text, member_name text, email_hint text)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_invite public.family_invites;
  v_member public.family_members;
begin
  select * into v_invite from public.family_invites where token = p_token;

  if v_invite is null then
    return query select 'invalid'::text, null::text, null::text, null::text, null::text;
    return;
  end if;
  if v_invite.used_at is not null then
    return query select 'used'::text, null::text, null::text, null::text, null::text;
    return;
  end if;
  if v_invite.expires_at <= now() then
    return query select 'expired'::text, null::text, null::text, null::text, null::text;
    return;
  end if;
  if v_invite.member_id is not null then
    select * into v_member from public.family_members where id = v_invite.member_id;
    if v_member.user_id is not null then
      return query select 'invalid'::text, null::text, null::text, null::text, null::text;
      return;
    end if;
  end if;

  return query
  select
    'valid'::text,
    f.name,
    (select m.display_name from public.family_members m
      where m.family_id = v_invite.family_id and m.user_id = v_invite.created_by),
    v_member.display_name,
    -- メールで招待したときは、どのアドレスでログインすればよいかを伏せ字で示す(例: t***@example.com)
    case when v_invite.email is not null then
      left(split_part(v_invite.email, '@', 1), 1) || '***@' || split_part(v_invite.email, '@', 2)
    end
  from public.families f
  where f.id = v_invite.family_id;
end;
$$;

create function public.accept_invite(p_token uuid)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_profile public.profiles := private.require_onboarded();
  v_invite public.family_invites;
  v_member_id uuid;
begin
  select * into v_invite from public.family_invites where token = p_token for update;

  if v_invite is null or v_invite.used_at is not null or v_invite.expires_at <= now() then
    raise exception 'invite is invalid or expired';
  end if;

  -- メールで招待したときは、そのメールアドレスでログインした人しか参加できない
  if v_invite.email is not null and v_invite.email is distinct from (
    select lower(u.email) from auth.users u where u.id = v_profile.id
  ) then
    raise exception 'this invite is for a different email address';
  end if;

  if exists (
    select 1 from public.family_members
    where family_id = v_invite.family_id and user_id = v_profile.id
  ) then
    if v_invite.member_id is not null then
      raise exception 'already a member of this family';
    end if;
    -- すでにメンバーなら、招待は使わずにそのまま家族の画面へ
    return v_invite.family_id;
  end if;

  if v_invite.member_id is not null then
    -- アカウントなしのメンバーに、自分のアカウントを紐づける
    update public.family_members
    set user_id = v_profile.id
    where id = v_invite.member_id and user_id is null
    returning id into v_member_id;

    if v_member_id is null then
      raise exception 'invite is invalid or expired';
    end if;
    perform private.log_audit(v_invite.family_id, 'member_linked', v_member_id, '{}');
  else
    insert into public.family_members (family_id, user_id, display_name)
    values (v_invite.family_id, v_profile.id, v_profile.display_name)
    returning id into v_member_id;
    perform private.log_audit(v_invite.family_id, 'member_joined', v_member_id, '{}');
  end if;

  update public.family_invites
  set used_at = now(), used_by = v_profile.id, email = null
  where token = p_token;

  return v_invite.family_id;
end;
$$;

-- =========================================================
-- RPC: メンバー管理(family_members の変更はすべてここを通す)
-- =========================================================
create function public.add_placeholder_member(
  p_family_id uuid,
  p_display_name text,
  p_share_weight numeric default 1
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_member_id uuid;
begin
  if not public.is_family_owner(p_family_id) then
    raise exception 'only the owner can add a member without an account';
  end if;
  insert into public.family_members (family_id, user_id, display_name, share_weight)
  values (p_family_id, null, p_display_name, p_share_weight)
  returning id into v_member_id;
  perform private.log_audit(p_family_id, 'placeholder_member_added', v_member_id, '{}');
  return v_member_id;
end;
$$;

-- オーナーは在籍中の誰の名前でも、本人は自分の名前だけ変えられる
create function public.rename_member(p_member_id uuid, p_display_name text)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_member public.family_members;
begin
  select * into v_member from public.family_members where id = p_member_id;
  if v_member is null
     or not (public.is_family_owner(v_member.family_id) or v_member.user_id = auth.uid()) then
    raise exception 'not allowed to rename this member';
  end if;
  update public.family_members set display_name = p_display_name where id = p_member_id;
  perform private.log_audit(v_member.family_id, 'member_renamed', p_member_id,
    jsonb_build_object('before', v_member.display_name, 'after', p_display_name));
end;
$$;

-- 新しく登録する費用の既定の割合を変える(過去の費用には影響しない)
create function public.change_share_weight(p_member_id uuid, p_share_weight numeric)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_member public.family_members;
begin
  select * into v_member from public.family_members where id = p_member_id;
  if v_member is null or not public.is_family_owner(v_member.family_id) then
    raise exception 'only the owner can change share weights';
  end if;
  update public.family_members set share_weight = p_share_weight where id = p_member_id;
  perform private.log_audit(v_member.family_id, 'share_weight_changed', p_member_id,
    jsonb_build_object('before', v_member.share_weight, 'after', p_share_weight));
end;
$$;

-- オーナーが替わったとき、その家族の申請中の引き継ぎ申請をすべて取り下げにする
-- (申請は「申請した時点のオーナー」に対するものなので、オーナーが替わったら意味がなくなる)
create function private.close_open_ownership_claims(p_family_id uuid)
returns void
language plpgsql
set search_path = ''
as $$
declare
  r record;
begin
  for r in
    update public.ownership_claims set withdrawn_at = now()
    where family_id = p_family_id
      and rejected_at is null and withdrawn_at is null and completed_at is null
    returning id, claimant_member_id
  loop
    perform private.log_audit(p_family_id, 'ownership_claim_withdrawn', r.claimant_member_id,
      jsonb_build_object('claim_id', r.id, 'reason', 'owner_changed'));
    perform private.notify_members(p_family_id, 'ownership_claim_result', array[r.claimant_member_id],
      jsonb_build_object('claim_id', r.id, 'result', 'owner_changed'));
  end loop;
end;
$$;
revoke all on function private.close_open_ownership_claims(uuid) from public;

create function public.transfer_ownership(p_member_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_target public.family_members;
  v_me public.family_members;
begin
  select * into v_target from public.family_members where id = p_member_id;
  if v_target is null or not public.is_family_owner(v_target.family_id) then
    raise exception 'only the owner can transfer ownership';
  end if;
  if v_target.user_id is null then
    raise exception 'new owner must be a member with an account';
  end if;
  v_me := private.my_member(v_target.family_id);
  if v_me.id = v_target.id then
    return;
  end if;

  update public.family_members set role = 'member' where id = v_me.id;
  update public.family_members set role = 'owner' where id = v_target.id;
  perform private.log_audit(v_target.family_id, 'ownership_transferred', v_target.id, '{}');
  perform private.close_open_ownership_claims(v_target.family_id);
end;
$$;

-- メンバーの退出・除外(本人かオーナー)
-- p_delete_records = false: 記録を残す。アカウントとの紐づけを外し、名前はそのままでアカウントなしのメンバーになる
--   (アカウントのある人だけが対象。後から紐づけ用の招待で戻ってこられる)
-- p_delete_records = true : その家族の中のその人の記録を削除する
--   - 活動ログ、払った費用、関わった送金の記録を削除する
--   - 他の人が払った費用の負担分は、残りの負担者に配り直す
--   - メンバーの行も削除する(操作履歴には件数と合計だけ残る)
--   - アカウントなしのメンバーを家族から外すときもこちら(オーナーのみ)
-- オーナーは先に引き継ぎが必要。アカウントを持つのがオーナーだけなら delete_family を使う
create function public.remove_member(p_member_id uuid, p_delete_records boolean default false)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_member public.family_members;
  v_is_self boolean;
  v_activities int := 0;
  v_expenses int := 0;
  v_expenses_total bigint := 0;
  v_settlements int := 0;
  v_expense_id uuid;
begin
  select * into v_member from public.family_members where id = p_member_id;
  if v_member is null then
    raise exception 'member not found';
  end if;

  v_is_self := v_member.user_id is not null and v_member.user_id = auth.uid();
  if not (v_is_self or public.is_family_owner(v_member.family_id)) then
    raise exception 'not allowed to remove this member';
  end if;

  if v_member.role = 'owner' then
    if exists (
      select 1 from public.family_members
      where family_id = v_member.family_id and id <> v_member.id and user_id is not null
    ) then
      raise exception 'transfer ownership before leaving';
    else
      raise exception 'owner is the only member with an account; delete the family instead';
    end if;
  end if;

  if not p_delete_records and v_member.user_id is null then
    raise exception 'member has no account; to remove this member, delete the records';
  end if;

  perform private.lock_family(v_member.family_id);

  -- 外された本人に知らせる(本人が自分で抜けたときは、操作した本人なので送られない)
  perform private.notify_members(v_member.family_id, 'member_removed', array[p_member_id],
    jsonb_build_object('member_name', v_member.display_name,
                       'records', case when p_delete_records then 'deleted' else 'kept' end));

  -- 未解決の引き継ぎ申請は取り下げる
  update public.ownership_claims set withdrawn_at = now()
  where claimant_member_id = p_member_id
    and rejected_at is null and withdrawn_at is null and completed_at is null;

  if p_delete_records then
    with d as (
      delete from public.activities where member_id = p_member_id returning 1
    ) select count(*) into v_activities from d;

    select count(*), coalesce(sum(amount), 0) into v_expenses, v_expenses_total
    from public.expenses where paid_by_member_id = p_member_id;
    delete from public.expenses where paid_by_member_id = p_member_id;

    for v_expense_id in
      select expense_id from public.expense_shares where member_id = p_member_id
    loop
      perform private.redistribute_share(v_expense_id, p_member_id);
    end loop;

    with d as (
      delete from public.settlements
      where from_member_id = p_member_id or to_member_id = p_member_id
      returning 1
    ) select count(*) into v_settlements from d;

    perform private.log_audit(v_member.family_id,
      case when v_is_self then 'member_left' else 'member_removed' end,
      p_member_id,
      jsonb_build_object(
        'records', 'deleted',
        'activities', v_activities,
        'expenses', v_expenses,
        'expenses_total', v_expenses_total,
        'settlements', v_settlements
      ));

    -- 精算額が変わるので、残った全員に知らせる
    perform private.notify_members(v_member.family_id, 'records_deleted',
      array(select m.id from public.family_members m
            where m.family_id = v_member.family_id and m.id <> p_member_id),
      jsonb_build_object('member_name', v_member.display_name,
                         'activities', v_activities, 'expenses', v_expenses,
                         'expenses_total', v_expenses_total, 'settlements', v_settlements));

    delete from public.family_members where id = p_member_id;
  else
    perform private.log_audit(v_member.family_id,
      case when v_is_self then 'member_left' else 'member_removed' end,
      p_member_id,
      jsonb_build_object('records', 'kept'));

    update public.family_members set user_id = null where id = p_member_id;
  end if;
end;
$$;

-- =========================================================
-- RPC: オーナーの引き継ぎ申請
-- =========================================================
create function public.request_ownership_claim(p_family_id uuid)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_me public.family_members := private.my_member(p_family_id);
  v_owner_id uuid;
  v_claim_id uuid;
begin
  if v_me.id is null then
    raise exception 'not a member of this family';
  end if;
  if v_me.role = 'owner' then
    raise exception 'already the owner';
  end if;
  select id into v_owner_id from public.family_members
  where family_id = p_family_id and role = 'owner';
  if v_owner_id is null then
    raise exception 'this family has no owner';
  end if;

  insert into public.ownership_claims (family_id, claimant_member_id, owner_member_id)
  values (p_family_id, v_me.id, v_owner_id)
  returning id into v_claim_id;

  perform private.log_audit(p_family_id, 'ownership_claim_requested', v_me.id, '{}');
  -- オーナーが気づいて却下できるよう、必ずメールで知らせる(この通知はオフにできない)
  perform private.notify_members(p_family_id, 'ownership_claim_requested', array[v_owner_id],
    jsonb_build_object('claim_id', v_claim_id, 'claimant_name', v_me.display_name,
                       'complete_after', now() + interval '14 days'));
  return v_claim_id;
end;
$$;

create function public.reject_ownership_claim(p_claim_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_claim public.ownership_claims;
begin
  select * into v_claim from public.ownership_claims where id = p_claim_id for update;
  if v_claim is null or not public.is_family_owner(v_claim.family_id) then
    raise exception 'only the owner can reject the claim';
  end if;
  if v_claim.rejected_at is not null or v_claim.withdrawn_at is not null or v_claim.completed_at is not null then
    raise exception 'claim is already closed';
  end if;
  update public.ownership_claims set rejected_at = now(), rejected_by = auth.uid() where id = p_claim_id;
  perform private.log_audit(v_claim.family_id, 'ownership_claim_rejected', v_claim.claimant_member_id, '{}');
  perform private.notify_members(v_claim.family_id, 'ownership_claim_result', array[v_claim.claimant_member_id],
    jsonb_build_object('claim_id', p_claim_id, 'result', 'rejected'));
end;
$$;

create function public.withdraw_ownership_claim(p_claim_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_claim public.ownership_claims;
begin
  select * into v_claim from public.ownership_claims where id = p_claim_id for update;
  if v_claim is null or not public.is_my_member(v_claim.claimant_member_id) then
    raise exception 'only the claimant can withdraw the claim';
  end if;
  if v_claim.rejected_at is not null or v_claim.withdrawn_at is not null or v_claim.completed_at is not null then
    raise exception 'claim is already closed';
  end if;
  update public.ownership_claims set withdrawn_at = now() where id = p_claim_id;
  perform private.log_audit(v_claim.family_id, 'ownership_claim_withdrawn', v_claim.claimant_member_id, '{}');
end;
$$;

-- 申請から 14 日たち、却下されていなければ、申請した本人が実行してオーナーになる
-- 戻り値: 'completed'(引き継いだ)/ 'owner_changed'(申請後にオーナーが替わっていたので、申請を終わらせた)
create function public.complete_ownership_claim(p_claim_id uuid)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_claim public.ownership_claims;
  v_claimant public.family_members;
  v_owner public.family_members;
begin
  select * into v_claim from public.ownership_claims where id = p_claim_id for update;
  if v_claim is null or not public.is_my_member(v_claim.claimant_member_id) then
    raise exception 'only the claimant can complete the claim';
  end if;
  if v_claim.rejected_at is not null or v_claim.withdrawn_at is not null or v_claim.completed_at is not null then
    raise exception 'claim is already closed';
  end if;
  if now() < v_claim.created_at + interval '14 days' then
    raise exception 'claim can be completed after %', v_claim.created_at + interval '14 days';
  end if;

  select * into v_claimant from public.family_members where id = v_claim.claimant_member_id;
  select * into v_owner from public.family_members where family_id = v_claim.family_id and role = 'owner';
  -- 申請後にオーナーが替わっていたら、この申請は使えない
  -- エラーにすると取り下げも巻き戻るので、取り下げて結果を返す
  if v_owner.id is distinct from v_claim.owner_member_id then
    update public.ownership_claims set withdrawn_at = now() where id = p_claim_id;
    perform private.log_audit(v_claim.family_id, 'ownership_claim_withdrawn', v_claim.claimant_member_id,
      jsonb_build_object('claim_id', p_claim_id, 'reason', 'owner_changed'));
    return 'owner_changed';
  end if;

  update public.family_members set role = 'member' where id = v_owner.id;
  update public.family_members set role = 'owner' where id = v_claimant.id;
  update public.ownership_claims set completed_at = now() where id = p_claim_id;
  perform private.log_audit(v_claim.family_id, 'ownership_claim_completed', v_claimant.id,
    jsonb_build_object('previous_owner_member_id', v_owner.id, 'previous_owner_name', v_owner.display_name));
  perform private.notify_members(v_claim.family_id, 'ownership_claim_result', array[v_owner.id],
    jsonb_build_object('claim_id', p_claim_id, 'result', 'completed', 'new_owner_name', v_claimant.display_name));
  return 'completed';
end;
$$;

-- =========================================================
-- RPC: 費用
-- p_shares: split のときの負担者と負担額(円)。
--   [{"member_id": "...", "amount": 3334}, ...] の形で、合計は p_amount と一致させる
--   (最大剰余法での計算はアプリ側 src/lib で行い、DB は合計と負担者を検証する)
-- 払った人は、自分自身かアカウントなしのメンバーに限る
-- =========================================================
create function public.create_expense(
  p_family_id uuid,
  p_paid_by_member_id uuid,
  p_amount integer,
  p_funding public.expense_funding,
  p_shares jsonb default null,
  p_spent_on date default null,
  p_category text default null,
  p_note text default null,
  p_care_recipient_id uuid default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_expense public.expenses;
begin
  if not public.is_family_member(p_family_id) then
    raise exception 'not a member of this family';
  end if;
  if not public.can_record_for(p_paid_by_member_id) then
    raise exception 'payer must be yourself or a member without an account';
  end if;

  insert into public.expenses
    (family_id, care_recipient_id, paid_by_member_id, recorded_by, recorded_by_member_id, amount, funding,
     category, note, spent_on)
  values
    (p_family_id, p_care_recipient_id, p_paid_by_member_id, auth.uid(), (private.my_member(p_family_id)).id,
     p_amount, p_funding,
     p_category, p_note, coalesce(p_spent_on, (now() at time zone 'Asia/Tokyo')::date))
  returning * into v_expense;

  perform private.save_expense_shares(v_expense, p_shares);

  if v_expense.funding = 'split' then
    perform private.notify_members(p_family_id, 'expense_created',
      array(select s.member_id from public.expense_shares s where s.expense_id = v_expense.id),
      private.expense_notice(v_expense.id));
  end if;
  return v_expense.id;
end;
$$;

-- 編集・削除できるのは、登録した人、払った人本人、オーナー
create function private.can_edit_expense(p_expense public.expenses)
returns boolean
language sql
stable
set search_path = ''
as $$
  select public.is_family_member(p_expense.family_id) and (
    p_expense.recorded_by = auth.uid()
    or public.is_my_member(p_expense.paid_by_member_id)
    or public.is_family_owner(p_expense.family_id)
  );
$$;

create function public.update_expense(
  p_expense_id uuid,
  p_paid_by_member_id uuid,
  p_amount integer,
  p_funding public.expense_funding,
  p_shares jsonb default null,
  p_spent_on date default null,
  p_category text default null,
  p_note text default null,
  p_care_recipient_id uuid default null
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_expense public.expenses;
  v_before jsonb;
begin
  select * into v_expense from public.expenses where id = p_expense_id for update;
  if v_expense is null or v_expense.deleted_at is not null or not private.can_edit_expense(v_expense) then
    raise exception 'not allowed to edit this expense';
  end if;
  if v_expense.refunded_at is not null then
    raise exception 'undo the refund before editing this expense';
  end if;
  if p_paid_by_member_id <> v_expense.paid_by_member_id
     and not public.can_record_for(p_paid_by_member_id) then
    raise exception 'payer must be yourself or a member without an account';
  end if;

  perform private.lock_family(v_expense.family_id);
  v_before := private.expense_snapshot(p_expense_id);

  update public.expenses
  set paid_by_member_id = p_paid_by_member_id,
      amount = p_amount,
      funding = p_funding,
      spent_on = coalesce(p_spent_on, spent_on),
      category = p_category,
      note = p_note,
      care_recipient_id = p_care_recipient_id,
      updated_at = now()
  where id = p_expense_id
  returning * into v_expense;

  perform private.save_expense_shares(v_expense, p_shares);

  perform private.log_audit(v_expense.family_id, 'expense_updated', v_expense.paid_by_member_id,
    jsonb_build_object('expense_id', p_expense_id, 'before', v_before,
                       'after', private.expense_snapshot(p_expense_id)));

  -- 変更の前か後に負担者だった人に知らせる(精算額が変わるため)
  perform private.notify_members(v_expense.family_id, 'expense_changed',
    array(
      select (x ->> 'member_id')::uuid from jsonb_array_elements(v_before -> 'shares') x
      union
      select s.member_id from public.expense_shares s where s.expense_id = p_expense_id
    ),
    private.expense_notice(p_expense_id) || jsonb_build_object(
      'change', 'updated', 'before_amount', v_before -> 'amount'));
end;
$$;

create function public.delete_expense(p_expense_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_expense public.expenses;
begin
  select * into v_expense from public.expenses where id = p_expense_id for update;
  if v_expense is null or v_expense.deleted_at is not null or not private.can_edit_expense(v_expense) then
    raise exception 'not allowed to delete this expense';
  end if;
  if v_expense.refunded_at is not null then
    raise exception 'undo the refund before deleting this expense';
  end if;

  update public.expenses set deleted_at = now(), deleted_by = auth.uid() where id = p_expense_id;
  perform private.log_audit(v_expense.family_id, 'expense_deleted', v_expense.paid_by_member_id,
    jsonb_build_object('expense_id', p_expense_id, 'before', private.expense_snapshot(p_expense_id)));
  perform private.notify_members(v_expense.family_id, 'expense_changed',
    array(select s.member_id from public.expense_shares s where s.expense_id = p_expense_id),
    private.expense_notice(p_expense_id) || jsonb_build_object('change', 'deleted'));
end;
$$;

-- advance(親のお金から返してもらう分)の返金済み / 取り消し
-- 立て替えた本人とオーナーが実行できる
create function public.set_advance_refunded(p_expense_id uuid, p_refunded boolean)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_expense public.expenses;
begin
  select * into v_expense from public.expenses where id = p_expense_id for update;
  if v_expense is null or v_expense.deleted_at is not null or v_expense.funding <> 'advance'
     or not public.is_family_member(v_expense.family_id)
     or not (public.is_my_member(v_expense.paid_by_member_id) or public.is_family_owner(v_expense.family_id)) then
    raise exception 'not allowed to change the refund status of this expense';
  end if;
  if p_refunded = (v_expense.refunded_at is not null) then
    return;
  end if;

  update public.expenses
  set refunded_at = case when p_refunded then now() end,
      refunded_by = case when p_refunded then auth.uid() end
  where id = p_expense_id;

  perform private.log_audit(v_expense.family_id,
    case when p_refunded then 'advance_refunded' else 'advance_refund_undone' end,
    v_expense.paid_by_member_id,
    jsonb_build_object('expense_id', p_expense_id, 'amount', v_expense.amount));
end;
$$;

-- =========================================================
-- RPC: 精算
-- =========================================================
-- メンバーごとの精算額
create function public.family_settlement(p_family_id uuid)
returns table (
  member_id uuid,
  display_name text,
  has_account boolean,
  paid bigint,
  share bigint,
  sent bigint,
  received bigint,
  balance bigint
)
language sql
stable
security definer
set search_path = ''
as $$
  select
    m.id, m.display_name, m.user_id is not null,
    b.paid, b.share, b.sent, b.received, b.balance
  from private.member_balances(p_family_id) b
  join public.family_members m on m.id = b.member_id
  where public.is_family_member(p_family_id)
  order by b.balance desc, m.joined_at, m.id;
$$;

-- 送金を記録する(払った人・受け取った人・オーナー)
-- 上限 = min(払う人がまだ払うべき額, 受け取る人がまだ受け取るべき額)
-- 受け取った本人が記録した場合は、その場で確認済みにする
create function public.record_settlement(
  p_family_id uuid,
  p_from_member_id uuid,
  p_to_member_id uuid,
  p_amount integer,
  p_paid_on date default null,
  p_note text default null
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_from_balance bigint;
  v_to_balance bigint;
  v_limit bigint;
  v_by_receiver boolean := public.is_my_member(p_to_member_id);
  v_id uuid;
begin
  if not public.is_family_member(p_family_id) then
    raise exception 'not a member of this family';
  end if;
  if not (public.is_my_member(p_from_member_id) or v_by_receiver or public.is_family_owner(p_family_id)) then
    raise exception 'only the payer, the receiver or the owner can record a settlement';
  end if;

  perform private.lock_family(p_family_id);

  select balance into v_from_balance from private.member_balances(p_family_id) where member_id = p_from_member_id;
  select balance into v_to_balance from private.member_balances(p_family_id) where member_id = p_to_member_id;
  if v_from_balance is null or v_to_balance is null then
    raise exception 'member not found in this family';
  end if;

  v_limit := least(-v_from_balance, v_to_balance);
  if v_limit <= 0 then
    raise exception 'nothing to settle between these members';
  end if;
  if p_amount > v_limit then
    raise exception 'amount exceeds the outstanding balance (max %)', v_limit;
  end if;

  insert into public.settlements
    (family_id, from_member_id, to_member_id, amount, paid_on, note, recorded_by, recorded_by_member_id,
     confirmed_at, confirmed_by)
  values
    (p_family_id, p_from_member_id, p_to_member_id, p_amount,
     coalesce(p_paid_on, (now() at time zone 'Asia/Tokyo')::date), p_note, auth.uid(),
     (private.my_member(p_family_id)).id,
     case when v_by_receiver then now() end,
     case when v_by_receiver then auth.uid() end)
  returning id into v_id;

  perform private.log_audit(p_family_id, 'settlement_recorded', p_to_member_id,
    jsonb_build_object('settlement_id', v_id, 'from_member_id', p_from_member_id, 'amount', p_amount));
  -- 受け取る人には「確認してください」、払った人には「記録されました」(記録した本人には送らない)
  perform private.notify_members(p_family_id, 'settlement_recorded',
    array[p_from_member_id, p_to_member_id], private.settlement_notice(v_id));
  return v_id;
end;
$$;

-- 受け取った本人だけが確認できる
create function public.confirm_settlement(p_settlement_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_s public.settlements;
begin
  select * into v_s from public.settlements where id = p_settlement_id for update;
  if v_s is null or v_s.cancelled_at is not null
     or not public.is_family_member(v_s.family_id) or not public.is_my_member(v_s.to_member_id) then
    raise exception 'only the receiver can confirm this settlement';
  end if;
  if v_s.confirmed_at is not null then
    return;
  end if;
  update public.settlements set confirmed_at = now(), confirmed_by = auth.uid() where id = p_settlement_id;
  perform private.log_audit(v_s.family_id, 'settlement_confirmed', v_s.to_member_id,
    jsonb_build_object('settlement_id', p_settlement_id, 'amount', v_s.amount));
  perform private.notify_members(v_s.family_id, 'settlement_confirmed',
    array[v_s.from_member_id], private.settlement_notice(p_settlement_id));
end;
$$;

-- 未確認: 記録した人・受け取った人(「受け取っていない」)・オーナー / 確認済み: オーナーのみ
create function public.cancel_settlement(p_settlement_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_s public.settlements;
  v_allowed boolean;
begin
  select * into v_s from public.settlements where id = p_settlement_id for update;
  if v_s is null or v_s.cancelled_at is not null or not public.is_family_member(v_s.family_id) then
    raise exception 'settlement not found';
  end if;

  if v_s.confirmed_at is null then
    v_allowed := v_s.recorded_by = auth.uid()
      or public.is_my_member(v_s.to_member_id)
      or public.is_family_owner(v_s.family_id);
  else
    v_allowed := public.is_family_owner(v_s.family_id);
  end if;
  if not coalesce(v_allowed, false) then
    raise exception 'not allowed to cancel this settlement';
  end if;

  update public.settlements set cancelled_at = now(), cancelled_by = auth.uid() where id = p_settlement_id;
  perform private.log_audit(v_s.family_id, 'settlement_cancelled', v_s.to_member_id,
    jsonb_build_object('settlement_id', p_settlement_id, 'amount', v_s.amount,
                       'was_confirmed', v_s.confirmed_at is not null));
  perform private.notify_members(v_s.family_id, 'settlement_cancelled',
    array[v_s.from_member_id, v_s.to_member_id], private.settlement_notice(p_settlement_id));
end;
$$;

-- =========================================================
-- ダッシュボード: 今月のようす(日本時間の月で集計)
-- p_month はその月の任意の日付
-- =========================================================
create function public.family_monthly_summary(p_family_id uuid, p_month date)
returns table (
  member_id uuid,
  display_name text,
  has_account boolean,
  activity_count bigint,
  total_minutes bigint,
  advanced_amount bigint
)
language sql
stable
security invoker
set search_path = ''
as $$
  with bounds as (
    select date_trunc('month', p_month)::date as d0,
           (date_trunc('month', p_month) + interval '1 month')::date as d1
  ),
  act as (
    select a.member_id as mid, count(*) as c, coalesce(sum(a.duration_minutes), 0)::bigint as mins
    from public.activities a, bounds b
    where a.family_id = p_family_id
      and a.occurred_at >= (b.d0::timestamp at time zone 'Asia/Tokyo')
      and a.occurred_at <  (b.d1::timestamp at time zone 'Asia/Tokyo')
    group by 1
  ),
  exp as (
    select e.paid_by_member_id as mid, sum(e.amount)::bigint as s
    from public.expenses e, bounds b
    where e.family_id = p_family_id
      and e.funding in ('split', 'advance')
      and e.deleted_at is null
      and e.spent_on >= b.d0 and e.spent_on < b.d1
    group by 1
  )
  select m.id, m.display_name, m.user_id is not null,
         coalesce(act.c, 0), coalesce(act.mins, 0), coalesce(exp.s, 0)
  from public.family_members m
  left join act on act.mid = m.id
  left join exp on exp.mid = m.id
  where m.family_id = p_family_id
  order by m.joined_at, m.id;
$$;

-- =========================================================
-- アカウント削除時の保険(通常はアプリの退会処理で家族ごとに remove_member を済ませてから消す)
-- 残っている所属は「記録を残す」扱いでアカウントなしのメンバーにし、オーナーなら自動で引き継ぐ
-- =========================================================
create function private.handle_profile_deleted()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  r public.family_members;
  v_new_owner uuid;
begin
  for r in
    select * from public.family_members where user_id = old.id
  loop
    if r.role = 'owner' then
      update public.family_members set role = 'member' where id = r.id;
      select id into v_new_owner from public.family_members
      where family_id = r.family_id and id <> r.id and user_id is not null
      order by joined_at, id -- 同時に参加していても、毎回同じ人を選ぶ
      limit 1;
      if v_new_owner is not null then
        update public.family_members set role = 'owner' where id = v_new_owner;
        perform private.log_audit(r.family_id, 'owner_auto_assigned', v_new_owner, '{}');
      end if;
      perform private.close_open_ownership_claims(r.family_id);
      -- アカウントを持つメンバーが他にいない家族は、そのまま残る(誰もログインできない)
    end if;

    perform private.log_audit(r.family_id, 'member_account_deleted', r.id, jsonb_build_object('records', 'kept'));

    update public.ownership_claims set withdrawn_at = now()
    where claimant_member_id = r.id and rejected_at is null and withdrawn_at is null and completed_at is null;
    update public.family_members set user_id = null where id = r.id;
  end loop;
  return old;
end;
$$;

create trigger on_profile_deleted
  before delete on public.profiles
  for each row execute function private.handle_profile_deleted();

-- 活動ログは直接 insert するので、入力した人(アカウントとメンバー)はトリガーで決める
-- クライアントが送った値は使わない
create function private.set_activity_recorder()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  new.recorded_by := auth.uid();
  new.recorded_by_member_id := (private.my_member(new.family_id)).id;
  return new;
end;
$$;
revoke all on function private.set_activity_recorder() from public;

create trigger set_activity_recorder
  before insert on public.activities
  for each row execute function private.set_activity_recorder();

-- 編集で「やった人」を付け替えるときだけ、付け替え先が自分かアカウントなしのメンバーかを確かめる
-- (RLS の with check で毎回確かめると、アカウントなしだった人が後から参加したとき、
--  代理で入力した人がメモも直せなくなるため。update_expense の立て替えた人と同じ考え方)
-- RLS と同じく、利用者(authenticated)の操作だけを確かめる。管理者(postgres・service_role)の修正は止めない
-- そのため security definer にしない(current_user で呼び出した役割を見る)
create function private.check_activity_member_change()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if current_user = 'authenticated'
     and new.member_id is distinct from old.member_id
     and not public.can_record_for(new.member_id) then
    raise exception 'member must be yourself or a member without an account';
  end if;
  return new;
end;
$$;
revoke all on function private.check_activity_member_change() from public;

create trigger check_activity_member_change
  before update on public.activities
  for each row execute function private.check_activity_member_change();

-- =========================================================
-- メール通知: 定期実行と送信処理
-- 定期実行(pg_cron)の登録は、本番の設定と一緒に別のマイグレーションで行う(docs/PLAN.md の Phase 8)
-- =========================================================
-- 週1回のまとめを積む(直近 7 日)。アカウントを持つメンバーに、家族ごとに1通
create function private.enqueue_weekly_digests()
returns integer
language plpgsql
set search_path = ''
as $$
declare
  v_count integer;
begin
  with stats as (
    select
      f.id as family_id,
      f.name as family_name,
      (select count(*) from public.activities a
        where a.family_id = f.id and a.occurred_at > now() - interval '7 days') as activity_count,
      (select coalesce(sum(a.duration_minutes), 0) from public.activities a
        where a.family_id = f.id and a.occurred_at > now() - interval '7 days') as total_minutes,
      (select count(*) from public.expenses e
        where e.family_id = f.id and e.deleted_at is null and e.created_at > now() - interval '7 days') as expense_count,
      (select coalesce(sum(e.amount), 0) from public.expenses e
        where e.family_id = f.id and e.deleted_at is null and e.created_at > now() - interval '7 days') as expense_total
    from public.families f
  ), ins as (
    insert into public.notification_outbox (family_id, kind, recipient_user_id, payload)
    select s.family_id, 'weekly_digest', m.user_id, jsonb_build_object(
      'family_name', s.family_name,
      'activity_count', s.activity_count,
      'total_minutes', s.total_minutes,
      'expense_count', s.expense_count,
      'expense_total', s.expense_total,
      'my_balance', (select b.balance from private.member_balances(s.family_id) b where b.member_id = m.id)
    )
    from stats s
    join public.family_members m on m.family_id = s.family_id and m.user_id is not null
    where not exists (
      select 1 from public.notification_preferences np
      where np.user_id = m.user_id and np.kind = 'weekly_digest' and not np.enabled
    )
    returning 1
  )
  select count(*) into v_count from ins;
  return v_count;
end;
$$;

-- 送り終えたメールは 30 日で消す(本文の値に名前や金額が含まれるため)
create function private.purge_notifications()
returns integer
language sql
set search_path = ''
as $$
  with d as (
    delete from public.notification_outbox
    where created_at < now() - interval '30 days' and (sent_at is not null or attempts >= 5)
    returning 1
  )
  select count(*)::integer from d;
$$;

-- 送信処理(service_role だけが呼べる)が、送るメールを取り出す。宛先のメールアドレスもここで返す
-- 取り出した行は 10 分先まで他の送信処理に渡さない(二重送信の防止)。5 回失敗したらあきらめる
create function public.lease_notifications(p_limit integer default 50)
returns table (
  id bigint, family_id uuid, kind public.notification_kind, email text, payload jsonb, attempts integer
)
language sql
security definer
set search_path = ''
as $$
  with picked as (
    select o.id from public.notification_outbox o
    where o.sent_at is null and o.send_after <= now() and o.attempts < 5
    order by o.id
    limit p_limit
    for update skip locked
  ), leased as (
    update public.notification_outbox o
    set attempts = o.attempts + 1, send_after = now() + interval '10 minutes'
    from picked
    where o.id = picked.id
    returning o.*
  )
  select l.id, l.family_id, l.kind, coalesce(l.recipient_email, u.email), l.payload, l.attempts
  from leased l
  left join auth.users u on u.id = l.recipient_user_id;
$$;

-- 送信の結果を記録する。p_error が null なら送信済み。失敗なら間隔を空けて送り直す
create function public.finish_notification(p_id bigint, p_error text default null)
returns void
language sql
security definer
set search_path = ''
as $$
  update public.notification_outbox
  set sent_at = case when p_error is null then now() end,
      last_error = p_error,
      send_after = case when p_error is null then send_after
                        else now() + interval '5 minutes' * power(2, attempts) end
  where id = p_id;
$$;

-- =========================================================
-- RLS
-- =========================================================
alter table public.profiles          enable row level security;
alter table public.families          enable row level security;
alter table public.family_members    enable row level security;
alter table public.family_invites    enable row level security;
alter table public.care_recipients   enable row level security;
alter table public.care_contacts     enable row level security;
alter table public.activities        enable row level security;
alter table public.expenses          enable row level security;
alter table public.expense_shares    enable row level security;
alter table public.settlements       enable row level security;
alter table public.tasks             enable row level security;
alter table public.family_audit_logs enable row level security;
alter table public.ownership_claims  enable row level security;
alter table public.notification_preferences enable row level security;
alter table public.notification_outbox      enable row level security;

-- profiles: 自分だけ。家族の中の名前は family_members.display_name を使う
create policy "profiles_select" on public.profiles for select to authenticated
  using (id = (select auth.uid()));
create policy "profiles_update" on public.profiles for update to authenticated
  using (id = (select auth.uid())) with check (id = (select auth.uid()));
revoke update on public.profiles from anon, authenticated;
grant update (display_name, onboarded_at, last_family_id) on public.profiles to authenticated;

-- 以下は読むだけ(変更は RPC 経由のみ)
create policy "families_select" on public.families for select to authenticated
  using (public.is_family_member(id));
create policy "members_select" on public.family_members for select to authenticated
  using (public.is_family_member(family_id));
create policy "invites_select" on public.family_invites for select to authenticated
  using (public.is_family_member(family_id));
create policy "expenses_select" on public.expenses for select to authenticated
  using (public.is_family_member(family_id));
create policy "expense_shares_select" on public.expense_shares for select to authenticated
  using (public.is_family_member(family_id));
create policy "settlements_select" on public.settlements for select to authenticated
  using (public.is_family_member(family_id));
create policy "audit_logs_select" on public.family_audit_logs for select to authenticated
  using (public.is_family_member(family_id));
create policy "ownership_claims_select" on public.ownership_claims for select to authenticated
  using (public.is_family_member(family_id));

-- 通知の設定: 自分の行だけ読み書きできる
create policy "notification_preferences_own" on public.notification_preferences for all to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));

-- 送るメールの待ち行列: 利用者からは一切触れない(ポリシーなし。送信処理は service_role)
revoke all on public.notification_outbox from anon, authenticated;

-- 親の情報・連絡先: メンバーなら読み書き可
create policy "care_recipients_all" on public.care_recipients for all to authenticated
  using (public.is_family_member(family_id)) with check (public.is_family_member(family_id));
create policy "care_contacts_all" on public.care_contacts for all to authenticated
  using (public.is_family_member(family_id)) with check (public.is_family_member(family_id));

-- 活動ログ: 自分か、アカウントなしのメンバーの分を記録できる
-- 編集・削除は、入力した人か、やった人本人
create policy "activities_select" on public.activities for select to authenticated
  using (public.is_family_member(family_id));
create policy "activities_insert" on public.activities for insert to authenticated
  with check (
    public.is_family_member(family_id)
    and recorded_by = (select auth.uid())
    and public.can_record_for(member_id)
  );
create policy "activities_update" on public.activities for update to authenticated
  using (
    public.is_family_member(family_id)
    and (recorded_by = (select auth.uid()) or public.is_my_member(member_id))
  )
  -- 「やった人」の付け替えはトリガー(check_activity_member_change)で確かめる
  with check (public.is_family_member(family_id));
create policy "activities_delete" on public.activities for delete to authenticated
  using (
    public.is_family_member(family_id)
    and (recorded_by = (select auth.uid()) or public.is_my_member(member_id))
  );
revoke update on public.activities from anon, authenticated;
grant update (member_id, care_recipient_id, kind, note, duration_minutes, occurred_at)
  on public.activities to authenticated;

-- やること: メンバーなら読み書き可(担当者が同じ家族のメンバーであることは複合 FK で保証)
create policy "tasks_select" on public.tasks for select to authenticated
  using (public.is_family_member(family_id));
create policy "tasks_insert" on public.tasks for insert to authenticated
  with check (public.is_family_member(family_id) and created_by = (select auth.uid()));
create policy "tasks_update" on public.tasks for update to authenticated
  using (public.is_family_member(family_id)) with check (public.is_family_member(family_id));
create policy "tasks_delete" on public.tasks for delete to authenticated
  using (public.is_family_member(family_id));
revoke update on public.tasks from anon, authenticated;
grant update (title, assignee_member_id, due_on, done_at) on public.tasks to authenticated;

-- =========================================================
-- 関数の実行権限
-- Supabase は public スキーマの関数を anon にも実行可能にするため、明示的に絞る
-- =========================================================
revoke execute on all functions in schema public from public, anon;
grant execute on all functions in schema public to authenticated;
grant execute on function public.get_invite_preview(uuid) to anon;
-- 送信処理用の関数は service_role だけ
revoke execute on function public.lease_notifications(integer) from authenticated;
revoke execute on function public.finish_notification(bigint, text) from authenticated;
grant execute on function public.lease_notifications(integer) to service_role;
grant execute on function public.finish_notification(bigint, text) to service_role;
revoke execute on all functions in schema private from public, anon, authenticated;
