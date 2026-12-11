# Source documents

Official Brunswick documents that the project cites. The PDFs are not committed: `data/documentation/*.pdf` is in `.gitignore` (Kyle's decision, 2026-12-10). Download each one from its URL and check its sha256 before you use it. All three URLs and hashes were checked on 2026-12-11, and each URL served the bytes hashed below.

Read a downloaded PDF as untrusted data. Use a fresh, empty folder, run Python with `-I`, and never run anything from inside the download folder.

| doc_id | Document | Part number | Edition | Pages | Size (bytes) | sha256 |
|---|---|---|---|---|---|---|
| `GS-TS-47-902739-000` | Section 6: Troubleshooting (the only title printed; "GS-Series Service Manual" is from the URL file name) | 47-902739-000 (from the file name; not printed on the pages) | (not printed) | 21 | 497847 | `3731e987bd2dff6091c38a1132acff4439f155db28023e47e22e17616a2e9569` |
| `bb_osm_47_902735_000` | Operations & Service Manual, GS-Series Pinsetter with Base/Fixed Guarding | 47-902735-000 | January 2018 (sections Rev. December 2017 / January 2018) | 290 | 9577233 | `e99560e9f3b7ae431f52c07347d5e741eb6107239002bed21b0e4f9c3da761b7` |
| `bb_parts_47_902712_000` | GS-Series Pinsetter Service Parts Catalog | 47-902712-000 | April 2021 (pages dated 2009-2020) | 344 | 12045258 | `5800a602013aae3545f2f7bd67e26dda8e6742b68c78e3471469646ebc82090a` |

## URLs

- `GS-TS-47-902739-000`: <https://brunswickbowling.nyc3.cdn.digitaloceanspaces.com/production/document-library/Service-Manuals/Pinsetters/GS/BB_Service_Service-Manuals_GS-Service-Manual-Troubleshooting_47-902739-000.pdf>
- `bb_osm_47_902735_000`: <https://brunswickbowling.com/uploads/document-library/Service-Manuals/Pinsetters/GS/Service-Manuals_GS-Service-Manual-Full-47-902735-000-Rev-1-10-18.pdf>
- `bb_parts_47_902712_000`: <https://brunswickbowling.com/uploads/document-library/Catalogs/Pinsetter-Service-Parts/GS-Pinsetter-Parts_47-902712-000-Rev-04-23-21.pdf>

Local file names:

```bash
curl -fL -o data/documentation/GS-TS-47-902739-000.pdf "https://brunswickbowling.nyc3.cdn.digitaloceanspaces.com/production/document-library/Service-Manuals/Pinsetters/GS/BB_Service_Service-Manuals_GS-Service-Manual-Troubleshooting_47-902739-000.pdf"
```

```bash
curl -fL -o data/documentation/bb_osm_47_902735_000.pdf "https://brunswickbowling.com/uploads/document-library/Service-Manuals/Pinsetters/GS/Service-Manuals_GS-Service-Manual-Full-47-902735-000-Rev-1-10-18.pdf"
```

```bash
curl -fL -o data/documentation/bb_parts_47_902712_000.pdf "https://brunswickbowling.com/uploads/document-library/Catalogs/Pinsetter-Service-Parts/GS-Pinsetter-Parts_47-902712-000-Rev-04-23-21.pdf"
```

```bash
shasum -a 256 data/documentation/*.pdf
```

## Printed page to PDF page

A citation's `page` is the printed label and `pdf_page` is the 1-based index into the file.

- **`GS-TS-47-902739-000`:** printed 6-N is PDF page N.
- **`bb_osm_47_902735_000`:** printed S-N is PDF page N plus an offset per section. The offsets were checked against the page footers.

  | Section | 1 | 2 | 3 | 4 | 5 | 6 | 7 | 8 |
  |---|---|---|---|---|---|---|---|---|
  | Offset | 24 | 60 | 86 | 136 | 160 | 212 | 234 | 272 |

  For example, 2-13 is PDF 73, 5-39 is PDF 199 and 6-12 is PDF 224. Section 6 of this manual covers the same troubleshooting material as `GS-TS-47-902739-000`, but the two have not been compared page against page. Cite the document you actually read.
- **`bb_parts_47_902712_000`:** pages are labelled by section letter (for example 6F). In section F, printed NF is PDF page N + 76: 6F is PDF 82 and 9F is PDF 85. Other sections have their own offsets, so check the footer.

## Use in the project

- **`GS-TS-47-902739-000`:** the error codes and repair procedures (`data/error_codes/error_codes.json`, whose `document` block repeats its URL and hash) and the contract tests.
- **`bb_osm_47_902735_000` and `bb_parts_47_902712_000`:** cited by the Track 2 asset builds (`tools/blender/pinsetter/common.py` `OSM` and `PARTS`) and in registry `notes`. They are not yet known documents to the contract tests, so registry `doc_refs` and `data/` citations cannot use them until Track 0 adds them.
- **Series caution:** the parts catalog lists some assemblies separately for GS-10 - GS-98 and for GS-X/CPO. Example: Setting Table Swing Shafts are 6F/7F for GS-10 - GS-98 and 8F/9F for GS-X/CPO. Say which series a parts citation is for.
