-- ============================================================================
--  حسابداری شخصی من — اسکیمای امن Supabase (PostgreSQL + RLS سخت‌گیرانه)
--  محل اجرا: Supabase Dashboard → SQL Editor → New query → Run
--
--  مدل امنیتی: هر ردیف یک مالک دارد: user_id = auth.uid()
--  • هیچ «کد اتاق» یا دسترسی ناشناس (anon) وجود ندارد.
--  • فقط کاربرِ واردشده با ایمیل/رمز واقعی Supabase Auth (توکن JWT معتبر)
--    می‌تواند ردیف‌های خودش را بخواند یا بنویسد.
--  • برای anon همهٔ دسترسی‌ها صفر است؛ RLS روی هر ۷ جدول فعال (و force) است و
--    سیاست‌های select/insert/update/delete همگی شرط auth.uid() = user_id دارند.
--
--  جدول‌ها: accounts, categories, parties, transactions, loans,
--           loan_payments, debts
--  کلید اصلی هر جدول ترکیبی است: (user_id, id) تا شناسه‌های دو کاربر هرگز
--  با هم تصادم نکنند. تاریخ‌ها هجری شمسی (متن YYYY-MM-DD جلالی) ذخیره می‌شوند.
--
--  updated_at: تریگر سرور آن را روی now() می‌گذارد تا «آخرین نوشته برنده»
--  (last-write-wins) در همگام‌سازی چنددستگاهی قابل‌اعتماد باشد.
-- ============================================================================

create extension if not exists pgcrypto;

-- ----------------------------------------------------------------------------
-- ۱) تابع تریگر به‌روزرسانی updated_at
-- ----------------------------------------------------------------------------
create or replace function public.pa_touch_updated_at()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

-- ----------------------------------------------------------------------------
-- ۲) جدول‌ها
-- ----------------------------------------------------------------------------

-- حساب‌ها (bank / cash / card ...)
create table if not exists public.accounts (
  user_id     uuid        not null default auth.uid() references auth.users(id) on delete cascade,
  id          text        not null,
  name        text        not null check (char_length(name) between 1 and 120),
  opening     bigint      not null default 0,              -- موجودی اولیه (تومان)
  last4       text        not null default '' check (last4 ~ '^[0-9]{0,4}$'),
  acct_last4  text        not null default '' check (acct_last4 ~ '^[0-9]{0,4}$'),   -- ۴ رقم آخر حساب (اختیاری؛ v20)
  color       text        not null default '',
  archived    boolean     not null default false,
  deleted     boolean     not null default false,
  updated_at  timestamptz not null default now(),
  primary key (user_id, id)
);

-- به‌روزرسانی دیتابیس‌های موجود (اگر جدول accounts را قبلاً ساخته‌ای، فقط همین یک خط را اجرا کن):
-- alter table public.accounts add column if not exists acct_last4 text not null default '';

-- دسته‌بندی‌ها
create table if not exists public.categories (
  user_id     uuid        not null default auth.uid() references auth.users(id) on delete cascade,
  id          text        not null,
  name        text        not null check (char_length(name) between 1 and 120),
  kind        text        not null default 'expense' check (kind in ('expense', 'income', 'both')),
  group_name  text        not null default '' check (char_length(group_name) <= 120),   -- سرگروه/دستهٔ والد (اختیاری؛ v13)
  color       text        not null default '',
  archived    boolean     not null default false,
  deleted     boolean     not null default false,
  updated_at  timestamptz not null default now(),
  primary key (user_id, id)
);

-- به‌روزرسانی دیتابیس‌های موجود (اگر جدول categories را قبلاً ساخته‌ای، فقط همین یک خط را اجرا کن):
-- alter table public.categories add column if not exists group_name text not null default '';

-- طرف‌حساب‌ها (اشخاص/فروشگاه‌ها)
create table if not exists public.parties (
  user_id     uuid        not null default auth.uid() references auth.users(id) on delete cascade,
  id          text        not null,
  name        text        not null check (char_length(name) between 1 and 160),
  phone       text        not null default '',
  note        text        not null default '',
  archived    boolean     not null default false,
  deleted     boolean     not null default false,
  updated_at  timestamptz not null default now(),
  primary key (user_id, id)
);

-- تراکنش‌ها
-- type: expense (هزینه) | income (درآمد) | transfer (بین حساب‌ها) | unassigned (بدون حساب)
create table if not exists public.transactions (
  user_id        uuid        not null default auth.uid() references auth.users(id) on delete cascade,
  id             text        not null,
  type           text        not null check (type in ('expense', 'income', 'transfer', 'unassigned')),
  amount         bigint      not null check (amount >= 0),   -- تومان
  jdate          text        not null check (jdate ~ '^1[3-5][0-9]{2}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])$'),
  jtime          text        not null default '' check (jtime = '' or jtime ~ '^([01][0-9]|2[0-3]):[0-5][0-9]$'),   -- ساعت محلی به وقت ۲۴ساعته (اختیاری)
  account_id     text        not null default '',            -- حساب مبدأ (هزینه/انتقال)
  to_account_id  text        not null default '',            -- حساب مقصد (درآمد/انتقال)
  category_id    text        not null default '',
  party_id       text        not null default '',
  description    text        not null default '',
  sig            text        not null default '',            -- امضای قطعی برای جلوگیری از تکرار
  suggested_type text        not null default '' check (suggested_type in ('', 'expense', 'income', 'transfer')),
  deleted        boolean     not null default false,
  updated_at     timestamptz not null default now(),
  primary key (user_id, id)
);

-- به‌روزرسانی دیتابیس‌های موجود (اگر جدول transactions را قبلاً ساخته‌ای، فقط همین یک خط را اجرا کن):
-- alter table public.transactions add column if not exists jtime text not null default '';
-- alter table public.transactions drop constraint if exists transactions_jtime_check;
-- alter table public.transactions add constraint transactions_jtime_check check (jtime = '' or jtime ~ '^([01][0-9]|2[0-3]):[0-5][0-9]$');

-- وام‌ها
-- period: monthly | bimonthly | quarterly | semiannual | yearly | weekly | biweekly
create table if not exists public.loans (
  user_id            uuid        not null default auth.uid() references auth.users(id) on delete cascade,
  id                 text        not null,
  name               text        not null check (char_length(name) between 1 and 160),
  total_amount       bigint      not null default 0 check (total_amount >= 0),
  installment_amount bigint      not null default 0 check (installment_amount >= 0),
  installments_count integer     not null default 0 check (installments_count between 0 and 1000),
  period             text        not null default 'monthly'
                                 check (period in ('monthly', 'bimonthly', 'quarterly', 'semiannual', 'yearly', 'weekly', 'biweekly')),
  start_date         text        not null default '',
  account_id         text        not null default '',
  note               text        not null default '',
  deleted            boolean     not null default false,
  updated_at         timestamptz not null default now(),
  primary key (user_id, id)
);

-- اقساط وام
create table if not exists public.loan_payments (
  user_id        uuid        not null default auth.uid() references auth.users(id) on delete cascade,
  id             text        not null,
  loan_id        text        not null,
  number         integer     not null default 1 check (number >= 1),
  due_date       text        not null default '',
  amount         bigint      not null default 0 check (amount >= 0),
  paid           boolean     not null default false,
  paid_date      text        not null default '',
  transaction_id text        not null default '',
  payments_json  text        not null default '[]',
  deleted        boolean     not null default false,
  updated_at     timestamptz not null default now(),
  primary key (user_id, id)
);
-- v25 — پرداخت خردخرد اقساط (اختیاری):
-- alter table public.loan_payments add column if not exists payments_json text not null default '[]';

-- طلب و بدهی
-- direction: receivable (طلب از فرد) | payable (بدهی به فرد)
create table if not exists public.debts (
  user_id     uuid        not null default auth.uid() references auth.users(id) on delete cascade,
  id          text        not null,
  person      text        not null check (char_length(person) between 1 and 160),
  amount      bigint      not null check (amount >= 0),
  direction   text        not null check (direction in ('receivable', 'payable')),
  due_date    text        not null default '',
  status      text        not null default 'open' check (status in ('open', 'settled')),
  note        text        not null default '',
  settled_at  text        not null default '',
  payments_json text      not null default '[]',
  deleted     boolean     not null default false,
  updated_at  timestamptz not null default now(),
  primary key (user_id, id)
);
-- v25 — تاریخ تسویه و تاریخچهٔ پرداخت‌های طلب/بدهی (اختیاری):
-- alter table public.debts add column if not exists settled_at text not null default '';
-- alter table public.debts add column if not exists payments_json text not null default '[]';

-- ----------------------------------------------------------------------------
-- ۳) ایندکس‌ها (کوئری‌های اپ روی user_id + تاریخ/حساب/وام)
-- ----------------------------------------------------------------------------
create index if not exists accounts_user_idx        on public.accounts (user_id, updated_at);
create index if not exists categories_user_idx      on public.categories (user_id, updated_at);
create index if not exists parties_user_idx         on public.parties (user_id, updated_at);
create index if not exists transactions_user_date_idx     on public.transactions (user_id, jdate desc);
create index if not exists transactions_user_account_idx  on public.transactions (user_id, account_id);
create index if not exists transactions_user_updated_idx  on public.transactions (user_id, updated_at);
create index if not exists transactions_user_sig_idx      on public.transactions (user_id, sig) where sig <> '';
create index if not exists loans_user_updated_idx    on public.loans (user_id, updated_at);
create index if not exists loan_payments_user_loan_idx   on public.loan_payments (user_id, loan_id);
create index if not exists loan_payments_user_updated_idx on public.loan_payments (user_id, updated_at);
create index if not exists debts_user_updated_idx    on public.debts (user_id, updated_at);
create index if not exists debts_user_status_idx     on public.debts (user_id, status, direction);

-- ----------------------------------------------------------------------------
-- ۴) تریگر updated_at برای هر ۷ جدول
-- ----------------------------------------------------------------------------
do $$
declare
  t text;
begin
  foreach t in array array['accounts', 'categories', 'parties', 'transactions',
                           'loans', 'loan_payments', 'debts']
  loop
    execute format('drop trigger if exists pa_touch_updated_at on public.%I', t);
    execute format('create trigger pa_touch_updated_at before insert or update on public.%I
                    for each row execute function public.pa_touch_updated_at()', t);
  end loop;
end
$$;

-- ----------------------------------------------------------------------------
-- ۵) امنیت: RLS سخت‌گیرانه + لغو کامل دسترسی anon + سیاست‌ها روی هر ۷ جدول
--    auth.uid() = user_id شرطِ هر چهار عمل select / insert / update / delete
-- ----------------------------------------------------------------------------
do $$
declare
  t text;
begin
  foreach t in array array['accounts', 'categories', 'parties', 'transactions',
                           'loans', 'loan_payments', 'debts']
  loop
    execute format('alter table public.%I enable row level security', t);
    execute format('alter table public.%I force row level security', t);

    -- هیچ نقشی جز authenticated نباید دسترسی جدولی داشته باشد
    execute format('revoke all on table public.%I from anon, public', t);
    execute format('grant select, insert, update, delete on table public.%I to authenticated', t);

    execute format('drop policy if exists %I on public.%I', t || '_select_own', t);
    execute format('drop policy if exists %I on public.%I', t || '_insert_own', t);
    execute format('drop policy if exists %I on public.%I', t || '_update_own', t);
    execute format('drop policy if exists %I on public.%I', t || '_delete_own', t);

    execute format(
      'create policy %I on public.%I for select to authenticated
       using ((select auth.uid()) is not null and (select auth.uid()) = user_id)',
      t || '_select_own', t);
    execute format(
      'create policy %I on public.%I for insert to authenticated
       with check ((select auth.uid()) is not null and (select auth.uid()) = user_id)',
      t || '_insert_own', t);
    execute format(
      'create policy %I on public.%I for update to authenticated
       using ((select auth.uid()) is not null and (select auth.uid()) = user_id)
       with check ((select auth.uid()) is not null and (select auth.uid()) = user_id)',
      t || '_update_own', t);
    execute format(
      'create policy %I on public.%I for delete to authenticated
       using ((select auth.uid()) is not null and (select auth.uid()) = user_id)',
      t || '_delete_own', t);
  end loop;
end
$$;

-- ----------------------------------------------------------------------------
-- ۶) تأیید نهایی (اختیاری): باید برای هر ۷ جدول rls_enabled = true باشد
-- ----------------------------------------------------------------------------
-- select c.relname, c.relrowsecurity as rls_enabled, c.relforcerowsecurity as rls_forced,
--        count(p.policyname) as policies
-- from pg_class c
-- join pg_namespace n on n.oid = c.relnamespace and n.nspname = 'public'
-- left join pg_policies p on p.schemaname = 'public' and p.tablename = c.relname
-- where c.relname in ('accounts','categories','parties','transactions','loans','loan_payments','debts')
-- group by 1,2,3 order by 1;
