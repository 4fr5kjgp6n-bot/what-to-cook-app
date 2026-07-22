begin;

create extension if not exists pgcrypto with schema extensions;
create schema if not exists retail_internal;
revoke all on schema retail_internal from public, anon, authenticated;

create or replace function app_private.is_retail_price_admin()
returns boolean
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_is_admin boolean := false;
begin
  if v_uid is null then
    return false;
  end if;

  if coalesce((select auth.jwt()) -> 'app_metadata' ->> 'role', '')
       in ('admin', 'retail_price_reviewer') then
    return true;
  end if;

  if to_regclass('app_private.admin_users') is not null then
    execute
      'select exists (select 1 from app_private.admin_users where user_id = $1 and active)'
      into v_is_admin
      using v_uid;
  end if;

  return v_is_admin;
end;
$$;
revoke all on function app_private.is_retail_price_admin() from public, anon, authenticated;
grant usage on schema app_private to authenticated;
grant execute on function app_private.is_retail_price_admin() to authenticated, service_role;

create table retail_internal.scrape_batches (
  id uuid primary key default gen_random_uuid(),
  batch_key text not null,
  retailer_code text not null,
  country_code text not null,
  started_at timestamptz not null,
  completed_at timestamptz,
  status text not null check (status in (
    'running', 'completed', 'partial', 'failed', 'blocked', 'cancelled'
  )),
  target_urls jsonb not null default '[]'::jsonb,
  pages_requested integer not null default 0 check (pages_requested >= 0),
  pages_succeeded integer not null default 0 check (pages_succeeded >= 0),
  pages_failed integer not null default 0 check (pages_failed >= 0),
  products_found integer not null default 0 check (products_found >= 0),
  parser_version text not null,
  error_summary jsonb not null default '[]'::jsonb,
  created_at timestamptz not null default now(),
  unique (retailer_code, country_code, batch_key),
  check (pages_succeeded + pages_failed <= pages_requested)
);

create table retail_internal.raw_retailer_products (
  id uuid primary key default gen_random_uuid(),
  scrape_batch_id uuid not null references retail_internal.scrape_batches(id) on delete restrict,
  retailer_code text not null,
  source_url text not null check (source_url ~ '^https://www\\.lidl\\.ie/'),
  source_category text,
  external_product_id text,
  product_name_raw text not null,
  brand_raw text,
  package_text_raw text,
  price_text_raw text,
  unit_price_text_raw text,
  promotion_text_raw text,
  validity_text_raw text,
  raw_payload jsonb not null,
  content_hash text not null check (content_hash ~ '^[0-9a-f]{64}$'),
  observed_at timestamptz not null,
  parse_status text not null check (parse_status in ('parsed', 'needs_review', 'failed')),
  created_at timestamptz not null default now(),
  unique (scrape_batch_id, source_url, content_hash)
);

create table retail_internal.scrape_errors (
  id uuid primary key default gen_random_uuid(),
  scrape_batch_id uuid not null references retail_internal.scrape_batches(id) on delete cascade,
  source_url text not null,
  http_status integer,
  error_type text not null,
  error_message text not null,
  attempt_count integer not null check (attempt_count > 0),
  created_at timestamptz not null default now(),
  unique (scrape_batch_id, source_url, error_type, attempt_count)
);

create index raw_retailer_products_batch_idx
  on retail_internal.raw_retailer_products (scrape_batch_id, created_at);
create index raw_retailer_products_external_idx
  on retail_internal.raw_retailer_products (retailer_code, external_product_id);
create index scrape_errors_batch_idx
  on retail_internal.scrape_errors (scrape_batch_id, created_at);

alter table retail_internal.scrape_batches enable row level security;
alter table retail_internal.raw_retailer_products enable row level security;
alter table retail_internal.scrape_errors enable row level security;
revoke all on all tables in schema retail_internal from public, anon, authenticated;
revoke all on all sequences in schema retail_internal from public, anon, authenticated;
grant usage on schema retail_internal to service_role;
grant all on all tables in schema retail_internal to service_role;
grant all on all sequences in schema retail_internal to service_role;

create table public.retailers (
  id uuid primary key default gen_random_uuid(),
  code text not null unique,
  name text not null,
  country_code text not null check (country_code ~ '^[A-Z]{2}$'),
  website_url text not null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.retailer_locations (
  id uuid primary key default gen_random_uuid(),
  retailer_id uuid not null references public.retailers(id) on delete restrict,
  external_location_id text,
  country_code text not null check (country_code ~ '^[A-Z]{2}$'),
  city text,
  name text not null,
  address text,
  postal_code text,
  location_type text not null default 'national_reference'
    check (location_type in ('national_reference', 'store', 'region')),
  is_national_reference boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique nulls not distinct (retailer_id, external_location_id),
  check (not is_national_reference or (
    location_type = 'national_reference' and city is null and address is null and postal_code is null
  ))
);
create unique index retailer_locations_one_national_idx
  on public.retailer_locations (retailer_id, country_code)
  where is_national_reference;

create table public.retailer_products (
  id uuid primary key default gen_random_uuid(),
  retailer_id uuid not null references public.retailers(id) on delete restrict,
  external_product_id text not null,
  product_name text not null,
  product_name_normalized text not null,
  brand text,
  category text,
  package_quantity numeric check (package_quantity is null or package_quantity > 0),
  package_unit text check (package_unit is null or package_unit in ('g', 'kg', 'ml', 'l', 'each', 'pack')),
  package_count integer check (package_count is null or package_count > 0),
  package_text text,
  source_url text not null check (source_url ~ '^https://www\\.lidl\\.ie/'),
  first_seen_at timestamptz not null,
  last_seen_at timestamptz not null,
  is_active boolean not null default true,
  needs_review boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (retailer_id, external_product_id),
  check (last_seen_at >= first_seen_at)
);

create table public.product_ingredient_matches (
  id uuid primary key default gen_random_uuid(),
  retailer_product_id uuid not null references public.retailer_products(id) on delete cascade,
  ingredient_id uuid references public.ingredients(id) on delete restrict,
  match_type text not null check (match_type in ('exact', 'specific_to_parent', 'possible', 'manual')),
  confidence numeric(4,3) check (confidence is null or (confidence >= 0 and confidence <= 1)),
  match_status text not null check (match_status in (
    'suggested', 'approved', 'rejected', 'unmatched', 'needs_review'
  )),
  match_reason text not null,
  reviewed_by uuid references auth.users(id) on delete set null,
  reviewed_at timestamptz,
  review_notes text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique nulls not distinct (retailer_product_id, ingredient_id),
  check ((match_status = 'unmatched' and ingredient_id is null) or match_status <> 'unmatched'),
  check ((match_status in ('approved', 'rejected', 'unmatched')) = (reviewed_at is not null))
);

create table public.retail_price_candidates (
  id uuid primary key default gen_random_uuid(),
  raw_retailer_product_id uuid not null
    references retail_internal.raw_retailer_products(id) on delete restrict,
  retailer_product_id uuid not null references public.retailer_products(id) on delete cascade,
  retailer_location_id uuid not null references public.retailer_locations(id) on delete restrict,
  scrape_batch_id uuid not null references retail_internal.scrape_batches(id) on delete restrict,
  product_name_raw text not null,
  currency text not null default 'EUR' check (currency = 'EUR'),
  regular_price numeric check (regular_price is null or regular_price > 0),
  sale_price numeric check (sale_price is null or sale_price > 0),
  effective_price numeric not null check (effective_price > 0),
  price_basis text not null check (price_basis in ('package', 'each', 'kg', 'l', 'multi_buy')),
  package_quantity numeric check (package_quantity is null or package_quantity > 0),
  package_unit text check (package_unit is null or package_unit in ('g', 'kg', 'ml', 'l', 'each', 'pack')),
  package_count integer check (package_count is null or package_count > 0),
  unit_price numeric check (unit_price is null or unit_price > 0),
  unit_price_unit text check (unit_price_unit is null or unit_price_unit in ('kg', 'l', 'each')),
  promotion_type text check (promotion_type is null or promotion_type in ('sale', 'multi_buy', 'percentage', 'lidl_plus')),
  promotion_text text,
  is_lidl_plus boolean not null default false,
  promotion_start_at timestamptz,
  promotion_end_at timestamptz,
  observed_at timestamptz not null,
  valid_until timestamptz,
  source_url text not null check (source_url ~ '^https://www\\.lidl\\.ie/'),
  parse_flags text[] not null default '{}',
  review_status text not null default 'needs_review'
    check (review_status in ('needs_review', 'approved', 'rejected')),
  reviewed_by uuid references auth.users(id) on delete set null,
  reviewed_at timestamptz,
  review_notes text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (sale_price is null or regular_price is null or sale_price <= regular_price),
  check (promotion_end_at is null or promotion_start_at is null or promotion_end_at >= promotion_start_at),
  check (valid_until is null or valid_until >= observed_at),
  check ((review_status = 'needs_review') = (reviewed_at is null)),
  unique (raw_retailer_product_id, is_lidl_plus)
);

create table public.ingredient_price_observations (
  id uuid primary key default gen_random_uuid(),
  ingredient_id uuid not null references public.ingredients(id) on delete restrict,
  retailer_product_id uuid not null references public.retailer_products(id) on delete restrict,
  retailer_location_id uuid not null references public.retailer_locations(id) on delete restrict,
  scrape_batch_id uuid not null references retail_internal.scrape_batches(id) on delete restrict,
  candidate_id uuid not null references public.retail_price_candidates(id) on delete restrict,
  source_observation_hash text not null unique check (source_observation_hash ~ '^[0-9a-f]{64}$'),
  currency text not null check (currency = 'EUR'),
  regular_price numeric check (regular_price is null or regular_price > 0),
  sale_price numeric check (sale_price is null or sale_price > 0),
  effective_price numeric not null check (effective_price > 0),
  price_basis text not null check (price_basis in ('package', 'each', 'kg', 'l', 'multi_buy')),
  package_quantity numeric not null check (package_quantity > 0),
  package_unit text not null check (package_unit in ('g', 'kg', 'ml', 'l', 'each', 'pack')),
  unit_price numeric check (unit_price is null or unit_price > 0),
  unit_price_unit text check (unit_price_unit is null or unit_price_unit in ('kg', 'l', 'each')),
  promotion_type text check (promotion_type is null or promotion_type in ('sale', 'multi_buy', 'percentage', 'lidl_plus')),
  is_lidl_plus boolean not null default false,
  promotion_start_at timestamptz,
  promotion_end_at timestamptz,
  observed_at timestamptz not null,
  valid_until timestamptz,
  source_url text not null check (source_url ~ '^https://www\\.lidl\\.ie/'),
  quality_status text not null check (quality_status in ('approved', 'needs_review', 'rejected', 'expired')),
  created_at timestamptz not null default now(),
  check (sale_price is null or regular_price is null or sale_price <= regular_price),
  check (promotion_end_at is null or promotion_start_at is null or promotion_end_at >= promotion_start_at),
  check (valid_until is null or valid_until >= observed_at)
);

create table public.price_review_audit_logs (
  id uuid primary key default gen_random_uuid(),
  candidate_id uuid references public.retail_price_candidates(id) on delete set null,
  retailer_product_id uuid references public.retailer_products(id) on delete set null,
  admin_user_id uuid references auth.users(id) on delete set null,
  action text not null check (action in (
    'approve', 'reject', 'mark_unmatched', 'edit_candidate', 'accept_suggestion'
  )),
  before_data jsonb,
  after_data jsonb,
  notes text,
  created_at timestamptz not null default now()
);

create index retailer_products_review_idx
  on public.retailer_products (needs_review, last_seen_at desc);
create index product_ingredient_matches_status_idx
  on public.product_ingredient_matches (match_status, retailer_product_id);
create index retail_price_candidates_review_idx
  on public.retail_price_candidates (review_status, observed_at desc);
create index ingredient_price_observations_current_idx
  on public.ingredient_price_observations (
    ingredient_id, retailer_location_id, is_lidl_plus, observed_at desc
  ) where quality_status = 'approved';
create index ingredient_price_observations_product_idx
  on public.ingredient_price_observations (retailer_product_id, observed_at desc);
create index price_review_audit_logs_candidate_idx
  on public.price_review_audit_logs (candidate_id, created_at desc);

create trigger retailers_set_updated_at before update on public.retailers
for each row execute function app_private.set_updated_at();
create trigger retailer_locations_set_updated_at before update on public.retailer_locations
for each row execute function app_private.set_updated_at();
create trigger retailer_products_set_updated_at before update on public.retailer_products
for each row execute function app_private.set_updated_at();
create trigger product_ingredient_matches_set_updated_at before update on public.product_ingredient_matches
for each row execute function app_private.set_updated_at();
create trigger retail_price_candidates_set_updated_at before update on public.retail_price_candidates
for each row execute function app_private.set_updated_at();

insert into public.retailers (code, name, country_code, website_url)
values ('lidl_ie', 'Lidl Ireland', 'IE', 'https://www.lidl.ie/')
on conflict (code) do update set
  name = excluded.name,
  country_code = excluded.country_code,
  website_url = excluded.website_url,
  updated_at = now();

insert into public.retailer_locations (
  retailer_id, country_code, name, location_type, is_national_reference
)
select id, 'IE', 'Lidl Ireland National Reference', 'national_reference', true
from public.retailers where code = 'lidl_ie'
on conflict (retailer_id, country_code) where is_national_reference
do update set name = excluded.name, updated_at = now();

comment on table public.ingredient_prices is
  'Legacy empty price interface retained for compatibility. New clients must read public.current_ingredient_prices.';

do $$
declare
  v_table text;
begin
  foreach v_table in array array[
    'retailers', 'retailer_locations', 'retailer_products',
    'product_ingredient_matches', 'retail_price_candidates',
    'ingredient_price_observations', 'price_review_audit_logs'
  ] loop
    execute format('alter table public.%I enable row level security', v_table);
    execute format('revoke all on table public.%I from public, anon, authenticated', v_table);
  end loop;
end;
$$;

grant select on public.retailers, public.retailer_locations,
  public.retailer_products, public.ingredient_price_observations
  to anon, authenticated;
grant select on public.product_ingredient_matches,
  public.retail_price_candidates, public.price_review_audit_logs
  to authenticated;
grant insert, update on public.retailers, public.retailer_locations,
  public.retailer_products, public.product_ingredient_matches,
  public.retail_price_candidates, public.ingredient_price_observations
  to authenticated;
grant insert on public.price_review_audit_logs to authenticated;
grant select, insert, update, delete on public.retailers,
  public.retailer_locations, public.retailer_products,
  public.product_ingredient_matches, public.retail_price_candidates,
  public.ingredient_price_observations, public.price_review_audit_logs
  to service_role;

create policy retailers_anon_approved_read on public.retailers
for select to anon using (exists (
  select 1 from public.ingredient_price_observations o
  join public.retailer_products p on p.id = o.retailer_product_id
  where p.retailer_id = retailers.id and o.quality_status = 'approved'
));
create policy retailers_authenticated_read on public.retailers
for select to authenticated using (
  (select app_private.is_retail_price_admin()) or exists (
    select 1 from public.ingredient_price_observations o
    join public.retailer_products p on p.id = o.retailer_product_id
    where p.retailer_id = retailers.id and o.quality_status = 'approved'
  )
);
create policy retailers_admin_insert on public.retailers
for insert to authenticated with check ((select app_private.is_retail_price_admin()));
create policy retailers_admin_update on public.retailers
for update to authenticated using ((select app_private.is_retail_price_admin()))
with check ((select app_private.is_retail_price_admin()));

create policy retailer_locations_anon_approved_read on public.retailer_locations
for select to anon using (exists (
  select 1 from public.ingredient_price_observations o
  where o.retailer_location_id = retailer_locations.id and o.quality_status = 'approved'
));
create policy retailer_locations_authenticated_read on public.retailer_locations
for select to authenticated using (
  (select app_private.is_retail_price_admin()) or exists (
    select 1 from public.ingredient_price_observations o
    where o.retailer_location_id = retailer_locations.id and o.quality_status = 'approved'
  )
);
create policy retailer_locations_admin_insert on public.retailer_locations
for insert to authenticated with check ((select app_private.is_retail_price_admin()));
create policy retailer_locations_admin_update on public.retailer_locations
for update to authenticated using ((select app_private.is_retail_price_admin()))
with check ((select app_private.is_retail_price_admin()));

create policy retailer_products_anon_approved_read on public.retailer_products
for select to anon using (exists (
  select 1 from public.ingredient_price_observations o
  where o.retailer_product_id = retailer_products.id and o.quality_status = 'approved'
));
create policy retailer_products_authenticated_read on public.retailer_products
for select to authenticated using (
  (select app_private.is_retail_price_admin()) or exists (
    select 1 from public.ingredient_price_observations o
    where o.retailer_product_id = retailer_products.id and o.quality_status = 'approved'
  )
);
create policy retailer_products_admin_insert on public.retailer_products
for insert to authenticated with check ((select app_private.is_retail_price_admin()));
create policy retailer_products_admin_update on public.retailer_products
for update to authenticated using ((select app_private.is_retail_price_admin()))
with check ((select app_private.is_retail_price_admin()));

create policy product_ingredient_matches_admin_select on public.product_ingredient_matches
for select to authenticated using ((select app_private.is_retail_price_admin()));
create policy product_ingredient_matches_admin_insert on public.product_ingredient_matches
for insert to authenticated with check ((select app_private.is_retail_price_admin()));
create policy product_ingredient_matches_admin_update on public.product_ingredient_matches
for update to authenticated using ((select app_private.is_retail_price_admin()))
with check ((select app_private.is_retail_price_admin()));

create policy retail_price_candidates_admin_select on public.retail_price_candidates
for select to authenticated using ((select app_private.is_retail_price_admin()));
create policy retail_price_candidates_admin_insert on public.retail_price_candidates
for insert to authenticated with check ((select app_private.is_retail_price_admin()));
create policy retail_price_candidates_admin_update on public.retail_price_candidates
for update to authenticated using ((select app_private.is_retail_price_admin()))
with check ((select app_private.is_retail_price_admin()));

create policy ingredient_price_observations_anon_approved_read
on public.ingredient_price_observations for select to anon
using (quality_status = 'approved');
create policy ingredient_price_observations_authenticated_read
on public.ingredient_price_observations for select to authenticated
using (quality_status = 'approved' or (select app_private.is_retail_price_admin()));
create policy ingredient_price_observations_admin_insert
on public.ingredient_price_observations for insert to authenticated
with check ((select app_private.is_retail_price_admin()));
create policy ingredient_price_observations_admin_update
on public.ingredient_price_observations for update to authenticated
using ((select app_private.is_retail_price_admin()))
with check ((select app_private.is_retail_price_admin()));

create policy price_review_audit_logs_admin_select on public.price_review_audit_logs
for select to authenticated using ((select app_private.is_retail_price_admin()));
create policy price_review_audit_logs_admin_insert on public.price_review_audit_logs
for insert to authenticated with check (
  (select app_private.is_retail_price_admin())
  and admin_user_id = (select auth.uid())
);

create or replace view public.price_review_queue
with (security_invoker = true)
as
select
  c.id as candidate_id,
  c.review_status,
  r.code as retailer_code,
  p.id as retailer_product_id,
  c.product_name_raw,
  p.product_name,
  p.brand,
  p.category,
  p.package_text,
  c.package_quantity,
  c.package_unit,
  c.package_count,
  c.regular_price,
  c.sale_price,
  c.effective_price,
  c.unit_price,
  c.unit_price_unit,
  c.promotion_type,
  c.promotion_text,
  c.is_lidl_plus,
  c.parse_flags,
  c.source_url,
  c.observed_at,
  m.ingredient_id as suggested_ingredient_id,
  i.name_zh as suggested_ingredient_name,
  m.match_status,
  m.match_type,
  m.confidence,
  m.match_reason
from public.retail_price_candidates c
join public.retailer_products p on p.id = c.retailer_product_id
join public.retailers r on r.id = p.retailer_id
left join lateral (
  select pim.*
  from public.product_ingredient_matches pim
  where pim.retailer_product_id = p.id
    and pim.match_status in ('suggested', 'needs_review', 'approved')
  order by (pim.match_status = 'approved') desc, pim.confidence desc nulls last
  limit 1
) m on true
left join public.ingredients i on i.id = m.ingredient_id;
revoke all on public.price_review_queue from public, anon, authenticated;
grant select on public.price_review_queue to authenticated;

create or replace view public.current_ingredient_prices
with (security_invoker = true)
as
with usable as (
  select
    o.*,
    case
      when o.sale_price is not null
       and (o.promotion_start_at is null or o.promotion_start_at <= now())
       and (o.promotion_end_at is null or o.promotion_end_at >= now())
        then o.sale_price
      else o.regular_price
    end as current_price,
    case
      when o.sale_price is not null
       and (o.promotion_start_at is null or o.promotion_start_at <= now())
       and (o.promotion_end_at is null or o.promotion_end_at >= now())
        then true else false
    end as is_promotion
  from public.ingredient_price_observations o
  where o.quality_status = 'approved'
    and (o.valid_until is null or o.valid_until >= now())
    and (not o.is_lidl_plus or o.promotion_end_at is null or o.promotion_end_at >= now())
), ranked as (
  select usable.*, row_number() over (
    partition by ingredient_id, retailer_location_id, is_lidl_plus
    order by observed_at desc, created_at desc, id desc
  ) as price_rank
  from usable
  where current_price is not null and current_price > 0
)
select
  i.id as ingredient_id,
  i.name_zh as ingredient_name,
  p.id as retailer_product_id,
  p.product_name,
  r.id as retailer_id,
  r.code as retailer_code,
  r.name as retailer_name,
  l.id as retailer_location_id,
  l.name as retailer_location_name,
  l.country_code,
  ranked.package_quantity,
  ranked.package_unit,
  p.package_count,
  p.package_text,
  ranked.currency,
  ranked.current_price,
  ranked.unit_price,
  ranked.unit_price_unit,
  ranked.is_promotion,
  ranked.is_lidl_plus,
  ranked.observed_at,
  ranked.source_url
from ranked
join public.ingredients i on i.id = ranked.ingredient_id
join public.retailer_products p on p.id = ranked.retailer_product_id
join public.retailers r on r.id = p.retailer_id
join public.retailer_locations l on l.id = ranked.retailer_location_id
where ranked.price_rank = 1;
revoke all on public.current_ingredient_prices from public, anon, authenticated;
grant select on public.current_ingredient_prices to anon, authenticated;

create or replace function public.review_retail_price(
  p_candidate_id uuid,
  p_action text,
  p_ingredient_id uuid default null,
  p_package_quantity numeric default null,
  p_package_unit text default null,
  p_package_count integer default null,
  p_regular_price numeric default null,
  p_sale_price numeric default null,
  p_unit_price numeric default null,
  p_unit_price_unit text default null,
  p_notes text default null
)
returns uuid
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_candidate public.retail_price_candidates%rowtype;
  v_before jsonb;
  v_observation_id uuid;
  v_effective numeric;
  v_hash text;
begin
  if not app_private.is_retail_price_admin() then
    raise exception 'administrator access required' using errcode = '42501';
  end if;
  if p_action not in ('approve', 'reject', 'mark_unmatched') then
    raise exception 'unsupported review action' using errcode = '22023';
  end if;

  select * into v_candidate
  from public.retail_price_candidates
  where id = p_candidate_id
  for update;
  if not found then
    raise exception 'price candidate not found' using errcode = 'P0002';
  end if;
  v_before := to_jsonb(v_candidate);

  if p_action = 'reject' then
    update public.retail_price_candidates set
      review_status = 'rejected', reviewed_by = (select auth.uid()),
      reviewed_at = now(), review_notes = p_notes, updated_at = now()
    where id = p_candidate_id;
  elsif p_action = 'mark_unmatched' then
    insert into public.product_ingredient_matches (
      retailer_product_id, ingredient_id, match_type, confidence,
      match_status, match_reason, reviewed_by, reviewed_at, review_notes
    ) values (
      v_candidate.retailer_product_id, null, 'manual', 1,
      'unmatched', 'Reviewer marked product as not matching a standard ingredient.',
      (select auth.uid()), now(), p_notes
    )
    on conflict (retailer_product_id, ingredient_id) do update set
      match_type = 'manual', confidence = 1, match_status = 'unmatched',
      match_reason = excluded.match_reason, reviewed_by = excluded.reviewed_by,
      reviewed_at = excluded.reviewed_at, review_notes = excluded.review_notes,
      updated_at = now();
    update public.retail_price_candidates set
      review_status = 'rejected', reviewed_by = (select auth.uid()),
      reviewed_at = now(), review_notes = p_notes, updated_at = now()
    where id = p_candidate_id;
  else
    if p_ingredient_id is null then
      raise exception 'ingredient is required for approval' using errcode = '23514';
    end if;

    update public.retail_price_candidates set
      package_quantity = coalesce(p_package_quantity, package_quantity),
      package_unit = coalesce(p_package_unit, package_unit),
      package_count = coalesce(p_package_count, package_count),
      regular_price = coalesce(p_regular_price, regular_price),
      sale_price = coalesce(p_sale_price, sale_price),
      unit_price = coalesce(p_unit_price, unit_price),
      unit_price_unit = coalesce(p_unit_price_unit, unit_price_unit),
      review_status = 'approved', reviewed_by = (select auth.uid()),
      reviewed_at = now(), review_notes = p_notes, updated_at = now()
    where id = p_candidate_id
    returning * into v_candidate;

    v_effective := coalesce(v_candidate.sale_price, v_candidate.regular_price);
    if v_effective is null or v_effective <= 0
       or v_candidate.currency <> 'EUR'
       or v_candidate.package_quantity is null or v_candidate.package_quantity <= 0
       or v_candidate.package_unit is null
       or v_candidate.source_url is null or v_candidate.observed_at is null
       or (v_candidate.sale_price is not null and v_candidate.regular_price is not null
           and v_candidate.sale_price > v_candidate.regular_price) then
      raise exception 'candidate does not satisfy approval quality rules' using errcode = '23514';
    end if;

    update public.product_ingredient_matches set
      match_status = 'rejected', reviewed_by = (select auth.uid()),
      reviewed_at = now(), review_notes = coalesce(p_notes, 'Superseded by manual approval'),
      updated_at = now()
    where retailer_product_id = v_candidate.retailer_product_id
      and ingredient_id is distinct from p_ingredient_id
      and match_status in ('suggested', 'needs_review');

    insert into public.product_ingredient_matches (
      retailer_product_id, ingredient_id, match_type, confidence,
      match_status, match_reason, reviewed_by, reviewed_at, review_notes
    ) values (
      v_candidate.retailer_product_id, p_ingredient_id, 'manual', 1,
      'approved', 'Reviewer approved the product-to-ingredient mapping.',
      (select auth.uid()), now(), p_notes
    )
    on conflict (retailer_product_id, ingredient_id) do update set
      match_type = 'manual', confidence = 1, match_status = 'approved',
      match_reason = excluded.match_reason, reviewed_by = excluded.reviewed_by,
      reviewed_at = excluded.reviewed_at, review_notes = excluded.review_notes,
      updated_at = now();

    update public.retailer_products set
      package_quantity = v_candidate.package_quantity,
      package_unit = v_candidate.package_unit,
      package_count = v_candidate.package_count,
      needs_review = false,
      updated_at = now()
    where id = v_candidate.retailer_product_id;

    v_hash := encode(extensions.digest(
      concat_ws('|', v_candidate.scrape_batch_id, v_candidate.id,
        p_ingredient_id, v_candidate.retailer_product_id,
        v_candidate.retailer_location_id, v_candidate.is_lidl_plus,
        v_effective, v_candidate.observed_at), 'sha256'
    ), 'hex');

    insert into public.ingredient_price_observations (
      ingredient_id, retailer_product_id, retailer_location_id,
      scrape_batch_id, candidate_id, source_observation_hash,
      currency, regular_price, sale_price, effective_price, price_basis,
      package_quantity, package_unit, unit_price, unit_price_unit,
      promotion_type, is_lidl_plus, promotion_start_at, promotion_end_at,
      observed_at, valid_until, source_url, quality_status
    ) values (
      p_ingredient_id, v_candidate.retailer_product_id,
      v_candidate.retailer_location_id, v_candidate.scrape_batch_id,
      v_candidate.id, v_hash, v_candidate.currency,
      v_candidate.regular_price, v_candidate.sale_price, v_effective,
      v_candidate.price_basis, v_candidate.package_quantity,
      v_candidate.package_unit, v_candidate.unit_price,
      v_candidate.unit_price_unit, v_candidate.promotion_type,
      v_candidate.is_lidl_plus, v_candidate.promotion_start_at,
      v_candidate.promotion_end_at, v_candidate.observed_at,
      v_candidate.valid_until, v_candidate.source_url, 'approved'
    )
    on conflict (source_observation_hash) do update set
      quality_status = 'approved'
    returning id into v_observation_id;
  end if;

  insert into public.price_review_audit_logs (
    candidate_id, retailer_product_id, admin_user_id, action,
    before_data, after_data, notes
  ) values (
    p_candidate_id, v_candidate.retailer_product_id, (select auth.uid()),
    p_action, v_before,
    (select to_jsonb(c) from public.retail_price_candidates c where c.id = p_candidate_id),
    p_notes
  );

  return v_observation_id;
end;
$$;
revoke all on function public.review_retail_price(
  uuid, text, uuid, numeric, text, integer, numeric, numeric, numeric, text, text
) from public, anon, authenticated;
grant execute on function public.review_retail_price(
  uuid, text, uuid, numeric, text, integer, numeric, numeric, numeric, text, text
) to authenticated, service_role;

commit;
