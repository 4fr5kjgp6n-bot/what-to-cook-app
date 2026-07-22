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
if __name__=='__main__':unittest.main()
