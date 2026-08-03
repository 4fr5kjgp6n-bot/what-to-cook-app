import unittest
from pathlib import Path
ROOT=Path(__file__).resolve().parents[1]
SQL='\n'.join((ROOT/'supabase/migrations'/name).read_text().lower() for name in (
 '20260722133227_add_recipe_review_admin.sql',
 '20260722133430_add_review_step_reordering.sql',
 '20260722134655_harden_review_policies.sql',
 '20260722135807_align_review_approval_action.sql',
))
REORDER=(ROOT/'supabase/migrations/20260722133430_add_review_step_reordering.sql').read_text().lower()
RESTORE=next((ROOT/'supabase/migrations').glob('*_restore_recipe_approval_action.sql')).read_text().lower()
AUDIT_FIX=next((ROOT/'supabase/migrations').glob('*_fix_review_audit_trigger.sql')).read_text().lower()
STATUS_FIX=next((ROOT/'supabase/migrations').glob('*_fix_review_action_status_mapping.sql')).read_text().lower()
HIDE_FIX=next((ROOT/'supabase/migrations').glob('*_fix_review_action_hide_status_mapping.sql')).read_text().lower()
class ReviewAdminMigrationTests(unittest.TestCase):
 def test_private_admin_table(self): self.assertIn('create table app_private.admin_users',SQL)
 def test_no_user_metadata_auth(self): self.assertNotIn('user_metadata',SQL)
 def test_review_default(self): self.assertIn("default 'review'",SQL)
 def test_public_published_only(self): self.assertIn("publication_status = 'published'",SQL)
 def test_update_check(self): self.assertIn('with check ((select app_private.is_review_admin()))',SQL)
 def test_audit_rls(self): self.assertIn('review_audit_logs enable row level security',SQL)
 def test_soft_delete(self): self.assertGreaterEqual(SQL.count('add column deleted_at'),4)
 def test_no_client_delete(self): self.assertNotIn('grant delete',SQL)
 def test_publish_validation(self): self.assertIn("severity = 'severe'",SQL)
 def test_hide_reason(self): self.assertIn('隐藏菜谱必须填写原因',SQL)
 def test_audit_actions(self):
  for x in ('approve','publish','hide','delete_relation','add_relation'): self.assertIn("'"+x+"'",SQL)
 def test_security_invoker_views(self): self.assertGreaterEqual(SQL.count('security_invoker = true'),2)
 def test_atomic_reorder(self): self.assertIn('step_number=step_number+1000000',REORDER)
 def test_no_service_role_browser_key(self):
  text='\n'.join(p.read_text() for p in (ROOT/'admin/src').rglob('*') if p.is_file()).lower();self.assertNotIn('service_role',text)
 def test_forward_approval_compatibility(self):
  self.assertIn("p_action not in ('approve', 'publish', 'hide', 'review', 'draft')",RESTORE)
  self.assertIn("when p_action = 'approve' then 'review'",RESTORE)
  self.assertIn("when p_action in ('approve', 'publish', 'hide') then false",RESTORE)
 def test_quantity_ranges_are_saved(self):
  api=(ROOT/'admin/src/api.ts').read_text()
  app=(ROOT/'admin/src/App.tsx').read_text()
  for field in ('quantity_min','quantity_max'):
   self.assertIn(field,api)
   self.assertIn(field,app)
 def test_cloudflare_spa_fallback(self):
  self.assertIn('/* /index.html 200',(ROOT/'admin/public/_redirects').read_text())
 def test_audit_trigger_guards_relation_only_fields(self):
  self.assertGreaterEqual(AUDIT_FIX.count('if tg_table_name in ('),2)
  self.assertIn("'recipe_ingredients', 'recipe_steps', 'step_ingredients', 'recipe_tools'",AUDIT_FIX)
  self.assertIn('if new.deleted_at is not null and old.deleted_at is null then',AUDIT_FIX)
 def test_publish_action_maps_to_published_status(self):
  self.assertIn("when 'publish' then 'published'",STATUS_FIX)
 def test_all_review_actions_map_to_valid_statuses(self):
  for mapping in (
   "when 'approve' then 'review'",
   "when 'publish' then 'published'",
   "when 'hide' then 'hidden'",
  ): self.assertIn(mapping,HIDE_FIX)
if __name__=='__main__':unittest.main()
