begin;

alter table retail_internal.raw_retailer_products
  drop constraint raw_retailer_products_source_url_check,
  add constraint raw_retailer_products_source_url_check
    check (source_url like 'https://www.lidl.ie/%');

alter table public.retailer_products
  drop constraint retailer_products_source_url_check,
  add constraint retailer_products_source_url_check
    check (source_url like 'https://www.lidl.ie/%');

alter table public.retail_price_candidates
  drop constraint retail_price_candidates_source_url_check,
  add constraint retail_price_candidates_source_url_check
    check (source_url like 'https://www.lidl.ie/%');

alter table public.ingredient_price_observations
  drop constraint ingredient_price_observations_source_url_check,
  add constraint ingredient_price_observations_source_url_check
    check (source_url like 'https://www.lidl.ie/%');

commit;
