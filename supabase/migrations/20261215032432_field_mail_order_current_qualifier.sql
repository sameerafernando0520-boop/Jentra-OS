-- Candidate only. Not installed on any hosted database.
-- Restores order-confirmation mail claims after the delivery acknowledgement
-- install.
--
-- 20261118103952_field_sales_delivery_acknowledgement renamed
-- field_sales.mail_current(uuid,text) to mail_current_before_delivery and put a
-- delivery-aware mail_current in front of it. The renamed body still qualifies
-- its parameter as mail_current.id. PL/pgSQL resolves that qualifier against
-- the function's own current name, so the lookup now fails with "missing
-- FROM-clause entry for table mail_current". Every order_link and order_code job
-- reaches this function when the worker claims mail, so since that install no
-- order confirmation email or code can be sent. Delivery messages are not
-- affected: the new mail_current answers them before delegating.
--
-- This replaces only the body, with the qualifier spelled as the function's
-- current name. Signature, parameter names, return type, security definer,
-- search_path, owner and grants are unchanged (create or replace keeps them).
-- Found by supabase/tests/field_sales_order_to_receipt_slice.test.mjs.

create or replace function field_sales.mail_current_before_delivery(id uuid,kind text) returns boolean
language plpgsql security definer set search_path='' as $$declare ch field_sales.confirmation_challenges; begin
 if kind not in('order_link','order_code') then return false; end if;
 select * into ch from field_sales.confirmation_challenges
  where confirmation_challenges.id=mail_current_before_delivery.id;
 return field_sales.confirmation_current(ch);
end $$;
