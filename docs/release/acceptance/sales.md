# Business acceptance: Sales and Field Sales

Run on the production project with the pilot organization (Org A), after the release gate's backend items.
Each row needs the evidence named (document numbers, screenshots, exports). Keep files outside the repo;
record their names here.

| | |
|---|---|
| Department owner (named) | |
| Second person (for approvals) | |
| Date | |

## Normal work

| # | Step | Evidence | Result |
|---|---|---|---|
| W1 | Create a quotation, convert it to an order with independent approval and a credit check. | | |
| W2 | A rep enrolled in the Sales app (pilot C3) creates a mobile order for an assigned customer with the assigned price and discount. | | |
| W3 | Record a field visit with location. | | |
| W4 | Send the customer confirmation; the customer confirms through the link and code. | | |

## Permission limits

Each step is tried and must be **refused** (or show nothing).

| # | Check | Evidence | Result |
|---|---|---|---|
| L1 | A rep sees only assigned customers and cannot change prices or discounts beyond the rules. | | |
| L2 | A rep cannot approve their own order or override a credit block. | | |
| L3 | A branch-scoped Sales manager cannot see another branch's reps, orders or enrollment requests. | | |
| L4 | Customer confirmation and delivery acknowledgement are separate: one cannot stand in for the other. | | |

## Sales mobile order through delivery and invoice

| # | Step | Evidence | Result |
|---|---|---|---|
| E1 | Rep submits a mobile order from the Sales app (screenshot, order number). | | |
| E2 | Manager approves; stock is reserved (reservation id). | | |
| E3 | Delivery is made and the customer acknowledges it (delivery number, acknowledgement time). | | |
| E4 | The invoice is posted once (invoice number, journal number); a second post is refused. | | |
| E5 | The receipt is recorded and allocated; the customer balance is zero. | | |

## Sign-off

The department owner accepts the module for the pilot organization.

| Name | Date | Signature |
|---|---|---|
| | | |
