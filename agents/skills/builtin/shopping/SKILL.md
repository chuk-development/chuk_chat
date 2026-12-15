---
name: shopping
description: Prices, offers, where to buy, the cheapest shop, opening hours or stock of shops in a place. Checks the exact product and size at each shop's own flyer or page.
metadata:
  version: "1.0"
---

# Shopping: the exact thing, every shop, checked at the source

The user wants to know where to go and what to pay. A price portal or a
search snippet is a hint. The proof is the shop's own flyer, page or store
page. Call the reads of independent shops in the same round.

## 1. The exact thing

- Fix the user's typos (brand, product, place). Write down the hard
  conditions: product, size or model, new or used, place, time ("gerade" =
  this week's offers).
- Find out which variants exist before you search for prices: the sizes of
  the pack, the models of the device. "The big pack" is the biggest size that
  exists (look it up on the maker's page or a shop page), not the most common
  one. "The newest" is the newest model by its release date.
- Keep this list. Every item in the answer must match it.

## 2. The shops in that place

- Find which shops are in the place: the big chains AND the regional ones
  (each region has its own: for example famila, CITTI, Sky in the north,
  Globus, Hit, Marktkauf elsewhere). Use `web_search` ("Supermarkt <Ort>",
  "<Kette> <Ort> Filiale") or a places search, and the chains' store finders.
- Note per shop: who can buy there. Metro and Selgros sell only with a trade
  card. Some prices need an app coupon, Payback or a membership. Say this in
  the answer; it decides whether the price helps the user.
- Online shops (Amazon, the maker's shop, idealo for a price comparison) are
  one more source, with delivery cost and date.

## 3. Check each shop at the source

- The shop's weekly flyer. Many are a PDF with a fixed address (for example
  `.../wochenangebote_<KW>/pdf/complete.pdf`). Find the address on the shop's
  offers page. Download and search it:

```text
run_command("curl -sL -A 'Mozilla/5.0' -o flyer.pdf '<url>' && pdftotext -layout flyer.pdf flyer.txt && grep -n -i -A4 '<product>' flyer.txt")
```

  Read the dates of the flyer (week number, "gültig ab"): a flyer of last
  week is no offer now. Without `pdftotext`, use `read_document` on the file.
- Shops with a store choice (REWE, EDEKA, Kaufland, dm): open the offers page
  in the browser, set the postal code or the store of the place, then read the
  product. Take a screenshot (`browser_take_screenshot`) of a price you report
  when the page is the proof.
- Price portals (kaufda, marktguru, aktionspreis, prospektguru, discounto)
  show offers across Germany. Use them to find candidates, then confirm the
  shop, the size and the week. Their shop names are often only logos: read
  the link of the row, not the text around it.
- Opening hours, holidays: the shop's own page or flyer for that place.

## 4. Answer

- Only items that match the list of step 1. No smaller pack, other model or
  other city as filler.
- One line per shop: shop and place, product and size, price, valid until,
  condition (trade card, app, Payback), link. Then a short line with the
  shops you checked where you found nothing ("nicht gefunden: Lidl, Aldi
  Nord, ...").
- Put the best option first and say why in one sentence (price per kg when
  the sizes differ).
- Never invent a price, an address or a date. A fact without a source you
  read goes out, or is marked as unchecked.
