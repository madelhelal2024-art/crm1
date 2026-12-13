-- PRD AUTH-01 and CRM-01..04, draft only. DO NOT apply to production.
-- No automatic onboarding or privileged public RPC. Trusted server must create
-- tenants/memberships transactionally after verifying user and entitlements.
begin;
create table public.tenants (
 id uuid primary key default gen_random_uuid(), name text not null check(length(trim(name)) between 1 and 160),
 locale text not null default 'ar' check(locale in ('ar','en')), currency text not null default 'EGP' check(currency ~ '^[A-Z]{3}$'),
 timezone text not null default 'Africa/Cairo', created_at timestamptz not null default now()
);
create table public.memberships (
 tenant_id uuid not null references public.tenants(id), user_id uuid not null references auth.users(id),
 role text not null check(role in ('owner','admin','manager','agent','viewer')),
 active boolean not null default true, primary key(tenant_id,user_id)
);
create table public.contacts (
 tenant_id uuid not null references public.tenants(id), id uuid not null default gen_random_uuid(),
 owner_id uuid not null, name text not null check(length(trim(name)) between 1 and 160),
 email text, phone_e164 text check(phone_e164 is null or phone_e164 ~ '^\+[1-9][0-9]{6,14}$'),
 company_name text, source text not null default 'Unknown', archived_at timestamptz,
 created_at timestamptz not null default now(), primary key(tenant_id,id),
 foreign key(tenant_id,owner_id) references public.memberships(tenant_id,user_id)
);
create unique index contacts_phone_unique on public.contacts(tenant_id,phone_e164) where phone_e164 is not null and archived_at is null;
create table public.leads (
 tenant_id uuid not null references public.tenants(id), id uuid not null default gen_random_uuid(),
 owner_id uuid not null, contact_id uuid, title text not null, source text not null default 'Unknown',
 status text not null default 'new' check(status in ('new','working','qualified','disqualified','converted')),
 created_at timestamptz not null default now(), primary key(tenant_id,id),
 foreign key(tenant_id,owner_id) references public.memberships(tenant_id,user_id),
 foreign key(tenant_id,contact_id) references public.contacts(tenant_id,id)
);
create table public.deals (
 tenant_id uuid not null references public.tenants(id), id uuid not null default gen_random_uuid(),
 owner_id uuid not null, contact_id uuid not null, title text not null,
 stage text not null default 'new' check(stage in ('new','qualified','negotiation','won','lost')),
 amount numeric(16,2) not null default 0 check(amount>=0), currency text not null default 'EGP' check(currency ~ '^[A-Z]{3}$'),
 loss_reason text, closed_at timestamptz, created_at timestamptz not null default now(), primary key(tenant_id,id),
 foreign key(tenant_id,owner_id) references public.memberships(tenant_id,user_id),
 foreign key(tenant_id,contact_id) references public.contacts(tenant_id,id),
 check(stage<>'lost' or length(trim(coalesce(loss_reason,'')))>0),
 check((stage in ('won','lost'))=(closed_at is not null))
);
create table public.tasks (
 tenant_id uuid not null references public.tenants(id), id uuid not null default gen_random_uuid(),
 owner_id uuid not null, contact_id uuid, deal_id uuid, title text not null, due_at timestamptz not null,
 status text not null default 'open' check(status in ('open','done')),
 created_at timestamptz not null default now(), primary key(tenant_id,id),
 foreign key(tenant_id,owner_id) references public.memberships(tenant_id,user_id),
 foreign key(tenant_id,contact_id) references public.contacts(tenant_id,id),
 foreign key(tenant_id,deal_id) references public.deals(tenant_id,id)
);
create index memberships_user on public.memberships(user_id,active,tenant_id);
create index contacts_owner on public.contacts(tenant_id,owner_id);
create index leads_owner on public.leads(tenant_id,owner_id,status);
create index deals_owner on public.deals(tenant_id,owner_id,stage);
create index tasks_due on public.tasks(tenant_id,owner_id,due_at);
alter table public.tenants enable row level security;
alter table public.memberships enable row level security;
revoke all on public.tenants,public.memberships from anon,authenticated;
grant select on public.tenants,public.memberships to authenticated;
create policy own_membership on public.memberships for select to authenticated using(user_id=(select auth.uid()) and active);
create policy tenant_read on public.tenants for select to authenticated using(exists(select 1 from public.memberships m where m.tenant_id=tenants.id and m.user_id=(select auth.uid()) and m.active));
-- Conservative staging policy: owner/admin only for all CRM access, no direct
-- agent/manager access until assignment, team visibility and FK visibility tests
-- are implemented. No client mutation permissions at this foundation stage.
do $$
declare tab text;
begin
 foreach tab in array array['contacts','leads','deals','tasks'] loop
  execute format('alter table public.%I enable row level security',tab);
  execute format('revoke all on public.%I from anon,authenticated',tab);
  execute format('grant select on public.%I to authenticated',tab);
  execute format('create policy owner_admin_read on public.%I for select to authenticated using (exists (select 1 from public.memberships m where m.tenant_id=%I.tenant_id and m.user_id=(select auth.uid()) and m.active and m.role in (''owner'',''admin'')))',tab,tab);
 end loop;
end $$;
commit;
