-- Four identity tables from the 18 November 2026 install enable row level
-- security without forcing it; every other table in people_private and
-- intelligence_control forces it. Their owner, postgres, bypasses RLS on
-- Supabase, so this changes no behaviour. It keeps the tables closed if
-- ownership ever moves to a role without BYPASSRLS, and lets the security
-- suites drop their four-table exception once it is installed.
alter table people_private.managed_staff_identities force row level security;
alter table people_private.managed_staff_password_grants force row level security;
alter table intelligence_control.operator_password_grants force row level security;
alter table intelligence_control.operator_recovery_addresses force row level security;
