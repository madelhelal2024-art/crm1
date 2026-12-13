-- Apply after foundation.sql and pilot.sql in an isolated development DB.
begin;
-- Clients cannot supply immutable metadata at insert time.
revoke insert on public.contacts,public.leads,public.deals,public.tasks from authenticated;
grant insert(tenant_id,owner_id,name,email,phone_e164,phone_original,company_name,source,notes,contact_consent) on public.contacts to authenticated;
grant insert(tenant_id,owner_id,title,contact_id,source,status,disqualification_reason) on public.leads to authenticated;
grant insert(tenant_id,owner_id,title,contact_id,stage,amount,currency,loss_reason) on public.deals to authenticated;
grant insert(tenant_id,owner_id,title,contact_id,deal_id,due_at,status,priority,origin_lead_id) on public.tasks to authenticated;
revoke update(closed_at) on public.deals from authenticated;
create function crm_private.set_closed_at() returns trigger language plpgsql security invoker set search_path='' as $$
begin
 if new.stage not in ('won','lost') then new.closed_at:=null;
 elsif tg_op='INSERT' then new.closed_at:=now();
 elsif old.stage is distinct from new.stage then new.closed_at:=now();
 else new.closed_at:=old.closed_at;
 end if;
 return new;
end $$;
revoke all on function crm_private.set_closed_at() from public,anon,authenticated;
create trigger closed_timestamp before insert or update on public.deals for each row execute function crm_private.set_closed_at();
create table public.deal_stage_history (
 id bigint generated always as identity primary key,
 tenant_id uuid not null, deal_id uuid not null, actor_id uuid not null,
 old_stage text, new_stage text not null, occurred_at timestamptz not null default now(),
 foreign key(tenant_id,deal_id) references public.deals(tenant_id,id)
);
create index deal_history_idx on public.deal_stage_history(tenant_id,deal_id,occurred_at desc);
alter table public.deal_stage_history enable row level security;
revoke all on public.deal_stage_history from public,anon,authenticated;
grant select on public.deal_stage_history to authenticated;
create policy stage_history_read on public.deal_stage_history for select to authenticated using(exists(select 1 from public.deals d where d.tenant_id=deal_stage_history.tenant_id and d.id=deal_stage_history.deal_id));
create function crm_private.log_stage() returns trigger language plpgsql security definer set search_path='' as $$
begin
 if auth.uid() is null then raise exception 'Authentication required'; end if;
 if tg_op='INSERT' then
 insert into public.deal_stage_history(tenant_id,deal_id,actor_id,old_stage,new_stage) values(new.tenant_id,new.id,auth.uid(),null,new.stage);
 elsif old.stage is distinct from new.stage then
 insert into public.deal_stage_history(tenant_id,deal_id,actor_id,old_stage,new_stage) values(new.tenant_id,new.id,auth.uid(),old.stage,new.stage);
 end if;
 return new;
end $$;
revoke all on function crm_private.log_stage() from public,anon,authenticated;
create trigger stage_history after insert or update on public.deals for each row execute function crm_private.log_stage();
-- Scope is entirely inherited from table RLS. No elevated read privileges.
-- UTC half-open interval; current-state counts are explicitly all-time.
create function public.crm_report(p_tenant uuid,p_from timestamptz,p_to timestamptz)
returns jsonb language plpgsql stable security invoker set search_path='' as $$
declare result jsonb;
begin
 if auth.uid() is null or not exists(select 1 from public.memberships where tenant_id=p_tenant and user_id=auth.uid() and active) then raise exception 'Workspace unavailable'; end if;
 if p_from is null or p_to is null or p_to<=p_from or p_to-p_from>interval '366 days' then raise exception 'Invalid date range'; end if;
 select jsonb_build_object(
 'new_contacts',(select count(*) from public.contacts where tenant_id=p_tenant and archived_at is null and created_at>=p_from and created_at<p_to),
 'new_leads',(select count(*) from public.leads where tenant_id=p_tenant and created_at>=p_from and created_at<p_to),
 'open_deals',(select count(*) from public.deals where tenant_id=p_tenant and stage not in ('won','lost')),
 'overdue_tasks',(select count(*) from public.tasks where tenant_id=p_tenant and status='open' and due_at<now()),
 'won',(select count(*) from public.deals where tenant_id=p_tenant and stage='won' and closed_at>=p_from and closed_at<p_to),
 'lost',(select count(*) from public.deals where tenant_id=p_tenant and stage='lost' and closed_at>=p_from and closed_at<p_to),
 'won_values',coalesce((select jsonb_agg(to_jsonb(q)) from (select currency,sum(amount) as amount,count(*) as count from public.deals where tenant_id=p_tenant and stage='won' and closed_at>=p_from and closed_at<p_to group by currency order by currency) q),'[]'::jsonb),
 'pipeline',coalesce((select jsonb_agg(to_jsonb(q)) from (select stage,count(*) as count from public.deals where tenant_id=p_tenant group by stage order by stage) q),'[]'::jsonb),
 'sources',coalesce((select jsonb_agg(to_jsonb(q)) from (select source,count(*) as count from public.leads where tenant_id=p_tenant and created_at>=p_from and created_at<p_to group by source order by count desc limit 50) q),'[]'::jsonb)
 ) into result;
 return result;
end $$;
revoke all on function public.crm_report(uuid,timestamptz,timestamptz) from public,anon;
grant execute on function public.crm_report(uuid,timestamptz,timestamptz) to authenticated;
commit;
