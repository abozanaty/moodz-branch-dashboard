-- Daily branch ratings for Call Center. No existing rows, columns or RLS policies are removed.
alter table public.mdaily_ops_inputs
  add column if not exists talabat_ratings jsonb not null default '{}'::jsonb;
alter table public.mdaily_ops_inputs
  add constraint mdaily_ops_inputs_talabat_ratings_check check (
    jsonb_typeof(talabat_ratings) = 'object'
    and (branch = 'CALL-CENTER' or talabat_ratings = '{}'::jsonb)
    and (talabat_ratings - array['BKLN PTS','BKLN KORBA','BKLN TOFFIE','BKLN PORTO','BKLN G','BKLN PARK','MOODZ 1','MOODZ G','MOODZ MD','MOODZ PORTO']) = '{}'::jsonb
    and not jsonb_path_exists(talabat_ratings,'$.* ? (@.type() != "number" || @ < 0 || @ > 5)')
  );
comment on column public.mdaily_ops_inputs.talabat_ratings is 'Talabat rating snapshots (0-5) by F&B branch, entered on the CALL-CENTER daily row. Missing keys indicate no reported rating.';
-- Replace only future effective call-center checklist versions; keep historical records.
insert into public.mdaily_ops_templates
 (branch,group_key,effective_from,title,weight,frequency,timing,controls,manager_guidance,critical,enabled)
select branch,group_key,date '2027-01-01',
 case when group_key='d08' then 'العروض على Talabat' else title end,
 weight,frequency,timing,
 case when group_key='d08' then array['مراجعة العروض المفعلة والمنتهية لكل فرع وظهورها الصحيح.']
 else array['تحليل التأخيرات والتعويضات والرفض والإلغاء حسب الفرع','مراجعة الأصناف وتقييمات Talabat','متابعة مشكلات التكامل.'] end,
 case when group_key='d08' then 'يسجل حالة العروض لكل فرع ويحدد مسؤول المتابعة.' else manager_guidance end,
 critical,enabled
from public.mdaily_ops_templates where branch='CALL-CENTER' and effective_from=date '2026-12-31' and group_key in ('d08','weekly')
on conflict(branch,group_key,effective_from) do nothing;
-- Branch fixed settings: owners and operations admins write; assigned staff read.
drop policy if exists "branch settings insert assigned" on public.branch_settings;
drop policy if exists "branch settings update assigned" on public.branch_settings;
drop policy if exists "mdaily_operational_role" on public.branch_settings;
create policy mdaily_owner_branch_settings_insert on public.branch_settings for insert to authenticated with check ((select public.current_app_role())='admin');
create policy mdaily_owner_branch_settings_update on public.branch_settings for update to authenticated using ((select public.current_app_role())='admin') with check ((select public.current_app_role())='admin');
create policy mdaily_owner_branch_settings_read on public.branch_settings for select to authenticated using ((select public.current_app_role())='admin');
