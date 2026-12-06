-- public スキーマのすべてのテーブルで RLS が有効になっていること
-- (テーブルを足したときに RLS を付け忘れると、publishable key だけで誰でも読み書きできてしまうため)
begin;
create extension if not exists pgtap with schema extensions;
select plan(1);

select is_empty(
  $$select c.relname::text
      from pg_class c join pg_namespace n on n.oid = c.relnamespace
     where n.nspname = 'public' and c.relkind in ('r', 'p') and not c.relrowsecurity$$,
  'public のすべてのテーブルで RLS が有効');

select * from finish();
rollback;
