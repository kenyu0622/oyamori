-- 初期スキーマのシナリオテスト(docs/PLAN.md の 4 章の検証内容)
-- 姉が家族を作るところから、費用・送金・活動・招待・引き継ぎ・退出・アカウント削除・通知までを順に確かめる
-- すべて1つのトランザクションの中で行い、最後に rollback する(now() はテスト中ずっと同じ時刻になる)
--
-- ユーザー: 姉(a…)、私(b…)、兄(c…)、部外者(d…)、妹(e…)、ほか通知用に G/H/I
-- 利用者として操作するときは `set local role authenticated` と `request.jwt.claim.sub` で auth.uid() を切り替える

begin;
create extension if not exists pgtap with schema extensions;
select no_plan();

insert into auth.users (id, email) values
  ('aaaaaaaa-0000-0000-0000-000000000000', 'ane@example.com'),
  ('bbbbbbbb-0000-0000-0000-000000000000', 'me@example.com'),
  ('cccccccc-0000-0000-0000-000000000000', 'ani@example.com'),
  ('dddddddd-0000-0000-0000-000000000000', 'x@example.com');

-- ---------------------------------------------------------
-- 1. オンボーディング
-- ---------------------------------------------------------
set local role authenticated;
set local request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000000';
select throws_ok($$select public.create_family('山田家')$$, 'onboarding required',
  'オンボーディング前は家族を作れない');
update profiles set display_name = '姉', onboarded_at = now();
select throws_ok($$update profiles set created_at = now()$$, '42501', null,
  'profiles の許可されていない列は更新できない');
set local request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000000';
update profiles set display_name = '私', onboarded_at = now();
set local request.jwt.claim.sub = 'cccccccc-0000-0000-0000-000000000000';
update profiles set display_name = '兄', onboarded_at = now();
set local request.jwt.claim.sub = 'dddddddd-0000-0000-0000-000000000000';
update profiles set display_name = '他人', onboarded_at = now();

-- ---------------------------------------------------------
-- 2. 姉が家族を作り、アカウントなしの兄を追加し、私を招待する
-- ---------------------------------------------------------
set local request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000000';
select public.create_family('山田家') as family_id \gset
select public.add_placeholder_member(:'family_id', '兄') as ani_id \gset
select public.create_invite(:'family_id') as inv_me \gset
select id as ane_id from family_members where user_id = auth.uid() \gset

-- ---------------------------------------------------------
-- 3. 招待の確認画面(ログイン前 = anon)と参加
-- ---------------------------------------------------------
reset role;
set local role anon;
set local request.jwt.claim.sub = '';
select is(
  (select row(status, family_name, inviter_name, member_name, email_hint)::text
     from public.get_invite_preview(:'inv_me')),
  '(valid,山田家,姉,,)', 'ログイン前でも招待の内容を確かめられる');
select is((select status from public.get_invite_preview(gen_random_uuid())), 'invalid',
  '存在しない招待は invalid になる');
select throws_ok($$select public.is_family_member(gen_random_uuid())$$, '42501', null,
  'anon は確認画面以外の RPC を呼べない');

reset role;
set local role authenticated;
set local request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000000';
select is(public.accept_invite(:'inv_me'), :'family_id'::uuid, '私が招待で参加できる');
select id as me_id from family_members where user_id = auth.uid() \gset
-- テストは1つのトランザクションなので now() が変わらず、参加日時が全員同じになる。順番を付けておく
reset role;
update family_members set joined_at = '2026-01-01' where id = :'ane_id';
update family_members set joined_at = '2026-01-02' where id = :'ani_id';
update family_members set joined_at = '2026-01-03' where id = :'me_id';
set local role authenticated;
set local request.jwt.claim.sub = 'dddddddd-0000-0000-0000-000000000000';
select throws_ok(format('select public.accept_invite(%L)', :'inv_me'), 'invite is invalid or expired',
  '使用済みの招待は使えない');

-- ---------------------------------------------------------
-- 4. 部外者には何も見えない・直接の書き込みはできない
-- ---------------------------------------------------------
select is((select count(*) from families)::int, 0, '部外者には家族が見えない');
select is((select count(*) from family_members)::int, 0, '部外者にはメンバーが見えない');
select is((select count(*) from family_audit_logs)::int, 0, '部外者には操作履歴が見えない');
select throws_ok($$insert into families (name) values ('x')$$, '42501', null,
  'families に直接 insert できない');
set local request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000000';
with u as (
  update family_members set user_id = 'dddddddd-0000-0000-0000-000000000000'
  where display_name = '兄' returning 1
)
select is(count(*)::int, 0, 'オーナーでも family_members を直接書き換えられない') from u;
select throws_ok(
  format($$insert into expenses (family_id, paid_by_member_id, amount, funding) values (%L, %L, 100, 'split')$$,
    :'family_id', :'ane_id'),
  '42501', null, 'expenses に直接 insert できない');

-- ---------------------------------------------------------
-- 5. 費用: 姉が 10,000 円を3人で分担する
-- ---------------------------------------------------------
select throws_ok(
  format($$select public.create_expense(%L, %L, 10000, 'split', %L::jsonb)$$, :'family_id', :'ane_id',
    jsonb_build_array(
      jsonb_build_object('member_id', :'ane_id', 'amount', 3333),
      jsonb_build_object('member_id', :'me_id', 'amount', 3333),
      jsonb_build_object('member_id', :'ani_id', 'amount', 3333))),
  'sum of shares (9999) must equal amount (10000)', '負担額の合計が金額と合わなければ保存できない');
-- 費用の日付は決めておく(既定の「今日」だと、7 の月のまとめの結果が実行する日で変わる)
select public.create_expense(:'family_id', :'ane_id', 10000, 'split',
  jsonb_build_array(
    jsonb_build_object('member_id', :'ane_id', 'amount', 3334),
    jsonb_build_object('member_id', :'me_id', 'amount', 3333),
    jsonb_build_object('member_id', :'ani_id', 'amount', 3333)),
  '2026-11-05') as exp1 \gset
set local request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000000';
select throws_ok(format($$select public.create_expense(%L, %L, 500, 'advance')$$, :'family_id', :'ane_id'),
  'payer must be yourself or a member without an account',
  'アカウントを持つ他のメンバーを「払った人」にできない');
-- 私が、アカウントなしの兄の分を代理で記録する(3,000 円を兄と私で分担)
select public.create_expense(:'family_id', :'ani_id', 3000, 'split',
  jsonb_build_array(
    jsonb_build_object('member_id', :'ani_id', 'amount', 1500),
    jsonb_build_object('member_id', :'me_id', 'amount', 1500)),
  '2026-11-05') as exp2 \gset
select is(
  (select string_agg(display_name || ':' || paid || '/' || share || '/' || balance, ',' order by display_name)
     from public.family_settlement(:'family_id')),
  '兄:3000/4833/-1833,姉:10000/3334/6666,私:0/4833/-4833', '精算額(払った額/負担額/差額)');
select is((select sum(balance) from public.family_settlement(:'family_id'))::int, 0,
  '差額の合計は 0 になる');

-- ---------------------------------------------------------
-- 6. 送金: 上限、受け取りの確認、取り消し
-- ---------------------------------------------------------
select throws_ok(format('select public.record_settlement(%L, %L, %L, 5000)', :'family_id', :'me_id', :'ane_id'),
  'amount exceeds the outstanding balance (max 4833)', '払いすぎの送金は記録できない');
select public.record_settlement(:'family_id', :'me_id', :'ane_id', 1000) as st1 \gset
select ok((select confirmed_at is null from settlements where id = :'st1'), '記録した直後は未確認');
select throws_ok(format('select public.confirm_settlement(%L)', :'st1'),
  'only the receiver can confirm this settlement', '払った側は受け取りを確認できない');
set local request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000000';
select lives_ok(format('select public.confirm_settlement(%L)', :'st1'), '受け取った側は確認できる');
set local request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000000';
select throws_ok(format('select public.cancel_settlement(%L)', :'st1'),
  'not allowed to cancel this settlement', '確認済みの送金はオーナー以外取り消せない');
select is(
  (select string_agg(display_name || ':' || balance, ',' order by display_name)
     from public.family_settlement(:'family_id')),
  '兄:-1833,姉:5666,私:-3833', '送金が精算額に反映される');

-- ---------------------------------------------------------
-- 7. 活動: 自分とアカウントなしの分だけ記録できる
-- ---------------------------------------------------------
insert into activities (family_id, member_id, recorded_by, kind, duration_minutes, occurred_at)
values (:'family_id', :'me_id', auth.uid(), 'call', 30, '2026-11-10 10:00+09'),
       (:'family_id', :'ani_id', auth.uid(), 'visit', 180, '2026-11-01 08:00+09');
select throws_ok(
  format($$insert into activities (family_id, member_id, recorded_by, kind) values (%L, %L, auth.uid(), 'call')$$,
    :'family_id', :'ane_id'),
  '42501', null, 'アカウントを持つ他のメンバーの活動は記録できない');
insert into activities (family_id, member_id, recorded_by, kind, occurred_at)
values (:'family_id', :'me_id', auth.uid(), 'call', '2026-10-31 23:30+09');
-- 入力した人をなりすませない(トリガーが上書きする)
insert into activities (family_id, member_id, recorded_by, recorded_by_member_id, kind, occurred_at)
values (:'family_id', :'ani_id', 'aaaaaaaa-0000-0000-0000-000000000000', :'ane_id', 'paperwork',
        '2026-11-02 09:00+09');
select ok(
  (select recorded_by = auth.uid() and recorded_by_member_id = :'me_id'::uuid
     from activities where kind = 'paperwork'),
  '入力した人はトリガーで自分になる(なりすませない)');
select is((select count(*) from expenses where recorded_by_member_id is null)::int, 0,
  '費用の入力メンバーが入る');
select is((select count(*) from settlements where recorded_by_member_id is null)::int, 0,
  '送金の入力メンバーが入る');
select is(
  (select string_agg(display_name || ':' || activity_count || '/' || total_minutes || '/' || advanced_amount,
                     ',' order by display_name)
     from public.family_monthly_summary(:'family_id', '2026-11-15')),
  '兄:2/180/3000,姉:0/0/10000,私:1/30/0', '月のまとめ(日本時間の月で数える)');

-- ---------------------------------------------------------
-- 8. 兄が後から参加する(アカウントなしのメンバーに紐づける)
-- ---------------------------------------------------------
select throws_ok(format('select public.create_invite(%L, %L)', :'family_id', :'ani_id'),
  'only the owner can invite for an existing member', 'オーナー以外は紐づけの招待を作れない');
set local request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000000';
select public.create_invite(:'family_id', :'ani_id') as inv_ani \gset
reset role;
set local role anon;
set local request.jwt.claim.sub = '';
select is((select member_name from public.get_invite_preview(:'inv_ani')), '兄',
  '紐づけの招待には、紐づけ先の名前が出る');
reset role;
set local role authenticated;
set local request.jwt.claim.sub = 'cccccccc-0000-0000-0000-000000000000';
select isnt(public.accept_invite(:'inv_ani'), null, '兄が紐づけの招待で参加できる');
select ok((select user_id is not null from family_members where id = :'ani_id'),
  '兄のメンバーにアカウントが紐づく');
with u as (update activities set note = '兄が追記' where member_id = :'ani_id' returning 1)
select is(count(*)::int, 2, '兄は、代理で記録された自分の活動を編集できる') from u;
select throws_ok(format('update activities set member_id = %L where member_id = %L', :'ane_id', :'ani_id'),
  'member must be yourself or a member without an account', '兄は、やった人を姉に付け替えられない');
set local request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000000';
with u as (update activities set note = '私が修正', duration_minutes = 90 where member_id = :'ani_id' returning 1)
select is(count(*)::int, 2, '代理で入力した私は、兄の参加後もメモや時間を直せる') from u;
select throws_ok(format('update activities set member_id = %L where member_id = %L', :'ane_id', :'ani_id'),
  'member must be yourself or a member without an account', '代理で入力した私も、姉には付け替えられない');
with u as (update activities set member_id = :'me_id' where member_id = :'ani_id' and kind = 'visit' returning 1)
select is(count(*)::int, 1, '自分には付け替えられる') from u;
select throws_ok(
  format($$update activities set member_id = %L where member_id = %L and kind = 'visit'$$, :'ani_id', :'me_id'),
  'member must be yourself or a member without an account', '参加済みの兄には付け替え直せない');
-- 管理者は付け替えられる(トリガーは利用者の操作だけを確かめる)
reset role;
with u as (update activities set member_id = :'ani_id' where member_id = :'me_id' and kind = 'visit' returning 1)
select is(count(*)::int, 1, '管理者はデータを直せる') from u;
set local role authenticated;
set local request.jwt.claim.sub = 'cccccccc-0000-0000-0000-000000000000';

-- ---------------------------------------------------------
-- 9. 分担割合の変更(オーナーだけ)
-- ---------------------------------------------------------
select throws_ok(format('select public.change_share_weight(%L, 2)', :'ani_id'),
  'only the owner can change share weights', 'オーナー以外は割合を変えられない');
set local request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000000';
select lives_ok(format('select public.change_share_weight(%L, 2)', :'ani_id'), 'オーナーは割合を変えられる');

-- ---------------------------------------------------------
-- 10. 兄を「記録ごと消す」で外す(オーナー)
-- ---------------------------------------------------------
select lives_ok(format('select public.remove_member(%L, true)', :'ani_id'), '記録ごと消して外せる');
select is(
  (select string_agg(m.display_name || ':' || s.amount, ',' order by m.display_name)
     from expense_shares s join family_members m on m.id = s.member_id
    where s.expense_id = :'exp1'),
  '姉:5001,私:4999', '兄の負担分は、残りの負担者に比率で配り直される');
select is((select count(*) from expenses where id = :'exp2')::int, 0, '兄が払った費用は消える');
select is(
  (select string_agg(display_name || ':' || balance, ',' order by display_name)
     from public.family_settlement(:'family_id')),
  '姉:3999,私:-3999', '外した後の精算額');
select is(
  (select details from family_audit_logs where action = 'member_removed'),
  '{"records": "deleted", "expenses": 1, "activities": 2, "settlements": 0, "expenses_total": 3000}'::jsonb,
  '消した記録の件数が操作履歴に残る');

-- ---------------------------------------------------------
-- 11. オーナーは引き継ぐまで抜けられない / 抜けた人はアカウントなしで残る
-- ---------------------------------------------------------
select throws_ok(format('select public.remove_member(%L, false)', :'ane_id'),
  'transfer ownership before leaving', 'オーナーは引き継ぐまで抜けられない');
select lives_ok(format('select public.transfer_ownership(%L)', :'me_id'), 'オーナーを引き継げる');
select lives_ok(format('select public.remove_member(%L, false)', :'ane_id'), '記録を残して抜けられる');
set local request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000000';
select is(
  (select string_agg(display_name || ':' || role || ':' || (user_id is not null), ',' order by joined_at)
     from family_members where family_id = :'family_id'),
  '姉:member:false,私:owner:true', '抜けた姉はアカウントなしのメンバーとして残る');
select lives_ok(format('select public.change_share_weight(%L, 0)', :'ane_id'), '抜けた人の割合を 0 にできる');
select is((select share_weight from family_members where id = :'ane_id'), 0.00::numeric, '割合が 0 になる');
select throws_ok(format('select public.remove_member(%L, false)', :'ane_id'),
  'member has no account; to remove this member, delete the records',
  'アカウントなしのメンバーは「残す」で外せない');
select public.create_invite(:'family_id', :'ane_id') as inv_back \gset
select is(
  (select string_agg(display_name || ':' || balance, ',' order by display_name)
     from public.family_settlement(:'family_id')),
  '姉:3999,私:-3999', '抜けても精算額は変わらない');
set local request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000000';
select is((select count(*) from families)::int, 0, '抜けた人には家族が見えない');
select isnt(public.accept_invite(:'inv_back'), null, '抜けた人は紐づけの招待で戻れる');

-- ---------------------------------------------------------
-- 12. 費用の編集・論理削除・立て替えの返金
-- ---------------------------------------------------------
set local request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000000';
select public.create_expense(:'family_id', :'me_id', 2000, 'advance') as adv \gset
select lives_ok(format('select public.set_advance_refunded(%L, true)', :'adv'), '返金済みにできる');
select throws_ok(format($$select public.update_expense(%L, %L, 2500, 'advance')$$, :'adv', :'me_id'),
  'undo the refund before editing this expense', '返金済みの費用は編集できない');
select lives_ok(format('select public.set_advance_refunded(%L, false)', :'adv'), '返金済みを取り消せる');
select lives_ok(format($$select public.update_expense(%L, %L, 2500, 'advance')$$, :'adv', :'me_id'),
  '返金済みを取り消せば編集できる');
select lives_ok(format('select public.delete_expense(%L)', :'adv'), '削除できる');
select ok((select deleted_at is not null from expenses where id = :'adv'), '削除は論理削除');
select is(
  (select string_agg(action || ':' || coalesce(details -> 'before' ->> 'amount', '') || '>'
                     || coalesce(details -> 'after' ->> 'amount', ''), ',' order by id)
     from family_audit_logs where action like 'expense_%'),
  'expense_updated:2000>2500,expense_deleted:2500>', '編集と削除の前後が操作履歴に残る');

-- ---------------------------------------------------------
-- 13. オーナーの引き継ぎ申請(14 日)
-- ---------------------------------------------------------
reset role;
insert into auth.users (id, email) values ('eeeeeeee-0000-0000-0000-000000000000', 'imouto@example.com');
update profiles set display_name = '妹', onboarded_at = now() where id = 'eeeeeeee-0000-0000-0000-000000000000';
set local role authenticated;
select public.create_invite(:'family_id') as inv_e \gset
set local request.jwt.claim.sub = 'eeeeeeee-0000-0000-0000-000000000000';
select isnt(public.accept_invite(:'inv_e'), null, '妹が参加する');
reset role;
update family_members set joined_at = '2026-01-05' where user_id = 'eeeeeeee-0000-0000-0000-000000000000';
set local role authenticated;
select public.request_ownership_claim(:'family_id') as claim \gset
select throws_like(format('select public.complete_ownership_claim(%L)', :'claim'),
  'claim can be completed after %', '14 日たつまでは完了できない');
reset role;
update ownership_claims set created_at = now() - interval '15 days' where id = :'claim';
set local role authenticated;
select is(public.complete_ownership_claim(:'claim'), 'completed', '14 日たてば完了できる');
select is(
  (select string_agg(display_name || ':' || role, ',' order by joined_at)
     from family_members where family_id = :'family_id'),
  '姉:member,私:member,妹:owner', '申請した人がオーナーになる');

-- 13b. オーナーが替わったら、申請中の引き継ぎ申請は終わる
select id as imo_id from family_members where user_id = auth.uid() and family_id = :'family_id' \gset
-- (1) 直接の引き継ぎで閉じる
set local request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000000';
select public.request_ownership_claim(:'family_id') as claim2 \gset
set local request.jwt.claim.sub = 'eeeeeeee-0000-0000-0000-000000000000';
select lives_ok(format('select public.transfer_ownership(%L)', :'ane_id'), '妹が姉に引き継ぐ');
select ok((select withdrawn_at is not null from ownership_claims where id = :'claim2'),
  'オーナーを引き継ぐと、申請中の申請は取り下げになる');
set local request.jwt.claim.sub = 'aaaaaaaa-0000-0000-0000-000000000000';
select lives_ok(format('select public.transfer_ownership(%L)', :'imo_id'), '姉が妹に戻す');
-- (2) 完了するときにオーナーが替わっていたら、エラーにせず申請を終わらせる
set local request.jwt.claim.sub = 'bbbbbbbb-0000-0000-0000-000000000000';
select public.request_ownership_claim(:'family_id') as claim3 \gset
reset role;
update ownership_claims set created_at = now() - interval '15 days' where id = :'claim3';
update family_members set role = 'member' where id = :'imo_id';
update family_members set role = 'owner' where id = :'ane_id';
set local role authenticated;
select is(public.complete_ownership_claim(:'claim3'), 'owner_changed',
  'オーナーが替わっていたら owner_changed を返す');
select ok((select withdrawn_at is not null from ownership_claims where id = :'claim3'),
  'その申請は取り下げのまま残る(ロールバックされない)');
reset role;
update family_members set role = 'member' where id = :'ane_id';
update family_members set role = 'owner' where id = :'imo_id';
set local role authenticated;
-- (3) 新しく申請する。この申請は 14 のアカウント削除(自動の引き継ぎ)で閉じるはず
select public.request_ownership_claim(:'family_id') as claim4 \gset

-- ---------------------------------------------------------
-- 14. アカウント削除(オーナーの妹を auth.users から消す)
-- ---------------------------------------------------------
reset role;
delete from auth.users where id = 'eeeeeeee-0000-0000-0000-000000000000';
select is(
  (select string_agg(display_name || ':' || role || ':' || (user_id is not null), ',' order by joined_at)
     from family_members where family_id = :'family_id'),
  '姉:owner:true,私:member:true,妹:member:false', 'オーナーが消えたら、最も古いメンバーがオーナーになる');
select is(
  (select string_agg(actor_name || ':' || action || ':' || target_name, ',' order by id)
     from family_audit_logs where action in ('owner_auto_assigned', 'member_account_deleted')),
  '私:owner_auto_assigned:姉,私:member_account_deleted:妹', '自動の引き継ぎとアカウント削除が操作履歴に残る');
select ok((select withdrawn_at is not null from ownership_claims where id = :'claim4'),
  '自動の引き継ぎで、申請中の申請は取り下げになる');
select is(
  (select count(*) from ownership_claims
    where rejected_at is null and withdrawn_at is null and completed_at is null)::int,
  0, '申請中のまま残る申請はない');
-- 記録が残っている人のアカウントも消せる(FK で止まらない)
delete from auth.users where id = 'bbbbbbbb-0000-0000-0000-000000000000';
select is((select count(*) from expenses where family_id = :'family_id')::int, 2,
  'アカウントを消しても費用は残る');
select is(
  (select string_agg(m.display_name || ':' || a.kind, ',' order by a.occurred_at)
     from activities a join family_members m on m.id = a.recorded_by_member_id
    where a.family_id = :'family_id' and a.recorded_by is null),
  '私:call,私:call', 'アカウントを消しても、入力した人の名前を出せる');

-- ---------------------------------------------------------
-- 15. 家族の削除と、前回開いた家族
-- ---------------------------------------------------------
insert into auth.users (id, email) values ('ffffffff-0000-0000-0000-000000000000', 'f@example.com');
update profiles set onboarded_at = now() where id = 'ffffffff-0000-0000-0000-000000000000';
set local role authenticated;
set local request.jwt.claim.sub = 'ffffffff-0000-0000-0000-000000000000';
select public.create_family('テスト家') as fam2 \gset
select public.add_placeholder_member(:'fam2', '叔父') as p2 \gset
select id as f_id from family_members where user_id = auth.uid() and family_id = :'fam2' \gset
select isnt(public.create_expense(:'fam2', :'f_id', 1000, 'split',
  jsonb_build_array(
    jsonb_build_object('member_id', :'f_id', 'amount', 500),
    jsonb_build_object('member_id', :'p2', 'amount', 500))), null, '費用を登録する');
select isnt(public.record_settlement(:'fam2', :'p2', :'f_id', 500), null, '送金を記録する');
update profiles set last_family_id = :'fam2';
select is((select last_family_id from profiles), :'fam2'::uuid, '前回開いた家族を本人が更新できる');
select lives_ok(format('select public.delete_family(%L)', :'fam2'), 'オーナーは家族を削除できる');
select is((select last_family_id from profiles), null, '家族を削除すると、前回開いた家族は空になる');
reset role;
select is((select count(*) from families where id = :'fam2')::int, 0, '家族が消える');
select is((select count(*) from expenses where family_id = :'fam2')::int, 0, '費用も消える');
select is((select count(*) from settlements where family_id = :'fam2')::int, 0, '送金も消える');

-- ---------------------------------------------------------
-- 16. メール通知
-- ---------------------------------------------------------
insert into auth.users (id, email) values
  ('11111111-0000-0000-0000-000000000000', 'g@example.com'),
  ('22222222-0000-0000-0000-000000000000', 'h@example.com'),
  ('33333333-0000-0000-0000-000000000000', 'i@example.com');
update profiles set onboarded_at = now(), display_name = 'G' where id = '11111111-0000-0000-0000-000000000000';
update profiles set onboarded_at = now(), display_name = 'H' where id = '22222222-0000-0000-0000-000000000000';
update profiles set onboarded_at = now(), display_name = 'I' where id = '33333333-0000-0000-0000-000000000000';
delete from notification_outbox;
set local role authenticated;
set local request.jwt.claim.sub = '11111111-0000-0000-0000-000000000000';
select public.create_family('通知家') as nfam \gset
select id as g_id from family_members where family_id = :'nfam' and user_id = auth.uid() \gset
select public.create_invite(:'nfam', null, ' H@Example.com ') as inv_h \gset
select public.create_invite(:'nfam') as inv_i \gset
select throws_ok(format($$select public.create_invite(%L, null, 'not-an-email')$$, :'nfam'),
  'invalid email address', '形式の正しくないメールアドレスには招待を送れない');
reset role;
select is(
  (select string_agg(kind || ':' || recipient_email || ':' || (payload ? 'family_name'), ',' order by id)
     from notification_outbox),
  'invite:h@example.com:false', 'メール招待は小文字のアドレスで積まれ、家族名を含まない');
set local role anon;
set local request.jwt.claim.sub = '';
select is((select status || ':' || email_hint from public.get_invite_preview(:'inv_h')),
  'valid:h***@example.com', '確認画面では、宛先のアドレスを伏せ字で出す');
reset role;
set local role authenticated;
set local request.jwt.claim.sub = '33333333-0000-0000-0000-000000000000';
select throws_ok(format('select public.accept_invite(%L)', :'inv_h'),
  'this invite is for a different email address', 'メール招待は、宛先以外の人には使えない');
select isnt(public.accept_invite(:'inv_i'), null, 'コピーの招待は誰でも使える');
select id as i_id from family_members where family_id = :'nfam' and user_id = auth.uid() \gset
set local request.jwt.claim.sub = '22222222-0000-0000-0000-000000000000';
select isnt(public.accept_invite(:'inv_h'), null, '宛先の本人はメール招待で参加できる');
select id as h_id from family_members where family_id = :'nfam' and user_id = auth.uid() \gset
reset role;
select ok((select email is null from family_invites where token = :'inv_h'),
  '参加したら、招待のメールアドレスは消える');
delete from notification_outbox;

-- 費用の登録: 負担者のうち、アカウントがあり、本人でない人にだけ送る
set local role authenticated;
set local request.jwt.claim.sub = '11111111-0000-0000-0000-000000000000';
select public.add_placeholder_member(:'nfam', 'P') as p_id \gset
select public.create_expense(:'nfam', :'g_id', 3000, 'split',
  jsonb_build_array(
    jsonb_build_object('member_id', :'g_id', 'amount', 750),
    jsonb_build_object('member_id', :'h_id', 'amount', 750),
    jsonb_build_object('member_id', :'i_id', 'amount', 750),
    jsonb_build_object('member_id', :'p_id', 'amount', 750))) as nexp \gset
select isnt(public.create_expense(:'nfam', :'g_id', 500, 'advance'), null, '立て替えの費用を登録する');
reset role;
select is(
  (select string_agg(o.kind || ':' || p.display_name, ',' order by o.id)
     from notification_outbox o join profiles p on p.id = o.recipient_user_id),
  'expense_created:H,expense_created:I', '分担の費用は負担者(本人とアカウントなしを除く)に送る。立て替えは送らない');
delete from notification_outbox;

-- 通知の設定と、利用者から触れないこと
set local role authenticated;
set local request.jwt.claim.sub = '22222222-0000-0000-0000-000000000000';
insert into notification_preferences (user_id, kind, enabled) values (auth.uid(), 'expense_created', false);
select throws_ok(
  $$insert into notification_preferences (user_id, kind, enabled) values (auth.uid(), 'ownership_claim_requested', false)$$,
  '23514', null, '引き継ぎ申請の通知はオフにできない');
select throws_ok(
  $$insert into notification_preferences (user_id, kind, enabled) values ('11111111-0000-0000-0000-000000000000', 'weekly_digest', false)$$,
  '42501', null, '他人の通知設定は書き換えられない');
select throws_ok($$select count(*) from notification_outbox$$, '42501', null, '利用者は送信待ちのメールを読めない');
select throws_ok($$select * from public.lease_notifications(10)$$, '42501', null, '利用者は送信処理の関数を呼べない');
select public.record_settlement(:'nfam', :'h_id', :'g_id', 750) as nst \gset
set local request.jwt.claim.sub = '11111111-0000-0000-0000-000000000000';
select isnt(public.create_expense(:'nfam', :'g_id', 1000, 'split',
  jsonb_build_array(
    jsonb_build_object('member_id', :'h_id', 'amount', 500),
    jsonb_build_object('member_id', :'i_id', 'amount', 500))), null, 'H がオフにした種類の費用を登録する');
select lives_ok(format('select public.confirm_settlement(%L)', :'nst'), '送金を確認する');
select lives_ok(format($$select public.update_expense(%L, %L, 2000, 'split', %L::jsonb)$$, :'nexp', :'g_id',
  jsonb_build_array(
    jsonb_build_object('member_id', :'g_id', 'amount', 1000),
    jsonb_build_object('member_id', :'h_id', 'amount', 1000))), '負担者を減らして費用を編集する');
reset role;
select is(
  (select string_agg(o.kind || ':' || p.display_name || ':' || (o.payload ->> 'actor_name'), ',' order by o.id)
     from notification_outbox o join profiles p on p.id = o.recipient_user_id),
  'settlement_recorded:G:H,expense_created:I:G,settlement_confirmed:H:G,expense_changed:H:G,expense_changed:I:G',
  'オフにした種類は届かない。編集は前後の負担者に届く');
delete from notification_outbox;

-- 引き継ぎ申請・却下・外す・招待の失効
set local role authenticated;
set local request.jwt.claim.sub = '33333333-0000-0000-0000-000000000000';
select public.request_ownership_claim(:'nfam') as nclaim \gset
set local request.jwt.claim.sub = '11111111-0000-0000-0000-000000000000';
select lives_ok(format('select public.reject_ownership_claim(%L)', :'nclaim'), '申請を却下する');
select lives_ok(format('select public.remove_member(%L, false)', :'i_id'), 'I を外す');
select lives_ok(format('select public.remove_member(%L, true)', :'p_id'), 'P を記録ごと消す');
select public.create_invite(:'nfam', null, 'z@example.com') as inv_z \gset
select lives_ok(format('select public.revoke_invite(%L)', :'inv_z'), '招待を取り消す');
reset role;
select is(
  (select string_agg(o.kind || ':' || p.display_name || ':' || coalesce(o.payload ->> 'result', ''), ',' order by o.id)
     from notification_outbox o join profiles p on p.id = o.recipient_user_id),
  'ownership_claim_requested:G:,ownership_claim_result:I:rejected,member_removed:I:,records_deleted:H:',
  '申請・却下・外された・記録の削除が、それぞれの相手に届く');
select is((select count(*) from notification_outbox where kind = 'invite')::int, 0,
  '取り消した招待のメールは送らない');

-- 16b. 送信処理(service_role)・週のまとめ・送信数の制限
select ok(private.enqueue_weekly_digests() > 0, '週のまとめを積める');
set local role service_role;
select is(
  (select count(*) filter (where email is null) from public.lease_notifications(100))::int, 0,
  '取り出したメールには、すべて宛先がある');
select is((select count(*) from public.lease_notifications(100))::int, 0, '取り出したメールは、すぐには取り出し直せない');
reset role;
select min(id) as first_id from notification_outbox \gset
set local role service_role;
select lives_ok(format('select public.finish_notification(%s)', :first_id), '送れたことを記録する');
select lives_ok(format($$select public.finish_notification(%s, 'smtp error')$$, :first_id + 1), '失敗を記録する');
reset role;
select ok((select sent_at is not null from notification_outbox where id = :first_id), '送れたメールは送信済みになる');
select ok(
  (select sent_at is null and last_error = 'smtp error' and send_after > now()
     from notification_outbox where id = :first_id + 1),
  '失敗したメールは、時間を空けて送り直す');
set local role authenticated;
set local request.jwt.claim.sub = '11111111-0000-0000-0000-000000000000';
do $$
begin
  for i in 1..20 loop
    perform public.create_invite(
      (select family_id from public.family_members where user_id = auth.uid() limit 1),
      null, 'spam' || i || '@example.com');
  end loop;
end
$$;
select throws_ok(format($$select public.create_invite(%L, null, 'spam21@example.com')$$, :'nfam'),
  'too many invite emails; try again later', 'メール招待は 24 時間で 20 通まで');

reset role;
select * from finish();
rollback;
