begin;

-- Public pages can continue to display an offer after its validity date.
-- Preserve that candidate for audit, but never allow it to be approved.
alter table public.retail_price_candidates
  drop constraint retail_price_candidates_check2;

create or replace function app_private.enforce_retail_price_candidate_approval()
returns trigger
language plpgsql
security invoker
set search_path = ''
as $$
begin
  if new.review_status = 'approved' and (
    new.currency <> 'EUR'
    or new.effective_price is null or new.effective_price <= 0
    or new.package_quantity is null or new.package_quantity <= 0
    or new.package_unit is null
    or new.source_url is null
    or new.observed_at is null
    or (new.sale_price is not null and new.regular_price is not null
        and new.sale_price > new.regular_price)
    or (new.valid_until is not null and new.valid_until < now())
  ) then
    raise exception 'candidate does not satisfy approval quality rules'
      using errcode = '23514';
  end if;
  return new;
end;
$$;
revoke all on function app_private.enforce_retail_price_candidate_approval()
  from public, anon, authenticated;

create trigger retail_price_candidates_enforce_approval
before insert or update on public.retail_price_candidates
for each row execute function app_private.enforce_retail_price_candidate_approval();

commit;
