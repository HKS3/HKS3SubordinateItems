# Koha::Plugin::HKS3::SubordinateItems

Conditionally creates a tab in cgi-bin/koha/catalogue/detail.pl and opac-detail.pl.


showing subordinate-items via:
  - MARC 773 w and/or  
  - MARC 830 w

Sponsored-by: Styrian State Library

Version 0.9.2 removes the unused dependency on `C4::External::Amazon`, which
is no longer available in Koha 26.05.06. Cover links remain supported.

Run the controller regression test in a configured Koha environment:
`prove -v -I. t/controller_load.t`.

## Default sorting (1.0.0)

In Koha's **Plugins** administration, open **Configure** for SubordinateItems.
The settings apply to both the staff interface and OPAC. Existing installations
keep the legacy order until an administrator selects a different default.

- **Articles** can be ordered by first page. The plugin reads the first-page
  portion of `773$q` from the matched host link, then looks for a page locator
  in that link's `773$g` or in `300$a`.
- **Volumes** can be ordered by year, volume and part, ascending. The plugin
  uses `264 _1$c`, with `260$c` as fallback, then compares volume and part
  numbers from `773$q`, `245$n`, or the existing linked volume designation.

Both MARC bibliographic levels `a` and `b` appear in Articles. Unknown sort
keys appear after known ones, with record number breaking ties. Clicking a
column overrides the default for that table. All sorting precedes paging, and
the plugin leaves MARC records intact.

## Paged lists

Tabs request counts first and load their table only when opened. DataTables
uses server-side paging, search and sorting. The API defaults to 50 records
and accepts `start`, `length` (1-100), `draw`, `search`, `sort` and `direction`.
`counts_only=1` returns both tab counts without fetching MARCXML or running XSLT.
`count` / `recordsTotal` are the total number of distinct linked titles of the
selected type, `recordsFiltered` is the count after search, and `data` contains
only the requested page. Old clients must not interpret `data` as the full list.

Scalar MARC values are read in batches through `nm2db_v_record`. Repeated links
to the same title count once. Volume information remains paired with its
linking field; publication years use `264 _1 $c`. Search covers title, subtitle,
author, volume, publication year and call numbers. Cover columns are not sortable.
MARCXML/XSLT and Koha's native item-availability rendering are limited to the
current page; shared XSLT preferences are built once per page.

Run the integration tests only in the approved local KTD:

```sh
SUBORDINATE_TEST_KOHA=1 prove -v t/controller_load.t t/paging.t t/real_view.t
```

`paging.t` uses connection-local temporary tables with 4,100 article fixtures
and 33 volumes; it does not change original catalog records. `real_view.t`
additionally reads an existing local reference case in a read-only transaction.
An optional `SUBORDINATE_LEGACY_CONTROLLER` path enables a same-fixture benchmark
against the previous 0.9.1 controller. It must point to a trusted local snapshot.
Browser tests (`node t/browser.cjs`) require Playwright, Chromium, Bootstrap
5.3.3 CSS and `KOHA_SOURCE`; they use Koha's jQuery/DataTables/Bootstrap JS and
mocked API responses, not a production login. Dependencies can be supplied via
`NODE_PATH`; screenshots are written to `SUBORDINATE_BROWSER_OUTPUT`.
