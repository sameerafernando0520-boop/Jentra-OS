# Business acceptance: Procurement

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
| W1 | Raise a requisition; a second person approves it. | | |
| W2 | Create a purchase order from the requisition; approve it. | | |
| W3 | Receive part of the order; post the supplier bill; pay it through a payment proposal. | | |
| W4 | Return goods to the supplier. | | |

## Permission limits

Each step is tried and must be **refused** (or show nothing).

| # | Check | Evidence | Result |
|---|---|---|---|
| L1 | The buyer cannot approve their own requisition, order or payment proposal. | | |
| L2 | A branch-scoped buyer cannot see another branch's documents. | | |
| L3 | Inventory and Finance users cannot raise purchase orders unless granted. | | |

## Procure to pay evidence

| # | Step | Evidence | Result |
|---|---|---|---|
| E1 | GRNI clears to zero after the bill. | | |
| E2 | Each posting replays to the same receipt and is refused as a new command (PR #50 slice). | | |

## Sign-off

The department owner accepts the module for the pilot organization.

| Name | Date | Signature |
|---|---|---|
| | | |
