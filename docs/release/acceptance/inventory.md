# Business acceptance: Inventory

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
| W1 | Receive stock, transfer it between branches, and count it. | | |
| W2 | Apply landed cost to a receipt. | | |
| W3 | Run the stock valuation report. | | |

## Permission limits

Each step is tried and must be **refused** (or show nothing).

| # | Check | Evidence | Result |
|---|---|---|---|
| L1 | A storekeeper cannot approve their own count adjustment. | | |
| L2 | A branch-scoped user cannot move stock of another branch. | | |

## Valuation reconciliation

| # | Step | Evidence | Result |
|---|---|---|---|
| E1 | The valuation report total equals the inventory ledger balance (difference 0) at month end. | | |

## Sign-off

The department owner accepts the module for the pilot organization.

| Name | Date | Signature |
|---|---|---|
| | | |
