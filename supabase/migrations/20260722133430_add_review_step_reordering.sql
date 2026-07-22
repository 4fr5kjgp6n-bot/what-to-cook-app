begin;
create function public.reorder_recipe_steps(p_recipe_id uuid,p_step_ids uuid[]) returns void
language plpgsql security invoker set search_path='' as $$ declare n integer; u integer; begin
 if not app_private.is_review_admin() then raise exception 'administrator access required' using errcode='42501'; end if;
 select count(*) into n from public.recipe_steps where recipe_id=p_recipe_id and deleted_at is null;
 select count(distinct x) into u from unnest(coalesce(p_step_ids,array[]::uuid[])) x;
 if cardinality(coalesce(p_step_ids,array[]::uuid[]))<>n or u<>n or exists(
  select 1 from unnest(coalesce(p_step_ids,array[]::uuid[])) x where not exists(
   select 1 from public.recipe_steps where id=x and recipe_id=p_recipe_id and deleted_at is null
  )) then raise exception 'step order must contain every active step exactly once' using errcode='23514'; end if;
 update public.recipe_steps set step_number=step_number+1000000 where recipe_id=p_recipe_id and deleted_at is null;
 update public.recipe_steps s set step_number=x.ord::integer
 from unnest(p_step_ids) with ordinality x(id,ord) where s.id=x.id;
end $$;
revoke all on function public.reorder_recipe_steps(uuid,uuid[]) from public,anon,authenticated;
grant execute on function public.reorder_recipe_steps(uuid,uuid[]) to authenticated,service_role;
commit;
