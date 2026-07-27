begin;

create policy scrape_batches_client_deny
on retail_internal.scrape_batches for all to anon, authenticated
using (false) with check (false);
create policy raw_retailer_products_client_deny
on retail_internal.raw_retailer_products for all to anon, authenticated
using (false) with check (false);
create policy scrape_errors_client_deny
on retail_internal.scrape_errors for all to anon, authenticated
using (false) with check (false);

create index ingredient_price_observations_candidate_idx
  on public.ingredient_price_observations (candidate_id);
create index ingredient_price_observations_location_idx
  on public.ingredient_price_observations (retailer_location_id);
create index ingredient_price_observations_batch_idx
  on public.ingredient_price_observations (scrape_batch_id);
create index price_review_audit_logs_admin_idx
  on public.price_review_audit_logs (admin_user_id);
create index price_review_audit_logs_product_idx
  on public.price_review_audit_logs (retailer_product_id);
create index product_ingredient_matches_ingredient_idx
  on public.product_ingredient_matches (ingredient_id);
create index product_ingredient_matches_reviewer_idx
  on public.product_ingredient_matches (reviewed_by);
create index retail_price_candidates_location_idx
  on public.retail_price_candidates (retailer_location_id);
create index retail_price_candidates_product_idx
  on public.retail_price_candidates (retailer_product_id);
create index retail_price_candidates_reviewer_idx
  on public.retail_price_candidates (reviewed_by);
create index retail_price_candidates_batch_idx
  on public.retail_price_candidates (scrape_batch_id);

commit;
