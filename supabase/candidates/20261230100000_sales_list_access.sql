-- sales.flow_exact_json writes exact numbers as text for 33 api views, among
-- them deliveries, invoices, receipts, purchase orders, bills and journals. It
-- calls itself by name. Signed-in users may run it but may not enter its
-- schema, so those lists failed with 42501 on every connection where no trusted
-- function had used it first. The helper only rewrites the value it is given
-- and reads no table, so it can run as its owner. Its grants and fixed
-- search_path stay as they are, and the sales schema stays closed: opening it
-- would let field representatives read sales tables directly.
alter function sales.flow_exact_json(jsonb) security definer;
