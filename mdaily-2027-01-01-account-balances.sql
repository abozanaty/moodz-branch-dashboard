-- Additive changes only: daily credits, categorized payments and atomic approved-payment posting.
begin;
alter table public.mdaily_accounts_daily
 add column cash_added numeric(14,2) check(cash_added>=0),
 add column instapay_added numeric(14,2) check(instapay_added>=0),
 add column visa_added numeric(14,2) check(visa_added>=0),
 add column talabat_added numeric(14,2) check(talabat_added>=0),
 add column payroll_added numeric(14,2) check(payroll_added>=0),
 add column cheques_added numeric(14,2) check(cheques_added>=0);
grant insert(cash_added,instapay_added,visa_added,talabat_added,payroll_added,cheques_added),
 update(cash_added,instapay_added,visa_added,talabat_added,payroll_added,cheques_added) on public.mdaily_accounts_daily to authenticated;

-- Reason is optional; retain all prior reasons and the existing non-null audit shape.
alter table public.mdaily_accounts_approvals
 drop constraint mdaily_accounts_approvals_reason_check,
 alter column reason set default '',
 add constraint mdaily_accounts_approvals_reason_check check(char_length(reason)<=2000),
 add column payment_account text not null default 'cash' check(payment_account in ('cash','cheques')),
 add column approved_payment_account text check(approved_payment_account in ('cash','cheques')),
 add column list_order bigint generated always as identity,
 add column reviewed_date date generated always as ((reviewed_at at time zone 'Africa/Cairo')::date) stored,
 add constraint mdaily_approved_account_status_check check(approved_payment_account is null or status='approved');
alter table public.mdaily_accounts_paid
 add column payment_account text not null default 'cash' check(payment_account in ('cash','cheques')),
 add column list_order bigint generated always as identity,
 add column source_approval_id uuid unique references public.mdaily_accounts_approvals(id);
grant insert(payment_account) on public.mdaily_accounts_approvals,public.mdaily_accounts_paid to authenticated;
grant update(approved_payment_account) on public.mdaily_accounts_approvals to authenticated;
create index mdaily_accounts_paid_account_date_idx on public.mdaily_accounts_paid(payment_account,payment_date);
create index mdaily_accounts_approval_reviewed_date_idx on public.mdaily_accounts_approvals(reviewed_date);

-- Existing approval stamping/RLS are preserved. Supply the requested debit account if the owner
-- approves using an older client that does not submit an approved account.
create schema mdaily_private;
revoke all on schema mdaily_private from public,anon,authenticated;
create function mdaily_private.approval_account_default() returns trigger language plpgsql
security invoker set search_path='' as $$
begin
 if old.status='pending' and new.status='approved' then
  new.approved_payment_account=coalesce(new.approved_payment_account,new.payment_account);
 end if;
 return new;
end;
$$;
revoke all on function mdaily_private.approval_account_default() from public,anon,authenticated;
create trigger mdaily_approval_set_account before update of status on public.mdaily_accounts_approvals
for each row execute function mdaily_private.approval_account_default();

-- The existing owner-only approval transition is the only privileged path to this posting.
-- A linked paid row is created in the same transaction, exactly once. No bank transfer occurs.
create function mdaily_private.post_approved_payment() returns trigger language plpgsql
security definer set search_path='' as $$
begin
 if old.status is distinct from 'pending' or new.status is distinct from 'approved' then return new; end if;
 if public.current_app_role() is distinct from 'admin' or auth.uid() is distinct from new.reviewed_by or new.reviewed_at is null then
  raise exception 'Owner approval required';
 end if;
 insert into public.mdaily_accounts_paid(account_id,payment_date,supplier,amount,note,payment_account,source_approval_id)
 values(new.account_id,(new.reviewed_at at time zone 'Africa/Cairo')::date,
        new.approved_supplier,new.approved_amount,
        left(concat_ws(' | ',nullif(new.reason,''),nullif(new.review_note,'')),2000),
        new.approved_payment_account,new.id);
 return new;
end;
$$;
revoke all on function mdaily_private.post_approved_payment() from public,anon,authenticated;
create trigger mdaily_post_approved_payment after update of status on public.mdaily_accounts_approvals
for each row when (old.status='pending' and new.status='approved')
execute function mdaily_private.post_approved_payment();

-- Invoker-security aggregate relies on existing row-level policies, and calculates amounts
-- with PostgreSQL numeric arithmetic, not paginated client rows.
create function public.mdaily_accounts_balances(p_date date)
returns table(account_key text,balance numeric,day_added numeric,day_paid numeric,initialized boolean,has_activity boolean)
language sql stable security invoker set search_path='' as $$
with credits as (
 select a.account_key,sum(a.amount) credit,sum(a.amount) filter(where d.report_date=p_date) today_credit
 from public.mdaily_accounts_daily d
 cross join lateral (values
  ('cash',d.cash_added),('instapay',d.instapay_added),('visa',d.visa_added),('talabat',d.talabat_added),
  ('payroll',d.payroll_added),('cheques',d.cheques_added)) a(account_key,amount)
 where d.report_date<=p_date group by a.account_key
), debits as (
 select p.payment_account account_key,sum(p.amount) debit,sum(p.amount) filter(where p.payment_date=p_date) today_debit
 from public.mdaily_accounts_paid p where p.payment_date<=p_date group by p.payment_account
), items as (
 select v.account_key,coalesce(c.credit,0)-coalesce(d.debit,0) balance,
        coalesce(c.today_credit,0) day_added,coalesce(d.today_debit,0) day_paid,
        c.credit is not null initialized,c.credit is not null or d.debit is not null has_activity
 from (values ('cash'),('instapay'),('visa'),('talabat'),('payroll'),('cheques')) v(account_key)
 left join credits c on c.account_key=v.account_key
 left join debits d on d.account_key=v.account_key
), totals as (
 select i.* from items i
 union all
 select 'cash_total',sum(i.balance),sum(i.day_added),sum(i.day_paid),bool_and(i.initialized),bool_or(i.has_activity)
 from items i where i.account_key in ('cash','instapay','visa','talabat')
 union all
 select 'total',sum(i.balance),sum(i.day_added),sum(i.day_paid),bool_and(i.initialized),bool_or(i.has_activity)
 from items i
)
select t.account_key,t.balance,t.day_added,t.day_paid,t.initialized,t.has_activity
from totals t
where (select public.current_app_role()) in ('admin','accounts')
  and p_date<=(now() at time zone 'Africa/Cairo')::date;
$$;
revoke all on function public.mdaily_accounts_balances(date) from public,anon,authenticated;
grant execute on function public.mdaily_accounts_balances(date) to authenticated;
commit;
