-- Additive migration for the M-Daily accounting workspace; no historical business rows are modified.
begin;
alter table public.profiles add constraint profiles_role_check_v2 check (role in ('admin','editor','viewer','cm','pa','accounts','admin_manager'));
alter table public.profiles drop constraint profiles_role_check;

-- Preserve the existing admin-only service-role entry point and extend its supported roles.
create or replace function public.mdaily_save_profile_access(p_user uuid, p_name text, p_role text, p_branches jsonb, p_actor uuid)
returns void language plpgsql set search_path to '' as $function$
begin
 if p_role not in ('admin','editor','viewer','cm','pa','accounts','admin_manager') or trim(p_name)='' then raise exception 'Invalid profile'; end if;
 if not exists(select 1 from public.profiles where id=p_actor and role='admin') then raise exception 'Admin required'; end if;
 if p_user=p_actor and p_role<>'admin' then raise exception 'Cannot remove own admin role'; end if;
 if p_role in ('admin','pa','accounts','admin_manager') and jsonb_array_length(p_branches)>0 then raise exception 'This role cannot have branch assignments'; end if;
 if exists(select 1 from jsonb_to_recordset(p_branches) as a(branch text,access_level text) where branch not in ('BKLN PTS','BKLN KORBA','BKLN TOFFIE','BKLN PORTO','BKLN G','BKLN PARK','MOODZ 1','MOODZ G','MOODZ MD','MOODZ PORTO','CALL-CENTER','NINO JEANS') or branch is null or access_level is null or access_level not in ('view','edit') or (p_role in ('viewer','cm') and access_level<>'view')) then raise exception 'Invalid branch access'; end if;
 insert into public.profiles(id,display_name,role) values(p_user,trim(p_name),p_role) on conflict(id) do update set display_name=excluded.display_name,role=excluded.role;
 -- Scoped only to the target user's assignments, never to historical operational data.
 delete from public.user_branch_access where user_id=p_user;
 insert into public.user_branch_access(user_id,branch,access_level,created_by) select p_user,a.branch,a.access_level,p_actor from jsonb_to_recordset(p_branches) as a(branch text,access_level text);
end; $function$;
revoke execute on function public.mdaily_save_profile_access(uuid,text,text,jsonb,uuid) from public, anon, authenticated;
grant execute on function public.mdaily_save_profile_access(uuid,text,text,jsonb,uuid) to service_role;

create table public.mdaily_accounts_daily (
 account_id uuid not null default auth.uid() references auth.users(id),
 report_date date not null,
 invoices_done boolean,
 journals_closed boolean,
 cash_matches boolean,
 purchase_orders_done boolean,
 note text not null default '' check(char_length(note)<=2000),
 updated_at timestamptz not null default now(),
 primary key(account_id,report_date)
);
create table public.mdaily_accounts_paid (
 id uuid primary key default gen_random_uuid(),
 account_id uuid not null default auth.uid() references auth.users(id),
 payment_date date not null,
 supplier text not null check(length(trim(supplier)) between 1 and 160),
 amount numeric(14,2) not null check(amount>0 and amount<1000000000000),
 note text not null default '' check(char_length(note)<=2000),
 created_at timestamptz not null default now()
);
create table public.mdaily_accounts_approvals (
 id uuid primary key default gen_random_uuid(),
 account_id uuid not null default auth.uid() references auth.users(id),
 request_date date not null,
 supplier text not null check(length(trim(supplier)) between 1 and 160),
 amount numeric(14,2) not null check(amount>0 and amount<1000000000000),
 reason text not null check(length(trim(reason)) between 1 and 2000),
 status text not null default 'pending' check(status in ('pending','approved','rejected')),
 approved_supplier text check(approved_supplier is null or length(trim(approved_supplier)) between 1 and 160),
 approved_amount numeric(14,2) check(approved_amount>0 and approved_amount<1000000000000),
 review_note text not null default '' check(char_length(review_note)<=2000),
 reviewed_by uuid references auth.users(id),
 reviewed_at timestamptz,
 created_at timestamptz not null default now(),
 check ((status='pending' and approved_supplier is null and approved_amount is null and reviewed_by is null and reviewed_at is null and review_note='')
     or (status='approved' and approved_supplier is not null and approved_amount is not null and reviewed_by is not null and reviewed_at is not null)
     or (status='rejected' and approved_supplier is null and approved_amount is null and reviewed_by is not null and reviewed_at is not null and length(trim(review_note))>0))
);
create index mdaily_accounts_daily_date_idx on public.mdaily_accounts_daily(report_date);
create index mdaily_accounts_paid_date_idx on public.mdaily_accounts_paid(payment_date);
create index mdaily_accounts_paid_account_idx on public.mdaily_accounts_paid(account_id);
create index mdaily_accounts_approvals_account_idx on public.mdaily_accounts_approvals(account_id);
create index mdaily_accounts_approvals_status_date_idx on public.mdaily_accounts_approvals(status,request_date);
create index mdaily_accounts_approvals_reviewed_by_idx on public.mdaily_accounts_approvals(reviewed_by);
create index mdaily_accounts_approvals_request_date_idx on public.mdaily_accounts_approvals(request_date);

create function public.mdaily_accounts_daily_touch() returns trigger language plpgsql set search_path to '' as $$
begin new.updated_at=now();return new;end;
$$;
revoke execute on function public.mdaily_accounts_daily_touch() from public,anon,authenticated;
create trigger mdaily_accounts_daily_touch before update on public.mdaily_accounts_daily for each row execute function public.mdaily_accounts_daily_touch();
create function public.mdaily_accounts_review_stamp() returns trigger language plpgsql set search_path to '' as $$
begin
 if (select public.current_app_role()) is distinct from 'admin' or old.status<>'pending' or new.status not in ('approved','rejected') then raise exception 'Admin approval of pending requests only';end if;
 new.reviewed_by=auth.uid();new.reviewed_at=now();
 return new;
end;
$$;
revoke execute on function public.mdaily_accounts_review_stamp() from public,anon,authenticated;
create trigger mdaily_accounts_review_stamp before update on public.mdaily_accounts_approvals for each row execute function public.mdaily_accounts_review_stamp();

alter table public.mdaily_accounts_daily enable row level security;
alter table public.mdaily_accounts_paid enable row level security;
alter table public.mdaily_accounts_approvals enable row level security;
revoke all on public.mdaily_accounts_daily,public.mdaily_accounts_paid,public.mdaily_accounts_approvals from public,anon,authenticated;
grant select on public.mdaily_accounts_daily,public.mdaily_accounts_paid,public.mdaily_accounts_approvals to authenticated;
grant insert(account_id,report_date,invoices_done,journals_closed,cash_matches,purchase_orders_done,note) on public.mdaily_accounts_daily to authenticated;
grant update(invoices_done,journals_closed,cash_matches,purchase_orders_done,note) on public.mdaily_accounts_daily to authenticated;
grant insert(account_id,payment_date,supplier,amount,note) on public.mdaily_accounts_paid to authenticated;
grant insert(account_id,request_date,supplier,amount,reason) on public.mdaily_accounts_approvals to authenticated;
grant update(status,approved_supplier,approved_amount,review_note) on public.mdaily_accounts_approvals to authenticated;

create policy accounts_daily_read on public.mdaily_accounts_daily for select to authenticated using ((select public.current_app_role())='admin' or ((select public.current_app_role())='accounts' and account_id=(select auth.uid())));
create policy accounts_daily_write on public.mdaily_accounts_daily for insert to authenticated with check ((select public.current_app_role())='accounts' and account_id=(select auth.uid()) and report_date<=(now() at time zone 'Africa/Cairo')::date);
create policy accounts_daily_edit on public.mdaily_accounts_daily for update to authenticated using ((select public.current_app_role())='accounts' and account_id=(select auth.uid())) with check ((select public.current_app_role())='accounts' and account_id=(select auth.uid()) and report_date<=(now() at time zone 'Africa/Cairo')::date);
create policy accounts_paid_read on public.mdaily_accounts_paid for select to authenticated using ((select public.current_app_role())='admin' or ((select public.current_app_role())='accounts' and account_id=(select auth.uid())));
create policy accounts_paid_write on public.mdaily_accounts_paid for insert to authenticated with check ((select public.current_app_role())='accounts' and account_id=(select auth.uid()) and payment_date<=(now() at time zone 'Africa/Cairo')::date);
create policy accounts_approval_read on public.mdaily_accounts_approvals for select to authenticated using ((select public.current_app_role())='admin' or ((select public.current_app_role())='accounts' and account_id=(select auth.uid())));
create policy accounts_approval_request on public.mdaily_accounts_approvals for insert to authenticated with check ((select public.current_app_role())='accounts' and account_id=(select auth.uid()) and status='pending' and request_date<=(now() at time zone 'Africa/Cairo')::date);
create policy accounts_approval_review on public.mdaily_accounts_approvals for update to authenticated using ((select public.current_app_role())='admin' and status='pending') with check ((select public.current_app_role())='admin' and status in ('approved','rejected') and reviewed_by=(select auth.uid()));



-- Branch management only; no financial reporting, user administration, deletion or score rules.
alter policy mdaily_operational_role on public.branch_checklist_checks using ((select public.current_app_role()) in ('admin','admin_manager','editor','viewer')) with check ((select public.current_app_role()) in ('admin','admin_manager','editor'));
create policy mdaily_admin_manager_read on public.branch_checklist_checks for select to authenticated using (((select public.current_app_role())='admin_manager'));
alter policy mdaily_operational_role on public.branch_checklist_items using ((select public.current_app_role()) in ('admin','admin_manager','editor','viewer')) with check ((select public.current_app_role()) in ('admin','admin_manager','editor'));
create policy mdaily_admin_manager_read on public.branch_checklist_items for select to authenticated using (((select public.current_app_role())='admin_manager'));
alter policy mdaily_operational_role on public.branch_daily_revenue using ((select public.current_app_role()) in ('admin','admin_manager','editor','viewer')) with check ((select public.current_app_role()) in ('admin','admin_manager','editor'));
create policy mdaily_admin_manager_read on public.branch_daily_revenue for select to authenticated using (((select public.current_app_role())='admin_manager'));
create policy mdaily_admin_manager_insert on public.branch_daily_revenue for insert to authenticated with check (((select public.current_app_role())='admin_manager'));
create policy mdaily_admin_manager_update on public.branch_daily_revenue for update to authenticated using (((select public.current_app_role())='admin_manager')) with check (((select public.current_app_role())='admin_manager'));
alter policy mdaily_operational_role on public.branch_daily_targets using ((select public.current_app_role()) in ('admin','admin_manager','editor','viewer')) with check ((select public.current_app_role()) in ('admin','admin_manager','editor'));
create policy mdaily_admin_manager_read on public.branch_daily_targets for select to authenticated using (((select public.current_app_role())='admin_manager'));
create policy mdaily_admin_manager_insert on public.branch_daily_targets for insert to authenticated with check (((select public.current_app_role())='admin_manager'));
create policy mdaily_admin_manager_update on public.branch_daily_targets for update to authenticated using (((select public.current_app_role())='admin_manager')) with check (((select public.current_app_role())='admin_manager'));
alter policy mdaily_operational_role on public.branch_google_review_counts using ((select public.current_app_role()) in ('admin','admin_manager','editor','viewer')) with check ((select public.current_app_role()) in ('admin','admin_manager','editor'));
create policy mdaily_admin_manager_read on public.branch_google_review_counts for select to authenticated using (((select public.current_app_role())='admin_manager'));
create policy mdaily_admin_manager_insert on public.branch_google_review_counts for insert to authenticated with check (((select public.current_app_role())='admin_manager'));
create policy mdaily_admin_manager_update on public.branch_google_review_counts for update to authenticated using (((select public.current_app_role())='admin_manager')) with check (((select public.current_app_role())='admin_manager'));
alter policy mdaily_operational_role on public.branch_google_review_targets using ((select public.current_app_role()) in ('admin','admin_manager','editor','viewer')) with check ((select public.current_app_role()) in ('admin','admin_manager','editor'));
create policy mdaily_admin_manager_read on public.branch_google_review_targets for select to authenticated using (((select public.current_app_role())='admin_manager'));
create policy mdaily_admin_manager_insert on public.branch_google_review_targets for insert to authenticated with check (((select public.current_app_role())='admin_manager'));
create policy mdaily_admin_manager_update on public.branch_google_review_targets for update to authenticated using (((select public.current_app_role())='admin_manager')) with check (((select public.current_app_role())='admin_manager'));
alter policy mdaily_operational_role on public.branch_monthly_targets using ((select public.current_app_role()) in ('admin','admin_manager','editor','viewer')) with check ((select public.current_app_role()) in ('admin','admin_manager','editor'));
create policy mdaily_admin_manager_read on public.branch_monthly_targets for select to authenticated using (((select public.current_app_role())='admin_manager'));
create policy mdaily_admin_manager_insert on public.branch_monthly_targets for insert to authenticated with check (((select public.current_app_role())='admin_manager'));
create policy mdaily_admin_manager_update on public.branch_monthly_targets for update to authenticated using (((select public.current_app_role())='admin_manager')) with check (((select public.current_app_role())='admin_manager'));
alter policy mdaily_operational_role on public.branch_opening_time_history using ((select public.current_app_role()) in ('admin','admin_manager','editor','viewer')) with check ((select public.current_app_role()) in ('admin','admin_manager','editor'));
create policy mdaily_admin_manager_read on public.branch_opening_time_history for select to authenticated using (((select public.current_app_role())='admin_manager'));
create policy mdaily_admin_manager_insert on public.branch_opening_time_history for insert to authenticated with check (((select public.current_app_role())='admin_manager'));
create policy mdaily_admin_manager_update on public.branch_opening_time_history for update to authenticated using (((select public.current_app_role())='admin_manager')) with check (((select public.current_app_role())='admin_manager'));
alter policy mdaily_operational_role on public.branch_quarter_plan using ((select public.current_app_role()) in ('admin','admin_manager','editor','viewer')) with check ((select public.current_app_role()) in ('admin','admin_manager','editor'));
create policy mdaily_admin_manager_read on public.branch_quarter_plan for select to authenticated using (((select public.current_app_role())='admin_manager'));
create policy mdaily_admin_manager_insert on public.branch_quarter_plan for insert to authenticated with check (((select public.current_app_role())='admin_manager'));
create policy mdaily_admin_manager_update on public.branch_quarter_plan for update to authenticated using (((select public.current_app_role())='admin_manager')) with check (((select public.current_app_role())='admin_manager'));
alter policy mdaily_operational_role on public.branch_records using ((select public.current_app_role()) in ('admin','admin_manager','editor','viewer')) with check ((select public.current_app_role()) in ('admin','admin_manager','editor'));
create policy mdaily_admin_manager_read on public.branch_records for select to authenticated using (((select public.current_app_role())='admin_manager'));
create policy mdaily_admin_manager_insert on public.branch_records for insert to authenticated with check (((select public.current_app_role())='admin_manager'));
create policy mdaily_admin_manager_update on public.branch_records for update to authenticated using (((select public.current_app_role())='admin_manager')) with check (((select public.current_app_role())='admin_manager'));
alter policy mdaily_operational_role on public.branch_settings using ((select public.current_app_role()) in ('admin','admin_manager','editor','viewer')) with check ((select public.current_app_role()) in ('admin','admin_manager','editor'));
create policy mdaily_admin_manager_read on public.branch_settings for select to authenticated using (((select public.current_app_role())='admin_manager'));
create policy mdaily_admin_manager_insert on public.branch_settings for insert to authenticated with check (((select public.current_app_role())='admin_manager'));
create policy mdaily_admin_manager_update on public.branch_settings for update to authenticated using (((select public.current_app_role())='admin_manager')) with check (((select public.current_app_role())='admin_manager'));
create policy mdaily_admin_manager_no_delete on public.branch_checklist_checks as restrictive for delete to authenticated using ((select public.current_app_role()) is distinct from 'admin_manager');
create policy mdaily_admin_manager_no_delete on public.branch_checklist_items as restrictive for delete to authenticated using ((select public.current_app_role()) is distinct from 'admin_manager');
create policy mdaily_admin_manager_no_delete on public.branch_daily_revenue as restrictive for delete to authenticated using ((select public.current_app_role()) is distinct from 'admin_manager');
create policy mdaily_admin_manager_no_delete on public.branch_daily_targets as restrictive for delete to authenticated using ((select public.current_app_role()) is distinct from 'admin_manager');
create policy mdaily_admin_manager_no_delete on public.branch_google_review_counts as restrictive for delete to authenticated using ((select public.current_app_role()) is distinct from 'admin_manager');
create policy mdaily_admin_manager_no_delete on public.branch_google_review_targets as restrictive for delete to authenticated using ((select public.current_app_role()) is distinct from 'admin_manager');
create policy mdaily_admin_manager_no_delete on public.branch_monthly_targets as restrictive for delete to authenticated using ((select public.current_app_role()) is distinct from 'admin_manager');
create policy mdaily_admin_manager_no_delete on public.branch_opening_time_history as restrictive for delete to authenticated using ((select public.current_app_role()) is distinct from 'admin_manager');
create policy mdaily_admin_manager_no_delete on public.branch_quarter_plan as restrictive for delete to authenticated using ((select public.current_app_role()) is distinct from 'admin_manager');
create policy mdaily_admin_manager_no_delete on public.branch_records as restrictive for delete to authenticated using ((select public.current_app_role()) is distinct from 'admin_manager');
create policy mdaily_admin_manager_no_delete on public.branch_settings as restrictive for delete to authenticated using ((select public.current_app_role()) is distinct from 'admin_manager');
create policy mdaily_admin_manager_no_delete on public.branch_dashboard_settings as restrictive for delete to authenticated using ((select public.current_app_role()) is distinct from 'admin_manager');
create policy mdaily_branch_settings_role on public.branch_dashboard_settings as restrictive for select to authenticated using ((select public.current_app_role()) in ('admin','admin_manager','editor','viewer'));
create policy mdaily_admin_manager_read on public.mdaily_ops_branch_status for select to authenticated using (((select public.current_app_role())='admin_manager'));
create policy mdaily_admin_manager_read on public.mdaily_ops_templates for select to authenticated using (((select public.current_app_role())='admin_manager'));
create policy mdaily_admin_manager_read on public.mdaily_ops_checks for select to authenticated using (((select public.current_app_role())='admin_manager'));
create policy mdaily_admin_manager_read on public.mdaily_ops_inputs for select to authenticated using (((select public.current_app_role())='admin_manager'));
create policy mdaily_admin_manager_read on public.mdaily_ops_resolutions for select to authenticated using (((select public.current_app_role())='admin_manager'));
commit;
