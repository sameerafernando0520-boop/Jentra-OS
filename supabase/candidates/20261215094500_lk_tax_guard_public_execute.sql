-- Candidate only. Not installed on any hosted database.
-- Removes PUBLIC execute from the LK tax guard trigger functions.
--
-- 20261215092000_lk_vat_workpaper.sql, 20261215093000_lk_sscl_workpaper.sql and
-- 20261215094000_lk_wht_schedule.sql create finance.lk_vat_mapping_guard(),
-- finance.lk_sscl_settings_guard() and finance.lk_wht_register_guard() with the
-- default PUBLIC execute grant. They are trigger functions (not SECURITY DEFINER)
-- and cannot be called directly, but the Wave 2 security suite requires that
-- PUBLIC executes no routine in core, finance, crm, inventory, workflow or api.
-- Those three were installed on dev on 16 December 2026 with the default grant.
-- Install after #3-#5. The triggers keep working: a trigger runs its function
-- without an execute check.

revoke all on function finance.lk_vat_mapping_guard() from public,anon,authenticated;
revoke all on function finance.lk_sscl_settings_guard() from public,anon,authenticated;
revoke all on function finance.lk_wht_register_guard() from public,anon,authenticated;
