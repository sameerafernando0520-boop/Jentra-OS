---
name: Jentra Sales
description: The "Blocks" look of the Jentra mobile apps, used by Jentra Sales and Jentra Employee.
colors:
  ink: "#061B31"
  lime: "#A6F26B"
  blue: "#0058C2"
  teal: "#00756C"
  cyan: "#BDEFF7"
  canvas: "#EEF3F8"
  row: "#FFFFFF"
  field: "#E3EBF3"
  text-secondary: "#4E6275"
rounded:
  tile: 28px
  row: 20px
  button: 18px
  icon: 16px
spacing:
  gap: 8px
  phone-gutter: 12px
  wide-gutter: 24px
components:
  button-primary:
    backgroundColor: "{colors.ink}"
    textColor: "#FFFFFF"
    rounded: "{rounded.button}"
    height: 56px
  navigation-bar:
    backgroundColor: "{colors.ink}"
    selectedColor: "{colors.lime}"
---

# Jentra Sales design

## Overview

The owner chose this look, called Blocks, on 26 December 2026. Every job owns one
solid colour, and that colour follows the person into the job. The app helps a
representative find a customer, prepare an order and follow the next step. Sample
preview activity stays clearly separate from live sales.

The Flutter source is authoritative: `blocks.dart` in `jentra_design_system`
(theme, colours, tiles, headers and navigation bar) and `lib/src/ui/components.dart`
in this app. Desktop does not use Blocks.

## Colours

| Colour | Jobs in Sales |
| --- | --- |
| Blue | Orders and building an order |
| Teal | Visits |
| Navy | Order review, order details and deliveries |
| Lime | Customers, sign-in, and the next step |
| Cyan | Drafts, catalogue and adding a product |

- White text stands on blue, teal and navy. Navy text stands on lime and cyan.
  Every text pair has a contrast of at least 4.5 in light and dark appearance.
- The main button is navy on the canvas and on bright blocks. It is lime on dark
  blocks and in dark appearance.
- Amber is only for warnings and for the preview line. A status always has an icon
  and words; colour is never the only signal.
- Blocks are flat. There are no gradients, shadows or outlines behind amounts.

## Type

Manrope is bundled, with Noto Sans Sinhala and Noto Sans Tamil as fallbacks.
Headings, times and counts are large and heavy; amounts use fixed-width digits and
are never rounded. Text may grow to 200 percent. Headings, which start large, stop
at 150 percent, and get smaller before a long Sinhala or Tamil word would break.

## Layout

- Below 700 logical pixels: a coloured top bar and page heading, white rows that
  overlap the colour by 24 pixels, and the floating navigation bar.
- The page ends above the navigation bar, so a focused row or field is never hidden
  behind it. When all names do not fit, only the current page shows its name.
- From 700: a navy rail with a lime mark on the current page. From 1180, with normal
  text size, the rail shows its names beside the icons. Rows stop at 1560 pixels.
- Customers show a list and a detail side by side when there are 820 pixels.
- Details and forms open as a sheet: full screen on a phone, a dialog when wide. The
  sheet's title and buttons stay in place while its body scrolls.
- Leaving an edited order asks first. Review says that the draft is not saved yet.

## Components

- `SalesPageBody`: one page with its heading, optional main button, and rows.
- `SalesSheet`: a detail or form with a fixed heading and footer.
- `SalesPanel`, `SalesLink`: a flat row, and a row that opens something.
- `SalesFact`, `SalesAmount`, `StatusPill`: a labelled value, a big amount, a status.
- `OrderStates`: customer response, company decision and delivery, always as three
  separate facts.
- `SalesInitials`, `ProductIcon`, `SalesNotice`, `SalesEmpty`.
- Shared: `JentraBlockTile`, `JentraBlockHeader`, `JentraBlockOverlap`,
  `JentraBlockDay`, `JentraBlockLogo`, `JentraBlockNavigationBar`.

Text inside a block must use a context below that block, for example with a
`Builder`, so it takes the block's text colour. A sheet or dialog does the opposite:
open it with `salesDialog`, so it keeps the page's colours.

## Rules

- Touch targets are at least 48 pixels. Decorative pictures are hidden from screen
  readers.
- Keep the preview line visible. Never replace refused live data with sample data.
- Label local drafts as local, and confirm the write before saying they are saved.
- A discount is a request. It never changes the selling price on screen.
- Final tax, credit, stock and totals come only from the online review.
- Every message in the live workspace needs Sinhala and Tamil wording. The fonts, a
  build or a picture do not prove that a native speaker or a real phone checked it.
