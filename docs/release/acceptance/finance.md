# Business acceptance: Finance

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
| W1 | Post a manual journal with independent approval; the preparer cannot approve their own. | | |
| W2 | Import the opening AR/AP and balances (if candidate #1 is approved) and reconcile them to the approved trial balance, ageing, bank, stock and assets. | | |
| W3 | Record a customer receipt and a supplier payment; allocate both; residuals are zero. | | |
| W4 | Run the trial balance, P&L and balance sheet for the month; drill through a total to its journals. | | |
| W5 | Revalue a foreign-currency balance (if used) and post the result. | | |

## Permission limits

Each step is tried and must be **refused** (or show nothing).

| # | Check | Evidence | Result |
|---|---|---|---|
| L1 | A Finance user without `finance.manual_journal.post` cannot post a manual journal, and the preparer cannot approve their own. | | |
| L2 | Finance decisions ask for the second step (AAL2) before they post. | | |
| L3 | A branch-scoped Finance manager cannot see or post for another branch. | | |
| L4 | A Sales or HR user cannot open Finance screens or call Finance commands. | | |

## First Finance close

| # | Step | Evidence | Result |
|---|---|---|---|
| E1 | Close the first pilot month: lock the period after review. | | |
| E2 | Attach the trial balance export, the bank reconciliation for each bank account, AR and AP ageing reconciled to the control accounts, and the stock valuation reconciled to the inventory account. | | |
| E3 | Try to post into the closed period: it is refused. | | |
| E4 | Record who prepared, who reviewed and the date. | | |

## Sign-off

The department owner accepts the module for the pilot organization.

| Name | Date | Signature |
|---|---|---|
| | | |
