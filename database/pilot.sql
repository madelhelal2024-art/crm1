-- Apply only AFTER foundation.sql in an isolated development project.
-- Pending live verification. No billing or external messaging enabled.
begin;
alter table public.tenants add column sector text not null default 'general' check(sector in ('general','real_estate','b2b'));
alter table public.tenants add column status text not null default 'trial' check(status in ('trial','active','suspended'));
create schema if not exists crm_private;
revoke all on schema crm_private from public,anon,authenticated;
grant usage on schema crm_private to authenticated;
-- Explicitly authenticated self-service bootstrap: single tenant per user at this stage.
create function crm_private.bootstrap(p_name text,p_sector text) returns uuid
language plpgsql security definer set search_path='' as $$
declare u uuid:=auth.uid(); t uuid;
begin
 if u is null then raise exception 'Authentication required'; end if;
 perform pg_advisory_xact_lock(hashtextextended(u::text,0));
 if exists(select 1 from public.memberships where user_id=u) then raise exception 'Account already belongs to a workspace'; end if;
 insert into public.tenants(name,sector) values (trim(p_name),p_sector) returning id into t;
 insert into public.memberships(tenant_id,user_id,role) values(t,u,'owner');
 return t;
end $$;
revoke all on function crm_private.bootstrap(text,text) from public,anon,authenticated;
grant execute on function crm_private.bootstrap(text,text) to authenticated;
create function public.bootstrap_workspace(p_name text,p_sector text) returns uuid
language sql security invoker set search_path='' as $$ select crm_private.bootstrap(p_name,p_sector) $$;
revoke all on function public.bootstrap_workspace(text,text) from public,anon;
grant execute on function public.bootstrap_workspace(text,text) to authenticated;
-- RLS checks use the current membership row rather than mutable JWT metadata.
-- Until team tables exist, managers have own records only; viewers cannot write.
create function crm_private.can_access(t uuid,o uuid,writing boolean) returns boolean
language sql stable security invoker set search_path='' as $$
 select exists(select 1 from public.memberships m join public.tenants x on x.id=m.tenant_id
 where m.tenant_id=t and m.user_id=(select auth.uid()) and m.active
 and (not writing or x.status in ('trial','active'))
 and (m.role in ('owner','admin') or (m.user_id=o and (not writing or m.role in ('manager','agent')))))
$$;
revoke all on function crm_private.can_access(uuid,uuid,boolean) from public,anon;
grant execute on function crm_private.can_access(uuid,uuid,boolean) to authenticated;
do $$
declare tab text;
begin
 foreach tab in array array['contacts','leads','deals','tasks'] loop
  execute format('drop policy owner_admin_read on public.%I',tab);
  execute format('create policy crm_read on public.%I for select to authenticated using (crm_private.can_access(tenant_id,owner_id,false))',tab);
  execute format('create policy crm_insert on public.%I for insert to authenticated with check (crm_private.can_access(tenant_id,owner_id,true))',tab);
  execute format('create policy crm_update on public.%I for update to authenticated using (crm_private.can_access(tenant_id,owner_id,true)) with check (crm_private.can_access(tenant_id,owner_id,true))',tab);
  execute format('grant insert on public.%I to authenticated',tab);
  execute format('alter table public.%I add column version integer not null default 1 check(version>0)',tab);
  execute format('alter table public.%I add column updated_at timestamptz not null default now()',tab);
 end loop;
end $$;
alter table public.leads add column disqualification_reason text;
alter table public.leads add constraint lead_reason check(status<>'disqualified' or length(trim(coalesce(disqualification_reason,'')))>0);
alter table public.contacts add column phone_original text;
alter table public.contacts add column notes text;
alter table public.contacts add column contact_consent text not null default 'unknown' check(contact_consent in ('unknown','granted','withdrawn'));
alter table public.tasks add column priority text not null default 'normal' check(priority in ('low','normal','high'));
alter table public.tasks add column origin_lead_id uuid;
alter table public.tasks add foreign key(tenant_id,origin_lead_id) references public.leads(tenant_id,id);
create unique index task_origin_lead_unique on public.tasks(tenant_id,origin_lead_id) where origin_lead_id is not null;
grant update(name,email,phone_e164,phone_original,company_name,source,notes,contact_consent,archived_at) on public.contacts to authenticated;
grant update(title,contact_id,source,status,disqualification_reason) on public.leads to authenticated;
grant update(title,contact_id,stage,amount,currency,loss_reason,closed_at) on public.deals to authenticated;
grant update(title,contact_id,deal_id,due_at,status,priority) on public.tasks to authenticated;
create function crm_private.bump_version() returns trigger language plpgsql security invoker set search_path='' as $$
begin new.version:=old.version+1; new.updated_at:=now(); return new; end $$;
revoke all on function crm_private.bump_version() from public,anon,authenticated;
do $$ declare tab text; begin
 foreach tab in array array['contacts','leads','deals','tasks'] loop
 execute format('create trigger bump_version before update on public.%I for each row execute function crm_private.bump_version()',tab);
 end loop; end $$;
-- Internal follow-up: one task per manually created lead, in the same transaction.
create function crm_private.lead_followup() returns trigger language plpgsql security invoker set search_path='' as $$
begin
 insert into public.tasks(tenant_id,owner_id,contact_id,title,due_at,origin_lead_id)
 values(new.tenant_id,new.owner_id,new.contact_id,'Follow up: '||new.title,now()+interval '1 day',new.id)
 on conflict(tenant_id,origin_lead_id) where origin_lead_id is not null do nothing;
 return new;
end $$;
revoke all on function crm_private.lead_followup() from public,anon,authenticated;
create trigger lead_followup after insert on public.leads for each row execute function crm_private.lead_followup();
-- Cross-tenant relations use composite FKs; also reject references to same-tenant
-- records hidden by RLS, including through direct REST calls.
create function crm_private.check_related() returns trigger language plpgsql security invoker set search_path='' as $$
begin
 if new.contact_id is not null and not exists(select 1 from public.contacts c where c.tenant_id=new.tenant_id and c.id=new.contact_id and c.archived_at is null) then raise exception 'Contact unavailable'; end if;
 if tg_table_name='tasks' then
  if new.deal_id is not null and not exists(select 1 from public.deals d where d.tenant_id=new.tenant_id and d.id=new.deal_id) then raise exception 'Deal unavailable'; end if;
  if new.origin_lead_id is not null and not exists(select 1 from public.leads l where l.tenant_id=new.tenant_id and l.id=new.origin_lead_id) then raise exception 'Lead unavailable'; end if;
 end if;
 return new;
end $$;
revoke all on function crm_private.check_related() from public,anon,authenticated;
create trigger lead_related before insert or update on public.leads for each row execute function crm_private.check_related();
create trigger deal_related before insert or update on public.deals for each row execute function crm_private.check_related();
create trigger task_related before insert or update on public.tasks for each row execute function crm_private.check_related();
-- Immutable metadata-only audit events; never store message bodies or PII here.
create table public.crm_audit(id bigint generated always as identity primary key,tenant_id uuid not null references public.tenants(id),actor_id uuid,entity text not null,record_id uuid not null,action text not null,occurred_at timestamptz not null default now());
alter table public.crm_audit enable row level security;
revoke all on public.crm_audit from public,anon,authenticated;
grant select on public.crm_audit to authenticated;
create policy audit_read on public.crm_audit for select to authenticated using(exists(select 1 from public.memberships m where m.tenant_id=crm_audit.tenant_id and m.active and m.user_id=(select auth.uid()) and m.role in ('owner','admin')));
create function crm_private.audit_write() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if auth.uid() is null then raise exception 'Authentication required'; end if;
 insert into public.crm_audit(tenant_id,actor_id,entity,record_id,action) values(new.tenant_id,auth.uid(),tg_table_name,new.id,tg_op);
 return new;
end $$;
revoke all on function crm_private.audit_write() from public,anon,authenticated;
do $$ declare tab text; begin
 foreach tab in array array['contacts','leads','deals','tasks'] loop
 execute format('create trigger audit_write after insert or update on public.%I for each row execute function crm_private.audit_write()',tab);
 end loop; end $$;
commit;
