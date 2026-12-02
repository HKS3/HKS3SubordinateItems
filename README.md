# Koha::Plugin::HKS3::SubordinateItems

Conditionally creates a tab in cgi-bin/koha/catalogue/detail.pl and opac-detail.pl.


showing subordinate-items via:
  - MARC 773 w and/or  
  - MARC 830 w

Sponsored-by: Styrian State Library

## VwGH prefix-search branch

This branch is based on the deployed 0.9.1 version, without the later 0.9.2
pagination changes. It removes the obsolete `C4::External::Amazon` import
and preserves the VwGH lookup of both `001` and `(003)001` in `773$w` and
`830$w`. With a missing or empty `003`, only the unprefixed identifier is used.
All identifiers remain bound SQL parameters.

Run the read-only controller regression tests in a configured Koha environment:

```sh
prove -v -I. t/prefix_search.t
```
